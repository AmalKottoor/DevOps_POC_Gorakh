#!/bin/bash
set -e

# =============================================================================
# deploy-project.sh
# Deploys only changed Ignition resources using per-resource hash detection
# Dynamically scans source directory - works for ANY project structure
# Merge strategy - existing files on gateway untouched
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
mkdir -p "$DEPLOY_DIR"

# =========================================================
# HASH CACHE — persistent on runner machine
# =========================================================
CACHE_DIR="/c/actions-runner/project-state/${ENVIRONMENT}"
mkdir -p "$CACHE_DIR" 2>/dev/null || true
echo "DEBUG cache dir: $CACHE_DIR"

# =========================================================
# HELPER: compute hash
# =========================================================
compute_hash() {
  local path="$1"
  if [ -d "$path" ]; then
    find "$path" -type f | sort | xargs sha256sum 2>/dev/null | sha256sum | awk '{print $1}'
  elif [ -f "$path" ]; then
    sha256sum "$path" | awk '{print $1}'
  else
    echo ""
  fi
}

# =========================================================
# TRACK SCANS NEEDED
# =========================================================
ANY_CHANGED=false
NEEDS_CONFIG_SCAN=false
NEEDS_PROJECTS_SCAN=false

# =========================================================
# HELPER: get scan type
# =========================================================
get_scan_type() {
  local path="$1"
  case "$path" in
    project.json)
      echo "both" ;;
    com.inductiveautomation.perspective*|com.inductiveautomation.vision*)
      echo "both" ;;
    ignition*)
      echo "both" ;;
    *)
      echo "config" ;;
  esac
}

# =========================================================
# HELPER: deploy one resource if changed
# MERGE strategy — existing files on gateway untouched
# Add/modify from repo → applied on gateway
# Delete from repo     → stays on gateway (no issue)
# =========================================================
deploy_resource() {
  local resource_key="$1"
  local source_rel="$2"
  local dest_rel="$3"
  local scan_type="$4"
  local label="$5"

  local full_source="$SOURCE_DIR/$source_rel"
  local full_dest="$DEPLOY_DIR/$dest_rel"
  local hash_file="$CACHE_DIR/${PROJECT_NAME}_${resource_key}.hash"

  if [ ! -d "$full_source" ] && [ ! -f "$full_source" ]; then
    return 0
  fi

  local new_hash old_hash
  new_hash=$(compute_hash "$full_source")
  old_hash=""
  [ -f "$hash_file" ] && old_hash=$(tr -d '\r\n[:space:]' < "$hash_file")

  echo ""
  echo "  --- $label ---"
  echo "  New hash : ${new_hash:0:16}..."
  echo "  Old hash : ${old_hash:0:16}${old_hash:+...}"

  if [ -n "$new_hash" ] && [ "$new_hash" = "$old_hash" ]; then
    echo "  [OK] Unchanged - skipping"
    return 0
  fi

  echo "  [CHANGED] Deploying $label..."

  # MERGE — no clean, just copy new/changed files over existing
  mkdir -p "$full_dest"
  cp -rf "$full_source/." "$full_dest/"
  echo "  [OK] $label deployed (merged - existing files untouched)"

  # Save new hash
  echo "$new_hash" > "$hash_file"

  ANY_CHANGED=true
  case "$scan_type" in
    config)   NEEDS_CONFIG_SCAN=true ;;
    projects) NEEDS_PROJECTS_SCAN=true ;;
    both)     NEEDS_CONFIG_SCAN=true; NEEDS_PROJECTS_SCAN=true ;;
  esac

  return 0
}

# =========================================================
# DYNAMIC RESOURCE DETECTION
# =========================================================
echo ""
echo "=========================================="
echo "Resource Change Detection"
echo "=========================================="
echo "  Scanning: $SOURCE_DIR"

# Scan top-level directories
while IFS= read -r top_dir; do
  [ -d "$top_dir" ] || continue
  rel_path="${top_dir#$SOURCE_DIR/}"

  # Skip ignition/ at top level — handled subfolder by subfolder below
  if [ "$rel_path" = "ignition" ]; then
    continue
  fi

  resource_key=$(echo "$rel_path" | tr '/.+-' '_' | tr '[:upper:]' '[:lower:]')
  scan_type=$(get_scan_type "$rel_path")
  deploy_resource "$resource_key" "$rel_path" "$rel_path" "$scan_type" "$rel_path"
done < <(find "$SOURCE_DIR" -maxdepth 1 -mindepth 1 -type d | sort)

