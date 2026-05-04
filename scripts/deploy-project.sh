#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1
PROJECT_SOURCE=$2

if [ -z "$ENVIRONMENT_INPUT" ] || [ -z "$PROJECT_SOURCE" ]; then
  echo "Error: Missing required arguments"
  echo "Usage: ./scripts/deploy-project.sh <environment> <project_zip_file|project_directory>"
  exit 1
fi

case "$ENVIRONMENT_INPUT" in
  local)            ENVIRONMENT="local";   ENV_VAR_PREFIX="LOCAL"   ;;
  dev|development)  ENVIRONMENT="dev";     ENV_VAR_PREFIX="DEV"     ;;
  staging)          ENVIRONMENT="staging"; ENV_VAR_PREFIX="STAGING" ;;
  prod|production)  ENVIRONMENT="prod";    ENV_VAR_PREFIX="PROD"    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT_INPUT"
    exit 1
    ;;
esac

IS_ZIP=false
if [ -f "$PROJECT_SOURCE" ] && [[ "$PROJECT_SOURCE" == *.zip ]]; then
  IS_ZIP=true
elif [ ! -d "$PROJECT_SOURCE" ]; then
  echo "Error: Project source not found: $PROJECT_SOURCE"
  exit 1
fi

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Config file not found: $CONFIG_FILE"
  exit 1
fi

# ─── Read config values ───────────────────────────────────────────────────────
DEPLOY_ROOT=$(grep "^deploy_root:" "$CONFIG_FILE" | sed 's/^deploy_root:[[:space:]]*//' | tr -d '"')
TAGS_ROOT=$(grep "^tags_root:"    "$CONFIG_FILE" | sed 's/^tags_root:[[:space:]]*//'    | tr -d '"')
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

# ─── Convert Windows paths to Git Bash compatible paths ──────────────────────
convert_path() {
  local p="$1"
  echo "$p" | sed 's|^\([A-Za-z]\):[/\\]|/\L\1/|' | sed 's|\\|/|g'
}

DEPLOY_ROOT=$(convert_path "$DEPLOY_ROOT")
TAGS_ROOT=$(convert_path "$TAGS_ROOT")

echo "DEBUG deploy_root (converted): '$DEPLOY_ROOT'"
echo "DEBUG tags_root   (converted): '$TAGS_ROOT'"

# ─── Resolve credentials ──────────────────────────────────────────────────────
GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval    echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"
GATEWAY_PASS="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_PASS)"
GATEWAY_USER="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_USER)"

if [ -z "$GATEWAY_URL" ];  then GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"; fi
if [ -z "$API_KEY" ];      then API_KEY="$API_KEY_FROM_CONFIG";         fi
if [ -z "$API_KEY" ] && [ -f "$PROJECT_ROOT/secrets/gateway_api_key" ]; then
  API_KEY=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/gateway_api_key")
fi

# ─── Deploy root ──────────────────────────────────────────────────────────────
if [ -n "$DEPLOY_ROOT" ]; then
  DEPLOY_TARGET="$DEPLOY_ROOT"
else
  DEPLOY_TARGET="$PROJECT_ROOT"
fi

# ─── Unzip if needed ──────────────────────────────────────────────────────────
if [ "$IS_ZIP" = true ]; then
  TEMP_DIR=$(mktemp -d)
  unzip -q "$PROJECT_SOURCE" -d "$TEMP_DIR"
  SOURCE_DIR="$TEMP_DIR"
  ZIP_BASENAME=$(basename "$PROJECT_SOURCE" .zip)
  PROJECT_NAME=$(echo "$ZIP_BASENAME" \
    | sed -E 's/-+[v]?[0-9]+\.[0-9]+\.[0-9]+(-[a-f0-9]+)?$//' \
    | sed -E 's/-+[a-f0-9]{7,}$//')
  if [ -z "$PROJECT_NAME" ] || [ "$PROJECT_NAME" = "$ZIP_BASENAME" ]; then
    PROJECT_NAME="$ZIP_BASENAME"
  fi
else
  PROJECT_NAME=$(basename "$PROJECT_SOURCE")
  SOURCE_DIR="$PROJECT_SOURCE"
fi

