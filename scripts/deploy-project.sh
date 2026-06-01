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
  SOURCE_DIR="$TEMP_DIR"
  ZIP_BASENAME=$(basename "$PROJECT_SOURCE" .zip)
  PROJECT_NAME=$(echo "$ZIP_BASENAME" \
    | sed -E 's/-+[v]?[0-9]+\.[0-9]+\.[0-9]+(-[a-f0-9]+)?$//' \
    | sed -E 's/-+[a-f0-9]{7,}$//')
  [ -z "$PROJECT_NAME" ] || [ "$PROJECT_NAME" = "$ZIP_BASENAME" ] && PROJECT_NAME="$ZIP_BASENAME"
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

# ─── Compute NEW project hash ─────────────────────────────────────────────────
NEW_PROJECT_HASH=""
if [ -d "$SOURCE_DIR" ]; then
  NEW_PROJECT_HASH=$(cd "$SOURCE_DIR" && find . -type f 2>/dev/null \
    | sort | xargs sha256sum 2>/dev/null \
    | sha256sum | awk '{print $1}')
fi

# ─── Read OLD project hash ────────────────────────────────────────────────────
# Store hash files in repo workspace cache, NOT inside Ignition data dir
# which is permission-protected on Windows (C:\Program Files\...).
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
  echo "  ℹ Could not compute project hash — assuming changed"
elif [ -z "$OLD_PROJECT_HASH" ]; then
  echo "  ℹ No previous project hash — first-time deploy"
elif [ "$NEW_PROJECT_HASH" != "$OLD_PROJECT_HASH" ]; then
  echo "  ℹ Project content changed — will copy files and scan projects"
else
  echo "  ✓ Project content unchanged — skipping"
  PROJECT_CHANGED=false
fi

# ─── Copy project files ───────────────────────────────────────────────────────
if [ "$PROJECT_CHANGED" = true ]; then
  echo ""
  echo "Copying project files..."
  VIEWS_DIR="$DEPLOY_DIR/com.inductiveautomation.perspective/views"
  if [ -d "$VIEWS_DIR" ]; then
    echo "  Cleaning old views folder..."
    # On Windows, Ignition may lock files — reset permissions first via icacls
    WIN_VIEWS_DIR=$(cygpath -w "$VIEWS_DIR" 2>/dev/null || echo "$VIEWS_DIR")
    icacls "$WIN_VIEWS_DIR" /grant "Everyone:(OI)(CI)F" /T /Q 2>/dev/null || true
    chmod -R 777 "$VIEWS_DIR" 2>/dev/null || true
    rm -rf "$VIEWS_DIR" 2>/dev/null || {
      echo "  [WARN] Could not fully remove views folder - trying file by file..."
      find "$VIEWS_DIR" -type f -exec rm -f {} \; 2>/dev/null || true
      find "$VIEWS_DIR" -type d -empty -delete 2>/dev/null || true
    }
    echo "  [OK] Old views removed"
  fi
  cp -rf "$SOURCE_DIR/." "$DEPLOY_DIR/"
  echo "  ✓ Project files updated"
fi

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

# ─── Wait & health check ──────────────────────────────────────────────────────
echo ""
echo "Waiting 10 seconds for Ignition..."
sleep 10

echo ""
echo "Verifying gateway health..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "✗ Gateway not responding at ${GATEWAY_URL}"
  exit 1
fi
echo "✓ Gateway is healthy"

# ─── Project scan ─────────────────────────────────────────────────────────────
echo ""
echo "Reloading project resources..."

if [ "$PROJECT_CHANGED" = true ]; then
  if [ -n "$API_KEY" ]; then
    PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")
    [ "$PROJECTS_CODE" = "200" ] \
      && echo "  ✓ Projects scan triggered (HTTP 200)" \
      || echo "  ⚠ Projects scan: HTTP $PROJECTS_CODE"
  else
    echo "  ⚠ No API key — skipping scan"
  fi
else
  echo "  ⊘ No changes — skipping scan"
fi

# ─── Persist project hash ─────────────────────────────────────────────────────
[ "$PROJECT_CHANGED" = true ] && [ -n "$NEW_PROJECT_HASH" ] && echo "$NEW_PROJECT_HASH" > "$PROJECT_HASH_FILE"

echo ""
echo "=========================================="
echo "✓ Project deploy complete!"
echo "  Project:  $PROJECT_NAME"
echo "  Files:    $([ "$PROJECT_CHANGED" = true ] && echo "updated" || echo "unchanged (skipped)")"
echo "  Location: $DEPLOY_DIR"
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
