#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1
PROJECT_SOURCE=$2

if [ -z "$ENVIRONMENT_INPUT" ] || [ -z "$PROJECT_SOURCE" ]; then
  echo "Error: Missing required arguments"
  echo "Usage: ./scripts/deploy-project.sh <environment> <project_directory>"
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

if [ ! -d "$PROJECT_SOURCE" ]; then
  echo "Error: Project source not found: $PROJECT_SOURCE"
  exit 1
fi

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Config file not found: $CONFIG_FILE"
  exit 1
fi

# ─── Read config values
DEPLOY_ROOT=$(grep "^deploy_root:" "$CONFIG_FILE" | sed 's/^deploy_root:[[:space:]]*//' | tr -d '"')
TAGS_ROOT=$(grep "^tags_root:"    "$CONFIG_FILE" | sed 's/^tags_root:[[:space:]]*//'    | tr -d '"')
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

# ─── Convert Windows paths to Git Bash compatible paths
convert_path() {
  local p="$1"
  echo "$p" | sed 's|^\([A-Za-z]\):[/\\]|/\L\1/|' | sed 's|\\|/|g'
}

DEPLOY_ROOT=$(convert_path "$DEPLOY_ROOT")
TAGS_ROOT=$(convert_path "$TAGS_ROOT")

echo "DEBUG deploy_root (converted): '$DEPLOY_ROOT'"
echo "DEBUG tags_root   (converted): '$TAGS_ROOT'"

# ─── Resolve credentials
GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval    echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"
GATEWAY_PASS="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_PASS)"
GATEWAY_USER="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_USER)"

if [ -z "$GATEWAY_URL" ];  then GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"; fi
if [ -z "$API_KEY" ];      then API_KEY="$API_KEY_FROM_CONFIG";         fi
if [ -z "$API_KEY" ] && [ -f "$PROJECT_ROOT/secrets/gateway_api_key" ]; then
  API_KEY=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/gateway_api_key")
fi

# ─── Deploy root
if [ -n "$DEPLOY_ROOT" ]; then
  DEPLOY_TARGET="$DEPLOY_ROOT"
else
  DEPLOY_TARGET="$PROJECT_ROOT"
fi

PROJECT_NAME=$(basename "$PROJECT_SOURCE")
SOURCE_DIR="$PROJECT_SOURCE"
DEPLOY_DIR="$DEPLOY_TARGET/$PROJECT_NAME"

echo "=========================================="
echo "Deploying Project: $PROJECT_NAME"
echo "Environment:       $ENVIRONMENT"
echo "=========================================="

echo "Deploying to: $DEPLOY_DIR"
mkdir -p "$DEPLOY_DIR"

# ══════════════════════════════════════════════════
# Git diff — sirf changed/deleted files handle karo
# Manually added files TOUCH NAHI HONGI
# ══════════════════════════════════════════════════
echo ""
echo "Detecting changes from git..."

# Git root dhundho
GIT_ROOT=$(git -C "$PROJECT_ROOT" rev-parse --show-toplevel 2>/dev/null || echo "$PROJECT_ROOT")
echo "  Git root: $GIT_ROOT"

# Debug git log
echo "  Recent commits:"
git -C "$GIT_ROOT" log --oneline -3 2>/dev/null || echo "  (no git log available)"

PREV_COMMIT=$(git -C "$GIT_ROOT" rev-parse HEAD~1 2>/dev/null || echo "")
echo "  HEAD~1: ${PREV_COMMIT:-NOT FOUND}"

if [ -z "$PREV_COMMIT" ]; then
  echo "  ⚠ No previous commit — fetch-depth too shallow or first deploy"
  echo "  ⚠ Copying all files as fallback"
  FIRST_DEPLOY=true
else
  FIRST_DEPLOY=false

  # Jo files delete hui hain
  DELETED_FILES=$(git -C "$GIT_ROOT" diff --name-only --diff-filter=D HEAD~1 HEAD -- "projects/$PROJECT_NAME/" 2>/dev/null || echo "")

  # Jo files add/modify hui hain
  CHANGED_FILES=$(git -C "$GIT_ROOT" diff --name-only --diff-filter=ACM HEAD~1 HEAD -- "projects/$PROJECT_NAME/" 2>/dev/null || echo "")

  echo "  Changed/Added : $(echo "$CHANGED_FILES" | grep -c . 2>/dev/null || echo 0)"
  echo "  Deleted       : $(echo "$DELETED_FILES" | grep -c . 2>/dev/null || echo 0)"

  if [ -n "$DELETED_FILES" ]; then
    echo "  Deleted files list:"
    echo "$DELETED_FILES" | while read -r f; do echo "    - $f"; done
  fi

  if [ -n "$CHANGED_FILES" ]; then
    echo "  Changed files list:"
    echo "$CHANGED_FILES" | while read -r f; do echo "    - $f"; done
  fi