echo "=========================================="
echo "Deploying Project: $PROJECT_NAME"
echo "Environment:       $ENVIRONMENT"
echo "=========================================="

DEPLOY_DIR="$DEPLOY_TARGET/$PROJECT_NAME"
echo "Deploying to: $DEPLOY_DIR"

mkdir -p "$DEPLOY_DIR"

# ─── Robocopy — sirf changed files copy hongi, deleted bhi hategi ────────────
echo "Copying project files..."
SOURCE_WIN=$(cygpath -w "$SOURCE_DIR")
DEST_WIN=$(cygpath -w "$DEPLOY_DIR")
echo "  Source: $SOURCE_WIN"
echo "  Dest:   $DEST_WIN"

# ─── DEBUG: Hash BEFORE robocopy ──────────────────────────────────────────────
TAGS_SOURCE_TEMP="$DEPLOY_DIR/ignition/tags/tags.json"
BEFORE_HASH=""
if [ -f "$TAGS_SOURCE_TEMP" ]; then
  BEFORE_HASH=$(sha256sum "$TAGS_SOURCE_TEMP" | awk '{print $1}')
  echo "DEBUG: Tags hash BEFORE robocopy: $BEFORE_HASH"
fi

set +e
cmd //c robocopy "$SOURCE_WIN" "$DEST_WIN" //E //MIR //NFL //NDL //NJH //NJS
ROBOCOPY_EXIT=$?
set -e

# ─── DEBUG: Hash AFTER robocopy ───────────────────────────────────────────────
AFTER_HASH=""
if [ -f "$TAGS_SOURCE_TEMP" ]; then
  AFTER_HASH=$(sha256sum "$TAGS_SOURCE_TEMP" | awk '{print $1}')
  echo "DEBUG: Tags hash AFTER robocopy: $AFTER_HASH"
  if [ -n "$BEFORE_HASH" ] && [ "$BEFORE_HASH" = "$AFTER_HASH" ]; then
    echo "  ✓ Tags NOT changed by robocopy"
  elif [ -n "$BEFORE_HASH" ]; then
    echo "  ⚠ Tags CHANGED by robocopy! (hash mismatch)"
  else
    echo "  ℹ Tags is new (no previous hash)"
  fi
fi

# Check if robocopy succeeded
if [ $ROBOCOPY_EXIT -ge 8 ]; then
  echo "  ✗ Robocopy failed with exit code $ROBOCOPY_EXIT"
  exit 1
fi

# Check if files actually changed (robocopy exit codes: 0 = no change, 1-7 = changed/synced)
if [ $ROBOCOPY_EXIT -eq 0 ]; then
  echo "  ℹ No project files changed"
  FILES_CHANGED=false
elif [ $ROBOCOPY_EXIT -le 7 ]; then
  echo "  ✓ Project files updated (files copied/synced)"
  FILES_CHANGED=true
else
  echo "  ✗ Robocopy failed with exit code $ROBOCOPY_EXIT"
  exit 1
fi

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

# ─── Tags deploy ──────────────────────────────────────────────────────────────
TAGS_SOURCE="$DEPLOY_DIR/ignition/tags/tags.json"
RESOURCE_SOURCE="$DEPLOY_DIR/ignition/tags/unary-resource.json"
TAGS_HASH_FILE="$TAGS_ROOT/.tags.sha256"

echo ""
echo "DEBUG tags_source: '$TAGS_SOURCE'"
echo "DEBUG tags_source exists: $([ -f "$TAGS_SOURCE" ] && echo YES || echo NO)"

if [ -z "$TAGS_ROOT" ]; then
  TAGS_ROOT="$DEPLOY_ROOT/$PROJECT_NAME/ignition/tags"
  echo "  ℹ tags_root was empty — auto-built: $TAGS_ROOT"
fi

echo "DEBUG tags_root final: '$TAGS_ROOT'"

# ─── Check if this is first deployment ────────────────────────────────────────
FIRST_DEPLOY=false
if [ ! -f "$TAGS_HASH_FILE" ]; then
  FIRST_DEPLOY=true
  echo "  ℹ First deployment detected"
fi

