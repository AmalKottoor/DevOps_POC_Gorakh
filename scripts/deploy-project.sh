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

# ─── Compute NEW tags hash from SOURCE (before any copying) ──────────────────
SOURCE_TAGS="$SOURCE_DIR/ignition/tags/tags.json"
NEW_TAGS_HASH=""
if [ -f "$SOURCE_TAGS" ]; then
  NEW_TAGS_HASH=$(sha256sum "$SOURCE_TAGS" | awk '{print $1}')
fi

# ─── Read OLD tags hash from previous deploy of THIS project ─────────────────
HASH_FILE="$DEPLOY_DIR/.last-tags-hash"
OLD_TAGS_HASH=""
if [ -f "$HASH_FILE" ]; then
  OLD_TAGS_HASH=$(tr -d '\r\n[:space:]' < "$HASH_FILE")
fi

mkdir -p "$DEPLOY_DIR"

# ─── Preserve existing tags.json (mtime + content) before bulk copy ─────────
EXISTING_TAGS="$DEPLOY_DIR/ignition/tags/tags.json"
EXISTING_TAGS_BACKUP=""
if [ -f "$EXISTING_TAGS" ]; then
  EXISTING_TAGS_BACKUP="$(mktemp)"
  cp -p "$EXISTING_TAGS" "$EXISTING_TAGS_BACKUP"
fi

# ─── Purane views delete karo taaki removed views bhi haten ──────────────────
echo "Copying project files..."
VIEWS_DIR="$DEPLOY_DIR/com.inductiveautomation.perspective/views"
if [ -d "$VIEWS_DIR" ]; then
  echo "  Cleaning old views folder..."
  rm -rf "$VIEWS_DIR"
  echo "  ✓ Old views removed"
fi

cp -rf "$SOURCE_DIR/." "$DEPLOY_DIR/"
echo "  ✓ Project files updated"

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

# ─── Decide if tags actually changed for THIS project ────────────────────────
echo ""
echo "DEBUG source tags:    '$SOURCE_TAGS'"
echo "DEBUG new tags hash:  '${NEW_TAGS_HASH:0:16}...'"
echo "DEBUG old tags hash:  '${OLD_TAGS_HASH:0:16}${OLD_TAGS_HASH:+...}'"

if [ -z "$TAGS_ROOT" ]; then
  TAGS_ROOT="$DEPLOY_ROOT/$PROJECT_NAME/ignition/tags"
  echo "  ℹ tags_root was empty — auto-built: $TAGS_ROOT"
fi

TAGS_CHANGED=false

if [ -z "$NEW_TAGS_HASH" ]; then
  echo "  ℹ No tags.json in project source — skipping tags deploy"
elif [ -z "$OLD_TAGS_HASH" ]; then
  echo "  ℹ No previous hash recorded for $PROJECT_NAME — first-time tag deploy"
  TAGS_CHANGED=true
elif [ "$NEW_TAGS_HASH" != "$OLD_TAGS_HASH" ]; then
  echo "  ℹ tags.json hash changed for $PROJECT_NAME — will deploy and reload"
  TAGS_CHANGED=true
else
  echo "  ✓ tags.json unchanged for $PROJECT_NAME — skipping tag copy and tag reload"
fi

# ─── Restore original tags.json mtime if no content change ───────────────────
if [ "$TAGS_CHANGED" = false ] && [ -n "$EXISTING_TAGS_BACKUP" ] && [ -f "$EXISTING_TAGS_BACKUP" ]; then
  cp -p "$EXISTING_TAGS_BACKUP" "$EXISTING_TAGS"
  echo "  ✓ Restored original tags.json mtime (no content change)"
fi
[ -n "$EXISTING_TAGS_BACKUP" ] && [ -f "$EXISTING_TAGS_BACKUP" ] && rm -f "$EXISTING_TAGS_BACKUP"

# ─── Deploy tags + reload (only when changed) ────────────────────────────────
if [ "$TAGS_CHANGED" = true ]; then
  echo ""
  echo "Deploying tags to: $TAGS_ROOT"
  mkdir -p "$TAGS_ROOT"

  DEPLOYED_TAGS="$DEPLOY_DIR/ignition/tags/tags.json"
  DEPLOYED_RESOURCE="$DEPLOY_DIR/ignition/tags/unary-resource.json"

  cp "$DEPLOYED_TAGS" "$TAGS_ROOT/tags.json"
  echo "  ✓ tags.json copied to: $TAGS_ROOT"

  if [ -f "$DEPLOYED_RESOURCE" ]; then
    cp "$DEPLOYED_RESOURCE" "$TAGS_ROOT/unary-resource.json"
    echo "  ✓ unary-resource.json copied"
  elif [ ! -f "$TAGS_ROOT/unary-resource.json" ]; then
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

  echo "$NEW_TAGS_HASH" > "$HASH_FILE"
  echo "  ✓ Recorded new tags hash for $PROJECT_NAME"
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

# ─── Ignition reload (project resources — independent of tags) ───────────────
echo ""
echo "Reloading Ignition resources..."
SCAN_SUCCESS=false

if [ -n "$API_KEY" ]; then
  echo "  - Trying scan API..."

  CONFIG_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/config")

  PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")

  if [ "$CONFIG_CODE" = "200" ] && [ "$PROJECTS_CODE" = "200" ]; then
    echo "    ✓ Config scan triggered (HTTP 200)"
    echo "    ✓ Projects scan triggered (HTTP 200)"
    SCAN_SUCCESS=true
  else
    echo "    ⚠ Scan API failed (config: HTTP $CONFIG_CODE, projects: HTTP $PROJECTS_CODE)"
    echo "    ⚠ Trying WebDev fallback..."
  fi
fi

if [ "$SCAN_SUCCESS" = false ]; then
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
echo "  Tags:     $([ "$TAGS_CHANGED" = true ] && echo "reloaded" || echo "unchanged (skipped)")"
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
