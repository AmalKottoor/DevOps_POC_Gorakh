#!/bin/bash
set -e

# =============================================================================
# deploy-project.sh
# Universal leaf-level deployment for ANY Ignition project structure
# Every individual resource tracked separately
# Add/modify → deployed, Unchanged → skipped, Delete → stays on gateway
# NOTE: ignition/tags skipped — handled by deploy-tags.sh via API
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1
PROJECT_SOURCE=$2

if [ -z "$ENVIRONMENT_INPUT" ] || [ -z "$PROJECT_SOURCE" ]; then
  echo "Error: Missing required arguments"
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

CACHE_DIR="/c/actions-runner/project-state/${ENVIRONMENT}"
mkdir -p "$CACHE_DIR" 2>/dev/null || true
echo "DEBUG cache dir: $CACHE_DIR"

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

ANY_CHANGED=false
NEEDS_CONFIG_SCAN=false
NEEDS_PROJECTS_SCAN=false

deploy_resource() {
  local resource_key="$1"
  local source_path="$2"
  local dest_path="$3"
  local scan_type="$4"
  local label="$5"

  local hash_file="$CACHE_DIR/${PROJECT_NAME}_${resource_key}.hash"

  if [ ! -d "$source_path" ] && [ ! -f "$source_path" ]; then
    return 0
  fi

  local new_hash old_hash
  new_hash=$(compute_hash "$source_path")
  old_hash=""
  [ -f "$hash_file" ] && old_hash=$(tr -d '\r\n[:space:]' < "$hash_file")

  if [ -n "$new_hash" ] && [ "$new_hash" = "$old_hash" ]; then
    echo "  [SKIP]   $label"
    return 0
  fi

  echo "  [DEPLOY] $label"

  if [ -f "$source_path" ]; then
    mkdir -p "$(dirname "$dest_path")"
    cp -f "$source_path" "$dest_path"
  else
    mkdir -p "$dest_path"
    cp -rf "$source_path/." "$dest_path/"
  fi

  echo "$new_hash" > "$hash_file"

  ANY_CHANGED=true
  case "$scan_type" in
    config)   NEEDS_CONFIG_SCAN=true ;;
    projects) NEEDS_PROJECTS_SCAN=true ;;
    both)     NEEDS_CONFIG_SCAN=true; NEEDS_PROJECTS_SCAN=true ;;
  esac
}

# =========================================================
# LEAF FOLDERS — each subfolder tracked individually
# Everything else tracked as whole folder
# =========================================================
LEAF_FOLDERS="views style-classes named-query script-python event-scripts"

is_leaf_folder() {
  local name="$1"
  for f in $LEAF_FOLDERS; do
    [ "$name" = "$f" ] && return 0
  done
  return 1
}

get_scan_type() {
  local rel="$1"
  case "$rel" in
    com.inductiveautomation.perspective*|com.inductiveautomation.vision*)
      echo "both" ;;
    project.json)
      echo "both" ;;
    ignition*)
      echo "both" ;;
    *)
      echo "config" ;;
  esac
}

echo ""
echo "=========================================="
echo "Resource Change Detection (leaf level)"
echo "=========================================="
echo "  Scanning: $SOURCE_DIR"
echo ""

# project.json
if [ -f "$SOURCE_DIR/project.json" ]; then
  echo "  [project.json]"
  deploy_resource \
    "project_json" \
    "$SOURCE_DIR/project.json" \
    "$DEPLOY_DIR/project.json" \
    "both" \
    "project.json"
fi