# Scan ignition/ subfolder resources separately
if [ -d "$SOURCE_DIR/ignition" ]; then
  while IFS= read -r sub_dir; do
    [ -d "$sub_dir" ] || continue
    sub_name=$(basename "$sub_dir")
    rel_path="ignition/$sub_name"
    resource_key="ignition_$(echo "$sub_name" | tr '/.+-' '_' | tr '[:upper:]' '[:lower:]')"
    deploy_resource "$resource_key" "$rel_path" "$rel_path" "both" "ignition/$sub_name"
  done < <(find "$SOURCE_DIR/ignition" -maxdepth 1 -mindepth 1 -type d | sort)
fi

# project.json
if [ -f "$SOURCE_DIR/project.json" ]; then
  deploy_resource "project_json" "project.json" "project.json" "both" "project.json"
fi

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

# =========================================================
# SUMMARY — exit early if nothing changed
# =========================================================
echo ""
echo "=========================================="
echo "Deploy Summary"
echo "=========================================="

if [ "$ANY_CHANGED" = false ]; then
  echo "  [OK] All resources unchanged - skipping reload"
  echo ""
  echo "=========================================="
  echo "[OK] Project deploy complete!"
  echo "  Project:  $PROJECT_NAME"
  echo "  Files:    unchanged (all skipped)"
  echo "  Location: $DEPLOY_DIR"
  echo "  Gateway:  ${GATEWAY_URL}/web/home"
  echo "=========================================="
  exit 0
fi

echo "  Config scan needed  : $NEEDS_CONFIG_SCAN"
echo "  Projects scan needed: $NEEDS_PROJECTS_SCAN"

# =========================================================
# WAIT — only when changes were made
# =========================================================
echo ""
echo "Waiting 15 seconds for Ignition to process files..."
sleep 15

# =========================================================
# HEALTH CHECK
# =========================================================
echo ""
echo "Verifying gateway health..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "[FAIL] Gateway not responding at ${GATEWAY_URL}"
  exit 1
fi
echo "[OK] Gateway is healthy"

# =========================================================
# RELOAD — only when changes were made
# =========================================================
echo ""
echo "Reloading Ignition resources..."
SCAN_SUCCESS=false

if [ -n "$API_KEY" ]; then
  echo "  Trying scan API..."

  if [ "$NEEDS_CONFIG_SCAN" = true ]; then
    CONFIG_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/config")
    echo "  Config scan  : HTTP $CONFIG_CODE"
  fi

  if [ "$NEEDS_PROJECTS_SCAN" = true ]; then
    PROJECTS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")
    echo "  Projects scan: HTTP $PROJECTS_CODE"
  fi

  # Extra wait after scans for Designer to pick up changes
  echo "  Waiting 5 more seconds for scans to complete..."
  sleep 5

  if [ "${CONFIG_CODE:-200}" = "200" ] && [ "${PROJECTS_CODE:-200}" = "200" ]; then
    echo "  [OK] Scans triggered successfully"
    SCAN_SUCCESS=true
  else
    echo "  [WARN] Scan failed - trying WebDev fallback..."
  fi
fi

# WebDev fallback
if [ "$SCAN_SUCCESS" = false ]; then
  if [ -n "$GATEWAY_USER" ] && [ -n "$GATEWAY_PASS" ]; then
    echo "  Trying WebDev reload..."
    RELOAD_CODE=$(curl -s -o /tmp/webdev_response.txt -w "%{http_code}" \
      -u "${GATEWAY_USER}:${GATEWAY_PASS}" \
      -X GET \
      "${GATEWAY_URL}/system/webdev/${PROJECT_NAME}/api/reload")
    if [ "$RELOAD_CODE" = "200" ]; then
      echo "  [OK] WebDev reload successful (HTTP 200)"
      SCAN_SUCCESS=true
    else
      RESPONSE_BODY=$(cat /tmp/webdev_response.txt 2>/dev/null || echo "no response")
      echo "  [WARN] WebDev reload failed (HTTP $RELOAD_CODE): $RESPONSE_BODY"
      echo "  [WARN] Files copied - Ignition will auto-detect changes shortly"
    fi
  else
    echo "  [WARN] No credentials - Ignition will auto-detect changes shortly"
  fi
fi

echo ""
echo "=========================================="
echo "[OK] Project deploy complete!"
echo "  Project:  $PROJECT_NAME"
echo "  Files:    updated (changed resources only - merge strategy)"
echo "  Location: $DEPLOY_DIR"
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