fi

echo ""
echo "Syncing project files..."

if [ "$FIRST_DEPLOY" = true ]; then
  cp -rf "$SOURCE_DIR/." "$DEPLOY_DIR/"
  echo "  ✓ All files copied (first/fallback deploy)"

else
  # ── Step 1: Deleted files — deploy se bhi hatao
  if [ -n "$DELETED_FILES" ]; then
    echo "  Removing deleted files..."
    while IFS= read -r file; do
      [ -z "$file" ] && continue

      # "projects/ProjectName/path/to/file" → "path/to/file"
      RELATIVE="${file#projects/$PROJECT_NAME/}"
      DEPLOY_FILE="$DEPLOY_DIR/$RELATIVE"

      if [ -f "$DEPLOY_FILE" ]; then
        rm -f "$DEPLOY_FILE"
        echo "    ✗ Deleted: $RELATIVE"

        # Empty folder bhi hatao
        PARENT_DIR=$(dirname "$DEPLOY_FILE")
        if [ -d "$PARENT_DIR" ] && [ -z "$(ls -A "$PARENT_DIR")" ]; then
          rm -rf "$PARENT_DIR"
          echo "    ✗ Removed empty folder: $(dirname "$RELATIVE")"
        fi
      else
        echo "    ⚠ Not found in deploy (already gone?): $RELATIVE"
      fi
    done <<< "$DELETED_FILES"
  else
    echo "  ✓ No deleted files"
  fi

  # ── Step 2: Changed/Added files — copy karo
  if [ -n "$CHANGED_FILES" ]; then
    echo "  Copying changed/added files..."
    while IFS= read -r file; do
      [ -z "$file" ] && continue

      RELATIVE="${file#projects/$PROJECT_NAME/}"
      SOURCE_FILE="$SOURCE_DIR/$RELATIVE"
      DEPLOY_FILE="$DEPLOY_DIR/$RELATIVE"

      if [ -f "$SOURCE_FILE" ]; then
        mkdir -p "$(dirname "$DEPLOY_FILE")"
        cp -f "$SOURCE_FILE" "$DEPLOY_FILE"
        echo "    ✓ Updated: $RELATIVE"
      else
        echo "    ⚠ Source not found: $RELATIVE"
      fi
    done <<< "$CHANGED_FILES"
  else
    echo "  ✓ No changed files"
  fi

  echo "  ✓ Sync complete — manually added files untouched"
fi

# ─── Tags deploy
TAGS_SOURCE="$DEPLOY_DIR/ignition/tags/tags.json"
RESOURCE_SOURCE="$DEPLOY_DIR/ignition/tags/unary-resource.json"

echo ""
echo "DEBUG tags_source: '$TAGS_SOURCE'"
echo "DEBUG tags_source exists: $([ -f "$TAGS_SOURCE" ] && echo YES || echo NO)"

if [ -z "$TAGS_ROOT" ]; then
  TAGS_ROOT="$DEPLOY_ROOT/$PROJECT_NAME/ignition/tags"
  echo "  ℹ tags_root was empty — auto-built: $TAGS_ROOT"
fi

echo "DEBUG tags_root final: '$TAGS_ROOT'"

if [ -f "$TAGS_SOURCE" ]; then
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
  echo "  ℹ No tags.json found at: $TAGS_SOURCE — skipping tags deploy"
fi

# ─── Wait for Ignition to process
echo ""
echo "Waiting 15 seconds for Ignition to process files..."
sleep 15
echo "  ✓ Done waiting"

# ─── Gateway health check
echo ""
echo "Verifying gateway health..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "✗ Gateway not responding at ${GATEWAY_URL}"
  exit 1
fi
echo "✓ Gateway is healthy"

# ─── Ignition reload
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
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