# All top-level module folders
while IFS= read -r module_dir; do
  [ -d "$module_dir" ] || continue
  module_name=$(basename "$module_dir")
  [ "$module_name" = "ignition" ] && continue

  echo "  [$module_name]"

  while IFS= read -r sub_dir; do
    [ -d "$sub_dir" ] || continue
    sub_name=$(basename "$sub_dir")
    sub_rel="${sub_dir#$SOURCE_DIR/}"
    scan_type=$(get_scan_type "$sub_rel")

    if is_leaf_folder "$sub_name"; then
      while IFS= read -r leaf_dir; do
        [ -d "$leaf_dir" ] || continue
        leaf_rel="${leaf_dir#$SOURCE_DIR/}"
        leaf_key=$(echo "${PROJECT_NAME}_${leaf_rel}" | tr '/.+ -' '_' | tr '[:upper:]' '[:lower:]')
        deploy_resource \
          "$leaf_key" \
          "$leaf_dir" \
          "$DEPLOY_DIR/$leaf_rel" \
          "$scan_type" \
          "$leaf_rel"
      done < <(find "$sub_dir" -maxdepth 1 -mindepth 1 -type d | sort)
    else
      key=$(echo "${PROJECT_NAME}_${sub_rel}" | tr '/.+ -' '_' | tr '[:upper:]' '[:lower:]')
      deploy_resource \
        "$key" \
        "$sub_dir" \
        "$DEPLOY_DIR/$sub_rel" \
        "$scan_type" \
        "$sub_rel"
    fi

  done < <(find "$module_dir" -maxdepth 1 -mindepth 1 -type d | sort)

done < <(find "$SOURCE_DIR" -maxdepth 1 -mindepth 1 -type d | sort)

# =========================================================
# ignition/ subfolder resources
# =========================================================
IGNITION_DIR="$SOURCE_DIR/ignition"
if [ -d "$IGNITION_DIR" ]; then
  echo "  [ignition/]"

  while IFS= read -r sub_dir; do
    [ -d "$sub_dir" ] || continue
    sub_name=$(basename "$sub_dir")
    sub_rel="ignition/$sub_name"

    # =========================================================
    # SKIP ignition/tags — handled by deploy-tags.sh via API
    # Copying tags folder causes scan/config to overwrite
    # API-imported tags with project file tags
    # =========================================================
    if [ "$sub_name" = "tags" ]; then
      echo "  [SKIP] ignition/tags — handled by deploy-tags.sh"
      continue
    fi

    if is_leaf_folder "$sub_name"; then
      while IFS= read -r leaf_dir; do
        [ -d "$leaf_dir" ] || continue
        leaf_rel="${leaf_dir#$SOURCE_DIR/}"
        leaf_key=$(echo "${PROJECT_NAME}_${leaf_rel}" | tr '/.+ -' '_' | tr '[:upper:]' '[:lower:]')
        deploy_resource \
          "$leaf_key" \
          "$leaf_dir" \
          "$DEPLOY_DIR/$leaf_rel" \
          "both" \
          "$leaf_rel"
      done < <(find "$sub_dir" -maxdepth 1 -mindepth 1 -type d | sort)
    else
      key=$(echo "${PROJECT_NAME}_${sub_rel}" | tr '/.+ -' '_' | tr '[:upper:]' '[:lower:]')
      deploy_resource \
        "$key" \
        "$sub_dir" \
        "$DEPLOY_DIR/$sub_rel" \
        "both" \
        "$sub_rel"
    fi

  done < <(find "$IGNITION_DIR" -maxdepth 1 -mindepth 1 -type d | sort)
fi

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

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

echo ""
echo "Reloading Ignition resources..."
SCAN_SUCCESS=false

if [ -n "$API_KEY" ]; then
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
  echo "  Waiting 5 more seconds for scans to complete..."
  sleep 5
  if [ "${CONFIG_CODE:-200}" = "200" ] && [ "${PROJECTS_CODE:-200}" = "200" ]; then
    echo "  [OK] Scans triggered successfully"
    SCAN_SUCCESS=true
  else
    echo "  [WARN] Scan failed - trying WebDev fallback..."
  fi
fi

if [ "$SCAN_SUCCESS" = false ]; then
  if [ -n "$GATEWAY_USER" ] && [ -n "$GATEWAY_PASS" ]; then
    RELOAD_CODE=$(curl -s -o /tmp/webdev_response.txt -w "%{http_code}" \
      -u "${GATEWAY_USER}:${GATEWAY_PASS}" \
      -X GET \
      "${GATEWAY_URL}/system/webdev/${PROJECT_NAME}/api/reload")
    if [ "$RELOAD_CODE" = "200" ]; then
      echo "  [OK] WebDev reload successful"
    else
      echo "  [WARN] WebDev reload failed (HTTP $RELOAD_CODE)"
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
echo "  Files:    updated (changed resources only)"
echo "  Location: $DEPLOY_DIR"
echo "  Gateway:  ${GATEWAY_URL}/web/home"
echo "=========================================="
