#!/bin/bash
set -e

# =============================================================================
# deploy-project.sh
# Deploys Ignition project files (views, named queries, scripts, etc.)
# Tags are handled separately by deploy-tags.sh
# =============================================================================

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

DEPLOY_ROOT=$(grep "^deploy_root:" "$CONFIG_FILE" | sed 's/^deploy_root:[[:space:]]*//' | tr -d '"')
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

convert_path() {
  local p="$1"
  echo "$p" | sed 's|^\([A-Za-z]\):[/\\]|/\L\1/|' | sed 's|\\|/|g'
}

DEPLOY_ROOT=$(convert_path "$DEPLOY_ROOT")
echo "DEBUG deploy_root (converted): '$DEPLOY_ROOT'"

GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval    echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"
GATEWAY_PASS="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_PASS)"
GATEWAY_USER="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_USER)"

if [ -z "$GATEWAY_URL" ]; then GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"; fi
if [ -z "$API_KEY" ];     then API_KEY="$API_KEY_FROM_CONFIG";         fi
if [ -z "$API_KEY" ] && [ -f "$PROJECT_ROOT/secrets/gateway_api_key" ]; then
  API_KEY=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/gateway_api_key")
fi

DEPLOY_TARGET="${DEPLOY_ROOT:-$PROJECT_ROOT}"

if [ "$IS_ZIP" = true ]; then
  TEMP_DIR=$(mktemp -d)
  unzip -q "$PROJECT_SOURCE" -d "$TEMP_DIR"

  ZIP_BASENAME=$(basename "$PROJECT_SOURCE" .zip)
  PROJECT_NAME=$(echo "$ZIP_BASENAME" \
    | sed -E 's/-+[v]?[0-9]+\.[0-9]+\.[0-9]+(-[a-f0-9]+)?$//' \
    | sed -E 's/-+[a-f0-9]{7,}$//')
  [ -z "$PROJECT_NAME" ] || [ "$PROJECT_NAME" = "$ZIP_BASENAME" ] && PROJECT_NAME="$ZIP_BASENAME"

  DIRECT_FILES=$(find "$TEMP_DIR" -maxdepth 1 -type f | wc -l)
  DIRECT_DIRS=$(find "$TEMP_DIR" -maxdepth 1 -mindepth 1 -type d | wc -l)

  if [ "$DIRECT_FILES" -eq 0 ] && [ "$DIRECT_DIRS" -eq 1 ]; then
    SINGLE_DIR=$(find "$TEMP_DIR" -maxdepth 1 -mindepth 1 -type d)
    echo "  ZIP has single root folder: $(basename "$SINGLE_DIR") - unwrapping..."
    SOURCE_DIR="$SINGLE_DIR"
  else
    SOURCE_DIR="$TEMP_DIR"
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

# =========================================================
# HASH CHECK — skip if nothing changed
# =========================================================
NEW_PROJECT_HASH=""
if [ -d "$SOURCE_DIR" ]; then
  NEW_PROJECT_HASH=$(cd "$SOURCE_DIR" && find . -type f 2>/dev/null \
    | sort | xargs sha256sum 2>/dev/null \
    | sha256sum | awk '{print $1}')
fi

if [ -n "$GITHUB_WORKSPACE" ]; then
  CACHE_DIR="$GITHUB_WORKSPACE/.cache/project-hashes"
else
  CACHE_DIR="$PROJECT_ROOT/.cache/project-hashes"
fi
mkdir -p "$CACHE_DIR"
PROJECT_HASH_FILE="$CACHE_DIR/${PROJECT_NAME}.hash"

OLD_PROJECT_HASH=""
[ -f "$PROJECT_HASH_FILE" ] && OLD_PROJECT_HASH=$(tr -d '\r\n[:space:]' < "$PROJECT_HASH_FILE")

mkdir -p "$DEPLOY_DIR"

echo ""
echo "DEBUG new project hash: '${NEW_PROJECT_HASH:0:16}...'"
echo "DEBUG old project hash: '${OLD_PROJECT_HASH:0:16}${OLD_PROJECT_HASH:+...}'"

PROJECT_CHANGED=true
if [ -z "$NEW_PROJECT_HASH" ]; then
  echo "  [INFO] Could not compute hash - assuming changed"
elif [ -z "$OLD_PROJECT_HASH" ]; then
  echo "  [INFO] No previous hash - first-time deploy"
elif [ "$NEW_PROJECT_HASH" != "$OLD_PROJECT_HASH" ]; then
  echo "  [INFO] Project changed - deploying"
else
  echo "  [OK] Project unchanged - skipping"
  PROJECT_CHANGED=false
fi

