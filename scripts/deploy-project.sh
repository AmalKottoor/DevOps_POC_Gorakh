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

DEPLOY_ROOT=$(grep "^deploy_root:" "$CONFIG_FILE" | sed 's/^deploy_root:[[:space:]]*//' | tr -d '"')
TAGS_ROOT=$(grep "^tags_root:"    "$CONFIG_FILE" | sed 's/^tags_root:[[:space:]]*//'    | tr -d '"')
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

convert_path() {
  local p="$1"
  echo "$p" | sed 's|^\([A-Za-z]\):[/\\]|/\L\1/|' | sed 's|\\|/|g'
}

DEPLOY_ROOT=$(convert_path "$DEPLOY_ROOT")
TAGS_ROOT=$(convert_path "$TAGS_ROOT")

echo "DEBUG deploy_root (converted): '$DEPLOY_ROOT'"
echo "DEBUG tags_root   (converted): '$TAGS_ROOT'"

GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval    echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"
GATEWAY_PASS="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_PASS)"
GATEWAY_USER="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_USER)"

if [ -z "$GATEWAY_URL" ];  then GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"; fi
if [ -z "$API_KEY" ];      then API_KEY="$API_KEY_FROM_CONFIG";         fi
if [ -z "$API_KEY" ] && [ -f "$PROJECT_ROOT/secrets/gateway_api_key" ]; then
  API_KEY=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/gateway_api_key")
fi

if [ -n "$DEPLOY_ROOT" ]; then
  DEPLOY_TARGET="$DEPLOY_ROOT"
else
  DEPLOY_TARGET="$PROJECT_ROOT"
fi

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

# ─── Compute NEW hashes from SOURCE (before any copying) ─────────────────────
SOURCE_TAGS="$SOURCE_DIR/ignition/tags/tags.json"
NEW_TAGS_HASH=""
if [ -f "$SOURCE_TAGS" ]; then
  NEW_TAGS_HASH=$(sha256sum "$SOURCE_TAGS" | awk '{print $1}')
fi

# Hash of the entire project source tree (deterministic, content-only)
NEW_PROJECT_HASH=""
if [ -d "$SOURCE_DIR" ]; then
  NEW_PROJECT_HASH=$(cd "$SOURCE_DIR" && find . -type f 2>/dev/null \
    | sort | xargs sha256sum 2>/dev/null \
    | sha256sum | awk '{print $1}')
fi

# ─── Read OLD hashes from previous deploy of THIS project ────────────────────
HASH_FILE="$DEPLOY_DIR/.last-tags-hash"
PROJECT_HASH_FILE="$DEPLOY_DIR/.last-project-hash"
OLD_TAGS_HASH=""
OLD_PROJECT_HASH=""
[ -f "$HASH_FILE" ]         && OLD_TAGS_HASH=$(tr -d '\r\n[:space:]'    < "$HASH_FILE")
[ -f "$PROJECT_HASH_FILE" ] && OLD_PROJECT_HASH=$(tr -d '\r\n[:space:]' < "$PROJECT_HASH_FILE")

mkdir -p "$DEPLOY_DIR"

# ─── Preserve existing tags.json mtime before bulk copy ─────────────────────
EXISTING_TAGS="$DEPLOY_DIR/ignition/tags/tags.json"
EXISTING_TAGS_BACKUP=""
if [ -f "$EXISTING_TAGS" ]; then
  EXISTING_TAGS_BACKUP="$(mktemp)"
  cp -p "$EXISTING_TAGS" "$EXISTING_TAGS_BACKUP"
fi

# ─── Decide what changed ─────────────────────────────────────────────────────
echo ""
echo "DEBUG new tags hash:    '${NEW_TAGS_HASH:0:16}...'"
echo "DEBUG old tags hash:    '${OLD_TAGS_HASH:0:16}${OLD_TAGS_HASH:+...}'"
echo "DEBUG new project hash: '${NEW_PROJECT_HASH:0:16}...'"
echo "DEBUG old project hash: '${OLD_PROJECT_HASH:0:16}${OLD_PROJECT_HASH:+...}'"

if [ -z "$TAGS_ROOT" ]; then
  TAGS_ROOT="$DEPLOY_ROOT/$PROJECT_NAME/ignition/tags"
fi

TAGS_CHANGED=false
PROJECT_CHANGED=true

# Tags decision
if [ -z "$NEW_TAGS_HASH" ]; then
  echo "  ℹ No tags.json in project source — skipping tags deploy"
elif [ -z "$OLD_TAGS_HASH" ]; then
  echo "  ℹ No previous hash recorded for $PROJECT_NAME tags — first-time tag deploy"
  TAGS_CHANGED=true
