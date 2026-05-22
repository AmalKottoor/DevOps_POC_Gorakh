#!/bin/bash
set -e

# Usage:
# ./deploy-project.sh <environment> <project_source>

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

ENVIRONMENT_INPUT=$1
PROJECT_SOURCE=$2

if [ -z "$ENVIRONMENT_INPUT" ] || [ -z "$PROJECT_SOURCE" ]; then
  echo "Error: Missing arguments"
  echo "Usage: ./deploy-project.sh <environment> <project_dir|zip>"
  exit 1
fi

# ============================================================
# ENVIRONMENT MAPPING (MATCH STAGING)
# ============================================================
case "$ENVIRONMENT_INPUT" in
  staging) ENVIRONMENT="staging"; ENV_VAR_PREFIX="STAGING" ;;
  linux)   ENVIRONMENT="linux";   ENV_VAR_PREFIX="LINUX" ;;
  dev)     ENVIRONMENT="dev";     ENV_VAR_PREFIX="DEV" ;;
  prod)    ENVIRONMENT="prod";    ENV_VAR_PREFIX="PROD" ;;
  *)
    echo "Unknown environment: $ENVIRONMENT_INPUT"
    exit 1
    ;;
esac

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "Config not found: $CONFIG_FILE"
  exit 1
fi

# ============================================================
# LOAD CONFIG (same as staging)
# ============================================================
DEPLOY_ROOT=$(grep "^deploy_root:" "$CONFIG_FILE" | awk '{print $2}' | tr -d '"')
GATEWAY_URL=$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)
API_KEY=$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)
GATEWAY_USER=$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_USER)
GATEWAY_PASS=$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_PASS)

DEPLOY_TARGET="${DEPLOY_ROOT:-$PROJECT_ROOT}"

# ============================================================
# HEALTH CHECK
# ============================================================
echo "Checking gateway..."
curl -sf "${GATEWAY_URL}/StatusPing" > /dev/null
echo "✓ Gateway OK"

# ============================================================
# HANDLE SOURCE
# ============================================================
IS_ZIP=false

if [[ "$PROJECT_SOURCE" == *.zip ]]; then
  IS_ZIP=true
fi

if [ "$IS_ZIP" = true ]; then
  TEMP_DIR=$(mktemp -d)
  unzip -q "$PROJECT_SOURCE" -d "$TEMP_DIR"

  # handle zip with root folder
  if [ $(find "$TEMP_DIR" -maxdepth 1 -type d | wc -l) -eq 2 ]; then
    SOURCE_DIR=$(find "$TEMP_DIR" -mindepth 1 -maxdepth 1 -type d)
  else
    SOURCE_DIR="$TEMP_DIR"
  fi

  PROJECT_NAME=$(basename "$PROJECT_SOURCE" .zip)
else
  SOURCE_DIR="$PROJECT_SOURCE"
  PROJECT_NAME=$(basename "$PROJECT_SOURCE")
fi

DEPLOY_DIR="$DEPLOY_TARGET/$PROJECT_NAME"

echo ""
echo "=========================================="
echo "Deploying:   $PROJECT_NAME"
echo "Environment: $ENVIRONMENT"
echo "Target:      $DEPLOY_DIR"
echo "=========================================="

# ============================================================
# CLEAN OLD RESOURCES (CRITICAL - SAME AS STAGING)
# ============================================================
echo "Cleaning old resources..."

mkdir -p "$DEPLOY_DIR"

rm -rf "$DEPLOY_DIR/com.inductiveautomation.perspective/views" || true
rm -rf "$DEPLOY_DIR/com.inductiveautomation.ignition.named-query" || true
rm -rf "$DEPLOY_DIR/script-python" || true
rm -rf "$DEPLOY_DIR/com.inductiveautomation.webdev" || true
rm -rf "$DEPLOY_DIR/com.inductiveautomation.reporting" || true

echo "✓ Cleanup done"

# ============================================================
# COPY FILES (NO NESTING BUG)
# ============================================================
echo "Copying files..."

cp -rf "$SOURCE_DIR/." "$DEPLOY_DIR/"

echo "✓ Files copied"

echo "DEBUG: deployed structure"
ls -1 "$DEPLOY_DIR"

# ============================================================
# WAIT (IMPORTANT)
# ============================================================
echo ""
echo "Waiting for Ignition sync..."
sleep 15

# ============================================================
# TRIGGER SCAN
# ============================================================
SCAN_SUCCESS=false

if [ -n "$API_KEY" ]; then
  echo "Triggering scans..."

  CONFIG=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/config")

  PROJECTS=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")

  echo "Config Scan:  $CONFIG"
  echo "Project Scan: $PROJECTS"

  if [ "$CONFIG" = "200" ] && [ "$PROJECTS" = "200" ]; then
    SCAN_SUCCESS=true
  fi
fi

# ============================================================
# WEBDEV RELOAD (SAME AS STAGING FALLBACK)
# ============================================================
if [ "$SCAN_SUCCESS" = false ]; then
  echo "Trying WebDev reload..."

  if [ -n "$GATEWAY_USER" ] && [ -n "$GATEWAY_PASS" ]; then
    CODE=$(curl -s -o /tmp/reload.log -w "%{http_code}" \
      -u "$GATEWAY_USER:$GATEWAY_PASS" \
      "${GATEWAY_URL}/system/webdev/${PROJECT_NAME}/api/reload")

    if [ "$CODE" = "200" ]; then
      echo "✓ WebDev reload success"
    else
      echo "⚠ WebDev reload failed ($CODE)"
      cat /tmp/reload.log
    fi
  else
    echo "⚠ Missing gateway user/pass"
    echo "Ignition will auto-detect changes"
  fi
fi

# ============================================================
# CLEAN TEMP
# ============================================================
[ "$IS_ZIP" = true ] && rm -rf "$TEMP_DIR"

# ============================================================
# FINAL OUTPUT
# ============================================================
echo ""
echo "=========================================="
echo "✅ DEPLOYMENT SUCCESS"
echo "=========================================="
echo "Project:  $PROJECT_NAME"
echo "Env:      $ENVIRONMENT"
echo "Location: $DEPLOY_DIR"
echo "Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