# =========================================================
# COPY FILES — clean stale resources first
# =========================================================
if [ "$PROJECT_CHANGED" = true ]; then
  echo ""
  echo "Cleaning stale Ignition resource folders..."

  # Views
  VIEWS_DIR="$DEPLOY_DIR/com.inductiveautomation.perspective/views"
  if [ -d "$VIEWS_DIR" ]; then
    rm -rf "$VIEWS_DIR" 2>/dev/null || {
      find "$VIEWS_DIR" -type f -exec rm -f {} \; 2>/dev/null || true
      find "$VIEWS_DIR" -mindepth 1 -type d -empty -delete 2>/dev/null || true
    }
    echo "  [OK] Old views removed"
  fi

  # Named Queries
  NAMED_QUERY_DIR="$DEPLOY_DIR/com.inductiveautomation.ignition.named-query"
  if [ -d "$NAMED_QUERY_DIR" ]; then
    rm -rf "$NAMED_QUERY_DIR"
    echo "  [OK] Old named queries removed"
  fi

  # Scripts
  SCRIPTS_DIR="$DEPLOY_DIR/script-python"
  if [ -d "$SCRIPTS_DIR" ]; then
    rm -rf "$SCRIPTS_DIR"
    echo "  [OK] Old scripts removed"
  fi

  # WebDev
  WEBDEV_DIR="$DEPLOY_DIR/com.inductiveautomation.webdev"
  if [ -d "$WEBDEV_DIR" ]; then
    rm -rf "$WEBDEV_DIR"
    echo "  [OK] Old webdev resources removed"
  fi

  # Reporting
  REPORTING_DIR="$DEPLOY_DIR/com.inductiveautomation.reporting"
  if [ -d "$REPORTING_DIR" ]; then
    rm -rf "$REPORTING_DIR"
    echo "  [OK] Old reporting resources removed"
  fi

  echo ""
  echo "Copying project files..."
  cp -rf "$SOURCE_DIR/." "$DEPLOY_DIR/"
  echo "  [OK] Project files updated"
fi

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

# =========================================================
# WAIT + HEALTH CHECK
# =========================================================
echo ""
echo "Waiting 15 seconds for Ignition to process files..."
sleep 15

echo ""
echo "Verifying gateway health..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "[FAIL] Gateway not responding at ${GATEWAY_URL}"
  exit 1
fi
echo "[OK] Gateway is healthy"

# =========================================================
# RELOAD — config + projects scan
# =========================================================
echo ""
echo "Reloading project resources..."

if [ "$PROJECT_CHANGED" = true ]; then
  SCAN_SUCCESS=false

  if [ -n "$API_KEY" ]; then
    # Config scan — picks up named queries, scripts, tags, webdev
    CONFIG_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/config")
    [ "$CONFIG_CODE" = "200" ] \
      && echo "  [OK] Config scan triggered (HTTP 200)" \
      || echo "  [WARN] Config scan: HTTP $CONFIG_CODE"

    # Projects scan — picks up views, project resources
    PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")
    [ "$PROJECTS_CODE" = "200" ] \
      && echo "  [OK] Projects scan triggered (HTTP 200)" \
      || echo "  [WARN] Projects scan: HTTP $PROJECTS_CODE"

    [ "$CONFIG_CODE" = "200" ] && [ "$PROJECTS_CODE" = "200" ] && SCAN_SUCCESS=true
  fi

  # WebDev fallback
  if [ "$SCAN_SUCCESS" = false ]; then
    if [ -n "$GATEWAY_USER" ] && [ -n "$GATEWAY_PASS" ]; then
      echo "  Trying WebDev fallback reload..."
      RELOAD_CODE=$(curl -s -o /tmp/webdev_response.txt -w "%{http_code}" \
        -u "${GATEWAY_USER}:${GATEWAY_PASS}" \
        -X GET \
        "${GATEWAY_URL}/system/webdev/${PROJECT_NAME}/api/reload")
      if [ "$RELOAD_CODE" = "200" ]; then
        echo "  [OK] WebDev reload successful (HTTP 200)"
      else
        echo "  [WARN] WebDev reload failed (HTTP $RELOAD_CODE)"
        echo "  [WARN] Files copied - Ignition will auto-detect changes shortly"
      fi
    else
      echo "  [WARN] No API key or credentials - skipping scan"
      echo "  [WARN] Files copied - Ignition will auto-detect changes shortly"
    fi
  fi

else
  echo "  [SKIP] No changes - skipping scan"
fi

# =========================================================
# SAVE HASH
# =========================================================
[ "$PROJECT_CHANGED" = true ] && [ -n "$NEW_PROJECT_HASH" ] && \
  echo "$NEW_PROJECT_HASH" > "$PROJECT_HASH_FILE"

echo ""
echo "=========================================="
echo "[OK] Project deploy complete!"
echo "  Project:  $PROJECT_NAME"
echo "  Files:    $([ "$PROJECT_CHANGED" = true ] && echo "updated" || echo "unchanged (skipped)")"
echo "  Location: $DEPLOY_DIR"
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