# ─── Check if tags.json has actually changed ──────────────────────────────────
TAGS_CHANGED=false
if [ -f "$TAGS_SOURCE" ]; then
  CURRENT_HASH=$(sha256sum "$TAGS_SOURCE" | awk '{print $1}')
  
  # PRIMARY CHECK: Compare BEFORE and AFTER robocopy hashes
  if [ -n "$BEFORE_HASH" ] && [ "$BEFORE_HASH" = "$AFTER_HASH" ]; then
    echo "  ✓ Tags NOT changed by robocopy — skipping tags deploy entirely"
    TAGS_CHANGED=false
  else
    # Tags changed by robocopy, check hash file for confirmation
    if [ -f "$TAGS_HASH_FILE" ]; then
      PREVIOUS_HASH=$(cat "$TAGS_HASH_FILE")
      if [ "$CURRENT_HASH" != "$PREVIOUS_HASH" ]; then
        TAGS_CHANGED=true
        echo "  ℹ tags.json has changed (hash mismatch)"
      else
        echo "  ℹ tags.json unchanged — skipping reload"
        TAGS_CHANGED=false
      fi
    else
      # First time deployment
      TAGS_CHANGED=false
      echo "  ℹ tags.json is new — will save hash without reloading"
    fi
  fi
fi

if [ -f "$TAGS_SOURCE" ] && [ "$TAGS_CHANGED" = true ]; then
  echo ""
  echo "Deploying tags to: $TAGS_ROOT"
  mkdir -p "$TAGS_ROOT"

  cp "$TAGS_SOURCE" "$TAGS_ROOT/tags.json"
  echo "  ✓ tags.json copied to: $TAGS_ROOT"

  if [ -f "$RESOURCE_SOURCE" ]; then
    cp "$RESOURCE_SOURCE" "$TAGS_ROOT/unary-resource.json"
    echo "  ✓ unary-resource.json copied"
  else
    cat > "$TAGS_ROOT/unary-resource.json" << 'EOF'
{
  "scope": "G",
  "version": 1,
  "restricted": false,
  "overridable": true,
  "files": ["tags.json"],
  "attributes": { "config": {} }
}
EOF
    echo "  ✓ unary-resource.json created (default)"
  fi

  # ─── Save the hash for next deployment ─────────────────────────────────────
  mkdir -p "$TAGS_ROOT"
  echo "$CURRENT_HASH" > "$TAGS_HASH_FILE"
  echo "  ✓ Hash saved for future comparison"

  echo ""
  echo "Reloading tags..."
  TAGS_RELOAD_SUCCESS=false

  if [ -n "$API_KEY" ]; then
    echo "  - Trying scan API..."
    TAGS_SCAN_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/config")

    if [ "$TAGS_SCAN_CODE" = "200" ]; then
      echo "  ✓ Tags reloaded via scan API (HTTP 200)"
      TAGS_RELOAD_SUCCESS=true
    else
      echo "  ⚠ Scan API failed (HTTP $TAGS_SCAN_CODE) — trying WebDev fallback..."
    fi
  fi

  if [ "$TAGS_RELOAD_SUCCESS" = false ]; then
    echo "  - Trying WebDev reload..."
    if [ -z "$GATEWAY_USER" ] || [ -z "$GATEWAY_PASS" ]; then
      echo "  ⚠ GATEWAY_USER or GATEWAY_PASS not set — skipping WebDev reload"
    else
      TAGS_RELOAD_CODE=$(curl -s -o /tmp/tags_reload_response.txt -w "%{http_code}" \
        -u "${GATEWAY_USER}:${GATEWAY_PASS}" \
        -X GET \
        "${GATEWAY_URL}/system/webdev/${PROJECT_NAME}/api/reloadTags")

      if [ "$TAGS_RELOAD_CODE" = "200" ]; then
        echo "  ✓ Tags reloaded via WebDev (HTTP 200)"
        TAGS_RELOAD_SUCCESS=true
      else
        TAGS_RESPONSE_BODY=$(cat /tmp/tags_reload_response.txt 2>/dev/null || echo "no response")
        echo "  ⚠ WebDev reload failed (HTTP $TAGS_RELOAD_CODE): $TAGS_RESPONSE_BODY"
        echo "  ⚠ tags.json copied — Ignition will auto-detect changes shortly"
      fi
    fi
  fi