elif [ "$NEW_TAGS_HASH" != "$OLD_TAGS_HASH" ]; then
  echo "  ℹ tags.json hash changed — will deploy and reload tags"
  TAGS_CHANGED=true
else
  echo "  ✓ tags.json unchanged — skipping tag copy and tag reload"
fi

# Project content decision
if [ -z "$NEW_PROJECT_HASH" ]; then
  echo "  ℹ Could not compute project hash — assuming changed"
  PROJECT_CHANGED=true
elif [ -z "$OLD_PROJECT_HASH" ]; then
  echo "  ℹ No previous project hash — first-time project deploy"
  PROJECT_CHANGED=true
elif [ "$NEW_PROJECT_HASH" != "$OLD_PROJECT_HASH" ]; then
  echo "  ℹ Project content changed — will copy files and scan projects"
  PROJECT_CHANGED=true
else
  echo "  ✓ Project content unchanged — skipping file copy and project scan"
  PROJECT_CHANGED=false
fi

# ─── Copy project files (only when content changed) ─────────────────────────
if [ "$PROJECT_CHANGED" = true ]; then
  echo ""
  echo "Copying project files..."
  
  # Use rsync to sync files instead of rm -rf (gracefully handles locked files on Windows)
  if command -v rsync &> /dev/null; then
    rsync -a --delete --ignore-errors "$SOURCE_DIR/" "$DEPLOY_DIR/" 2>/dev/null || {
      echo "  ⚠ Some files were locked or inaccessible, deployed what we could"
    }
    echo "  ✓ Project files synced via rsync"
  else
    # Fallback to cp if rsync not available
    cp -rf "$SOURCE_DIR/." "$DEPLOY_DIR/"
    echo "  ✓ Project files updated via cp"
  fi
fi

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

# ─── Restore tags.json mtime if no tag content change ───────────────────────
if [ "$TAGS_CHANGED" = false ] && [ -n "$EXISTING_TAGS_BACKUP" ] && [ -f "$EXISTING_TAGS_BACKUP" ]; then
  cp -p "$EXISTING_TAGS_BACKUP" "$EXISTING_TAGS" 2>/dev/null || true
  echo "  ✓ Restored original tags.json mtime"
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

  echo "$NEW_TAGS_HASH" > "$HASH_FILE"
  echo "  ✓ Recorded new tags hash for $PROJECT_NAME"
fi

# Persist project hash if anything changed
if [ "$PROJECT_CHANGED" = true ] && [ -n "$NEW_PROJECT_HASH" ]; then
  echo "$NEW_PROJECT_HASH" > "$PROJECT_HASH_FILE"
fi

# ─── Wait & health check (always run) ────────────────────────────────────────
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

# ─── Trigger scans only for what actually changed ────────────────────────────
echo ""
echo "Reloading Ignition resources..."

if [ "$TAGS_CHANGED" = false ] && [ "$PROJECT_CHANGED" = false ]; then
  echo "  ⊘ Nothing changed — skipping ALL scan calls (gateway untouched)"
else
  if [ -n "$API_KEY" ]; then
    echo "  - Trying scan API..."

    CONFIG_CODE="skipped"
    if [ "$TAGS_CHANGED" = true ]; then
      CONFIG_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
        -H "X-Ignition-API-Token: $API_KEY" \
        -X POST "${GATEWAY_URL}/data/api/v1/scan/config")
    fi

    PROJECTS_CODE="skipped"
    if [ "$PROJECT_CHANGED" = true ]; then
      PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
        -H "X-Ignition-API-Token: $API_KEY" \
        -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")
    fi

    if [ "$TAGS_CHANGED" = true ]; then
      [ "$CONFIG_CODE" = "200" ] && echo "    ✓ Config scan triggered (HTTP 200)" \
                                  || echo "    ⚠ Config scan: HTTP $CONFIG_CODE"
    else
      echo "    ⊘ Config scan skipped (no tag changes)"
    fi

    if [ "$PROJECT_CHANGED" = true ]; then
      [ "$PROJECTS_CODE" = "200" ] && echo "    ✓ Projects scan triggered (HTTP 200)" \
                                   || echo "    ⚠ Projects scan: HTTP $PROJECTS_CODE"
    else
      echo "    ⊘ Projects scan skipped (no project changes)"
    fi
  fi
fi

echo ""
echo "=========================================="
echo "✓ Project deployed successfully!"
echo "  Project:  $PROJECT_NAME"
echo "  Files:    $([ "$PROJECT_CHANGED" = true ] && echo "updated" || echo "unchanged (skipped)")"
echo "  Tags:     $([ "$TAGS_CHANGED" = true ] && echo "reloaded" || echo "unchanged (skipped)")"
echo "  Location: $DEPLOY_DIR"
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
