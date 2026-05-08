#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1

if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Missing required argument"
  echo "Usage: ./scripts/deploy-modules.sh <environment>"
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

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Config file not found: $CONFIG_FILE"
  exit 1
fi

# ─── Read config values
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
IGNITION_MODULES_DIR=$(grep "^ignition_modules_dir:" "$CONFIG_FILE" | sed 's/^ignition_modules_dir:[[:space:]]*//' | tr -d '"')

# ─── Convert Windows paths
convert_path() {
  local p="$1"
  echo "$p" | sed 's|^\([A-Za-z]\):[/\\]|/\L\1/|' | sed 's|\\|/|g'
}

# ─── Fallback default path
if [ -z "$IGNITION_MODULES_DIR" ]; then
  IGNITION_MODULES_DIR="/c/Program Files/Inductive Automation/Ignition/user-lib/modules"
else
  IGNITION_MODULES_DIR=$(convert_path "$IGNITION_MODULES_DIR")
fi

# ─── Resolve credentials
GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"

if [ -z "$GATEWAY_URL" ]; then GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"; fi
if [ -z "$API_KEY" ];     then API_KEY="$API_KEY_FROM_CONFIG"; fi
if [ -z "$API_KEY" ] && [ -f "$PROJECT_ROOT/secrets/gateway_api_key" ]; then
  API_KEY=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/gateway_api_key")
fi

MODULES_SOURCE="$PROJECT_ROOT/third-party-modules"

echo "=========================================="
echo "Deploying Modules"
echo "Environment: $ENVIRONMENT"
echo "Source:      $MODULES_SOURCE"
echo "Target:      $IGNITION_MODULES_DIR"
echo "=========================================="

# ─── Check source folder
if [ ! -d "$MODULES_SOURCE" ]; then
  echo "✗ third-party-modules folder not found"
  exit 1
fi

HAS_FILES=false
for f in "$MODULES_SOURCE"/*.modl "$MODULES_SOURCE"/*.jar; do
  [ -f "$f" ] && HAS_FILES=true && break
done

if [ "$HAS_FILES" = false ]; then
  echo "⚠ No .modl/.jar files found, skipping"
  exit 0
fi

# ─── Create target if not exists
mkdir -p "$IGNITION_MODULES_DIR"

# ─── Copy modules
echo ""
echo "Copying modules..."
for modl_file in "$MODULES_SOURCE"/*.modl "$MODULES_SOURCE"/*.jar; do
  [ -f "$modl_file" ] || continue
  filename=$(basename "$modl_file")
  echo "  Copying: $filename"
  cp "$modl_file" "$IGNITION_MODULES_DIR/"
  echo "  ✓ $filename copied"
done

echo ""
echo "=========================================="
echo "✓ Modules copied!"
echo "  Target: $IGNITION_MODULES_DIR"
echo "=========================================="

# ─── Gateway health check
echo ""
echo "Verifying gateway..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "✗ Gateway not responding"
  exit 1
fi
echo "✓ Gateway is healthy"

# ─── Scan config
echo ""
echo "Calling scan/config..."
CONFIG_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -X POST "${GATEWAY_URL}/data/api/v1/scan/config")

if [ "$CONFIG_CODE" = "200" ]; then
  echo "  ✓ scan/config successful (HTTP 200)"
else
  echo "  ⚠ scan/config failed (HTTP $CONFIG_CODE)"
fi

# ─── Scan projects
echo ""
echo "Calling scan/projects..."
PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")

if [ "$PROJECTS_CODE" = "200" ]; then
  echo "  ✓ scan/projects successful (HTTP 200)"
else
  echo "  ⚠ scan/projects failed (HTTP $PROJECTS_CODE)"
fi

sleep 5

echo ""
echo "=========================================="
echo "✓ Module deployment complete!"
echo "  Target:  $IGNITION_MODULES_DIR"
echo "  Modules: ✓ Copied"
echo "  Scan:    ✓ Triggered"
echo "=========================================="