else
  if [ -f "$TAGS_SOURCE" ]; then
    echo "  ℹ tags.json unchanged — skipping tags reload"
    # Save hash on first deployment
    if [ "$FIRST_DEPLOY" = true ]; then
      mkdir -p "$TAGS_ROOT"
      echo "$CURRENT_HASH" > "$TAGS_HASH_FILE"
      echo "  ✓ Hash initialized for future comparison"
    fi
  else
    echo "  ℹ No tags.json found at: $TAGS_SOURCE — skipping tags deploy"
  fi
fi

# ─── Wait for Ignition to process ────────────────────────────────────────────
echo ""
echo "Waiting 15 seconds for Ignition to process files..."
sleep 15
echo "  ✓ Done waiting"

# ─── Gateway health check ─────────────────────────────────────────────────────
echo ""
echo "Verifying gateway health..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "✗ Gateway not responding at ${GATEWAY_URL}"
  exit 1
fi
echo "✓ Gateway is healthy"

# ─── Ignition reload ──────────────────────────────────────────────────────────
echo ""
echo "Reloading Ignition resources..."
SCAN_SUCCESS=false

if [ -n "$API_KEY" ]; then
  echo "  - Trying scan API..."

  # Only reload config/tags if tags actually changed
  if [ "$TAGS_CHANGED" = true ]; then
    echo "  - Tags changed, scanning config..."
    CONFIG_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/config")

    if [ "$CONFIG_CODE" = "200" ]; then
      echo "    ✓ Config scan triggered (HTTP 200)"
    else
      echo "    ⚠ Scan API failed (config: HTTP $CONFIG_CODE)"
    fi
  else
    echo "  - Tags unchanged, skipping config scan"
  fi

  # Only reload projects if files changed AND tags didn't change (views only)
  if [ "$FILES_CHANGED" = true ] && [ "$TAGS_CHANGED" = false ]; then
    echo "  - Views changed (tags unchanged), scanning projects..."
    PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")

    if [ "$PROJECTS_CODE" = "200" ]; then
      echo "    ✓ Projects scan triggered (HTTP 200)"
      SCAN_SUCCESS=true
    else
      echo "    ⚠ Projects scan API failed (HTTP $PROJECTS_CODE)"
      echo "    ⚠ Trying WebDev fallback..."
    fi
  elif [ "$FILES_CHANGED" = true ] && [ "$TAGS_CHANGED" = true ]; then
    echo "  - Both views and tags changed, scanning projects..."
    PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")

    if [ "$PROJECTS_CODE" = "200" ]; then
      echo "    ✓ Projects scan triggered (HTTP 200)"
      SCAN_SUCCESS=true
    else
      echo "    ⚠ Projects scan API failed (HTTP $PROJECTS_CODE)"
      echo "    ⚠ Trying WebDev fallback..."
    fi
  else
    echo "  - No view/tag changes detected, skipping scans"
  fi
fi

if [ "$SCAN_SUCCESS" = false ] && ([ "$FILES_CHANGED" = true ] || [ "$TAGS_CHANGED" = true ]); then
  echo "  - Trying WebDev reload..."
  if [ -z "$GATEWAY_USER" ] || [ -z "$GATEWAY_PASS" ]; then
    echo "    ⚠ GATEWAY_USER or GATEWAY_PASS not set — skipping WebDev reload"
  else
    RELOAD_CODE=$(curl -s -o /tmp/webdev_response.txt -w "%{http_code}" \
      -u "${GATEWAY_USER}:${GATEWAY_PASS}" \
      -X GET \
      "${GATEWAY_URL}/system/webdev/${PROJECT_NAME}/api/reload")

    if [ "$RELOAD_CODE" = "200" ]; then
      echo "    ✓ WebDev reload successful (HTTP 200)"
      SCAN_SUCCESS=true
    else
      RESPONSE_BODY=$(cat /tmp/webdev_response.txt 2>/dev/null || echo "no response")
      echo "    ⚠ WebDev reload failed (HTTP $RELOAD_CODE): $RESPONSE_BODY"
      echo "    ⚠ Files are copied — Ignition will auto-detect changes shortly"
    fi
  fi
fi

echo ""
echo "=========================================="
echo "✓ Project deployed successfully!"
echo "  Project:  $PROJECT_NAME"
echo "  Location: $DEPLOY_DIR"
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
