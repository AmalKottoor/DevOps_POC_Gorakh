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
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

# ─── Convert Windows paths to Git Bash compatible paths ──────────────────────
convert_path() {
  local p="$1"
  echo "$p" | sed 's|^\([A-Za-z]\):[/\\]|/\L\1/|' | sed 's|\\|/|g'
}

DEPLOY_ROOT=$(convert_path "$DEPLOY_ROOT")

# ─── Resolve credentials ──────────────────────────────────────────────────────
GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"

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
echo "Mode:              FILES + /scan/projects"
echo "=========================================="

DEPLOY_DIR="$DEPLOY_TARGET/$PROJECT_NAME"
echo "Deploying to: $DEPLOY_DIR"

mkdir -p "$DEPLOY_DIR"

# ─── CRITICAL: Copy files EXCLUDING tags folder ───────────────────────────────
echo ""
echo "Copying project files (excluding tags)..."

if command -v rsync &> /dev/null; then
  rsync -av --exclude='ignition/tags' \
            --exclude='ignition/tags/*' \
            "$SOURCE_DIR/" "$DEPLOY_DIR/" > /dev/null 2>&1
  echo "  ✓ Project files updated (rsync, tags excluded)"
else
  cp -rf "$SOURCE_DIR/." "$DEPLOY_DIR/"
  
  if [ -d "$DEPLOY_DIR/ignition/tags" ]; then
    rm -rf "$DEPLOY_DIR/ignition/tags"
    echo "  ✓ Project files updated (tags folder removed)"
  else
    echo "  ✓ Project files updated"
  fi
fi

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

# ─── Gateway health check ─────────────────────────────────────────────────────
echo ""
echo "Verifying gateway health..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "✗ Gateway not responding at ${GATEWAY_URL}"
  exit 1
fi
echo "✓ Gateway is healthy"

# ─── ONLY /scan/projects API (NO WebDev) ──────────────────────────────────────
echo ""
echo "Reloading Ignition projects..."

if [ -z "$API_KEY" ]; then
  echo "✗ API Key not configured"
  exit 1
fi

echo "  - Calling /data/api/v1/scan/projects..."

PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")

if [ "$PROJECTS_CODE" = "200" ]; then
  echo "    ✓ Projects scan triggered (HTTP 200)"
else
  echo "    ✗ API failed (HTTP $PROJECTS_CODE)"
  exit 1
fi

# ─── Wait for processing ──────────────────────────────────────────────────────
echo ""
echo "Waiting for Ignition to process..."
sleep 3

echo ""
echo "=========================================="
echo "✓ Project deployed successfully!"
echo "  Project:    $PROJECT_NAME"
echo "  Location:   $DEPLOY_DIR"
echo "  Gateway:    ${GATEWAY_URL}/web/home"
echo ""
echo "  Files:      ✓ Updated"
echo "  Tags:       ✓ EXCLUDED (not copied)"
echo "  API Call:   ✓ /scan/projects only"
echo "  Restart:    ✗ NOT needed"
echo "=========================================="
