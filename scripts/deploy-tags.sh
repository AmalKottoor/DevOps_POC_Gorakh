#!/bin/bash
set -e

# =============================================================================
# deploy-tags.sh
# Deploys Ignition tags for all auto-detected providers.
#
# Usage:
#   ./scripts/deploy-tags.sh <environment> <project_zip_file|project_directory>
#
# Can be called independently from CI/CD or alongside deploy-project.sh.
# Enable/disable in pipeline without touching deploy-project.sh.
#
# Behaviour per provider:
#   First deploy  → Full import (Overwrite)       — clean slate
#   After that    → Per-tag diff (MergeOverwrite) — only changed/new tags
#   Unchanged     → Skipped entirely              — gateway untouched
#   Rename/Delete → Not handled automatically;
#                   manual cleanup on gateway if needed
#
# Provider auto-detection (standard Ignition layout):
#   ignition/tags/tags.json              → provider "default"  (legacy flat)
#   ignition/tags/default/tags.json      → provider "default"
#   ignition/tags/PlantFloor/tags.json   → provider "PlantFloor"
#   ignition/tags/SCADA/tags.json        → provider "SCADA"
#   (any subfolder name = provider name)
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1
PROJECT_SOURCE=$2

if [ -z "$ENVIRONMENT_INPUT" ] || [ -z "$PROJECT_SOURCE" ]; then
  echo "Error: Missing required arguments"
  echo "Usage: ./scripts/deploy-tags.sh <environment> <project_zip_file|project_directory>"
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

if [ -z "$GATEWAY_URL" ]; then GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"; fi
if [ -z "$API_KEY" ];     then API_KEY="$API_KEY_FROM_CONFIG";         fi
if [ -z "$API_KEY" ] && [ -f "$PROJECT_ROOT/secrets/gateway_api_key" ]; then
  API_KEY=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/gateway_api_key")
fi

if [ -z "$API_KEY" ]; then
  echo "✗ Error: No API key found. Set ${ENV_VAR_PREFIX}_GATEWAY_API_KEY or provide in config."
  exit 1
fi

DEPLOY_TARGET="${DEPLOY_ROOT:-$PROJECT_ROOT}"

# ─── Extract source ───────────────────────────────────────────────────────────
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

DEPLOY_DIR="$DEPLOY_TARGET/$PROJECT_NAME"
SOURCE_TAGS_BASE="$SOURCE_DIR/ignition/tags"
TAG_HASHES_BASE="$DEPLOY_DIR/.tag-hashes"

echo "=========================================="
echo "Deploying Tags: $PROJECT_NAME"
echo "Environment:    $ENVIRONMENT"
echo "Tags source:    $SOURCE_TAGS_BASE"
echo "=========================================="

# ─── Gateway health check ─────────────────────────────────────────────────────
echo ""
echo "Verifying gateway health..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "✗ Gateway not responding at ${GATEWAY_URL}"
  if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi
  exit 1
fi
echo "✓ Gateway is healthy"

# ═════════════════════════════════════════════════════════════════════════════
# AUTO-DETECT PROVIDERS
# Scans ignition/tags/ and emits: "provider_name|/path/to/tags.json"
# ═════════════════════════════════════════════════════════════════════════════
discover_tag_providers() {
  local tags_base="$1"
  [ -d "$tags_base" ] || return

  # Each subfolder = one provider
  while IFS= read -r -d '' provider_dir; do
    local pname
    pname=$(basename "$provider_dir")
    [ -f "$provider_dir/tags.json" ] && echo "${pname}|${provider_dir}/tags.json"
  done < <(find "$tags_base" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)

  # Legacy flat root tags.json → "default" (only if no default/ subfolder)
  if [ -f "$tags_base/tags.json" ] && [ ! -d "$tags_base/default" ]; then
    echo "default|${tags_base}/tags.json"
  fi
}

# ═════════════════════════════════════════════════════════════════════════════
# FULL PROVIDER IMPORT — policy: Overwrite
# Used for first-time deploy only. Imports ALL tags cleanly.
# ═════════════════════════════════════════════════════════════════════════════
import_full_provider() {
  local provider="$1"
  local tags_file="$2"

  echo "    → First-time full import — policy: Overwrite"
  local http_code
  http_code=$(curl -s -o /tmp/_tag_resp.json -w "%{http_code}" \
    -X POST \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/octet-stream" \
    --data-binary "@${tags_file}" \
    "${GATEWAY_URL}/data/api/v1/tags/import?provider=${provider}&path=&type=json&collisionPolicy=Overwrite")

  if [ "$http_code" = "200" ]; then
    local bad
    bad=$(python3 -c "
import json,sys
try:
  d=json.load(open('/tmp/_tag_resp.json'))
  print(len([x for x in (d if isinstance(d,list) else []) if x.get('userCode',0)!=0]))
except: print(0)
" 2>/dev/null || echo "0")
    [ "$bad" = "0" ] \
      && echo "    ✓ Full import OK (HTTP 200)" \
      || { echo "    ⚠ Imported with $bad quality warning(s)"; cat /tmp/_tag_resp.json 2>/dev/null || true; }
  else
    echo "    ✗ Full import failed: HTTP $http_code"
    cat /tmp/_tag_resp.json 2>/dev/null || true
    return 1
  fi
}

# ═════════════════════════════════════════════════════════════════════════════
# SINGLE TAG IMPORT — policy: MergeOverwrite
# Used for changed/new tags only. Other gateway tags are untouched.
# ═════════════════════════════════════════════════════════════════════════════
import_single_tag() {
  local provider="$1"
  local tag_path="$2"
  local tag_json="$3"

  local parent_path
  parent_path=$(dirname "$tag_path")
  [ "$parent_path" = "." ] && parent_path=""

  local encoded_path
  encoded_path=$(python3 -c \
    "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe='/'))" \
    "$parent_path" 2>/dev/null || echo "$parent_path")

  local payload
  payload=$(python3 -c \
    "import json,sys; print(json.dumps(json.loads(sys.argv[1])))" \
    "$tag_json" 2>/dev/null)

  [ -z "$payload" ] && { echo "      ✗ Failed to build payload for: $tag_path"; return 1; }

  local http_code
  http_code=$(echo -n "$payload" | curl -s -o /tmp/_tag_resp.json -w "%{http_code}" \
    -X POST \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/octet-stream" \
    --data-binary @- \
    "${GATEWAY_URL}/data/api/v1/tags/import?provider=${provider}&path=${encoded_path}&type=json&collisionPolicy=MergeOverwrite")

  if [ "$http_code" = "200" ]; then
    local bad
    bad=$(python3 -c "
import json,sys
try:
  d=json.load(open('/tmp/_tag_resp.json'))
  print(len([x for x in (d if isinstance(d,list) else []) if x.get('userCode',0)!=0]))
except: print(0)
" 2>/dev/null || echo "0")
    [ "$bad" = "0" ] \
      && echo "      ✓ OK" \
      || { echo "      ⚠ $bad quality warning(s)"; cat /tmp/_tag_resp.json 2>/dev/null || true; }
  else
    echo "      ✗ Failed: HTTP $http_code"
    cat /tmp/_tag_resp.json 2>/dev/null || true
    return 1
  fi
}

# ═════════════════════════════════════════════════════════════════════════════
# WALK tags.json — emits "path|json" per tag/group (recursive)
# ═════════════════════════════════════════════════════════════════════════════
walk_tags() {
  local tags_file="$1"
  python3 - "$tags_file" <<'PYEOF'
import json, sys

def walk(node, prefix=""):
    name = node.get("name", "")
    path = (prefix + "/" + name).lstrip("/") if name else prefix
    print(path + "|" + json.dumps(node, sort_keys=True, separators=(",", ":")))
    for child in node.get("tags", []):
        walk(child, path)

with open(sys.argv[1]) as f:
    data = json.load(f)

root = data if isinstance(data, list) \
  else data.get("tags", [data]) if isinstance(data, dict) \
  else []
for t in root:
    walk(t)
PYEOF
}

# ═════════════════════════════════════════════════════════════════════════════
# DEPLOY TAGS FOR ONE PROVIDER
#
#   First deploy  → Full import (Overwrite)        — saves .first-deploy-done
#   After that    → Per-tag diff (MergeOverwrite)  — only + new / ~ changed
#   Unchanged     → Skipped
# ═════════════════════════════════════════════════════════════════════════════
deploy_provider_tags() {
  local provider="$1"
  local tags_file="$2"
  local hashes_dir="$3"

  echo ""
  echo "  ── Provider: '$provider' ──────────────────────────────"

  if ! command -v python3 &>/dev/null; then
    echo "    ✗ python3 not found — full import fallback"
    import_full_provider "$provider" "$tags_file"
    return
  fi

  mkdir -p "$hashes_dir"
  local first_deploy_flag="$hashes_dir/.first-deploy-done"

  # ── FIRST DEPLOY: full Overwrite ──────────────────────────────────────────
  if [ ! -f "$first_deploy_flag" ]; then
    import_full_provider "$provider" "$tags_file"
    local rc=$?
    if [ $rc -eq 0 ]; then
      # Save per-tag hashes for future diffs
      while IFS="|" read -r tag_path tag_json; do
        [ -z "$tag_path" ] && continue
        local safe_key
        safe_key=$(echo "$tag_path" | sed 's|[/ ]|_|g')
        echo -n "$tag_json" | sha256sum | awk '{print $1}' > "$hashes_dir/${safe_key}.hash"
      done < <(walk_tags "$tags_file")
      touch "$first_deploy_flag"
      echo "    ✓ State saved — future deploys will use per-tag diff"
    fi
    return $rc
  fi

  # ── SUBSEQUENT DEPLOYS: per-tag diff (MergeOverwrite) ────────────────────
  echo "    Running per-tag diff..."

  local tag_entries
  tag_entries=$(walk_tags "$tags_file")

  if [ -z "$tag_entries" ]; then
    echo "    ℹ No tags found in $tags_file — skipping"
    return
  fi

  local imported=0 skipped=0 failed=0

  while IFS="|" read -r tag_path tag_json; do
    [ -z "$tag_path" ] && continue

    local new_hash
    new_hash=$(echo -n "$tag_json" | sha256sum | awk '{print $1}')
    local safe_key
    safe_key=$(echo "$tag_path" | sed 's|[/ ]|_|g')
    local hash_file="$hashes_dir/${safe_key}.hash"

    local old_hash=""
    [ -f "$hash_file" ] && old_hash=$(tr -d '\r\n[:space:]' < "$hash_file")

    if [ "$new_hash" = "$old_hash" ]; then
      echo "    ⊘ Unchanged: $tag_path"
      skipped=$((skipped + 1))
      continue
    fi

    [ -z "$old_hash" ] \
      && echo "    + New tag:     $tag_path" \
      || echo "    ~ Changed tag: $tag_path"

    if import_single_tag "$provider" "$tag_path" "$tag_json"; then
      echo "$new_hash" > "$hash_file"
      imported=$((imported + 1))
    else
      failed=$((failed + 1))
    fi

  done <<< "$tag_entries"

  echo ""
  echo "    Summary [$provider]: ${imported} imported, ${skipped} unchanged, ${failed} failed"
  [ "$failed" -gt 0 ] && echo "    ⚠ Some tags failed — review errors above"
}

# ─── Main ─────────────────────────────────────────────────────────────────────
echo ""
echo "Discovering tag providers..."

provider_list=$(discover_tag_providers "$SOURCE_TAGS_BASE")

if [ -z "$provider_list" ]; then
  echo "  ℹ No tags.json found under $SOURCE_TAGS_BASE — nothing to deploy"
  if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi
  exit 0
fi

echo ""
echo "Auto-detected providers:"
while IFS="|" read -r provider tags_file; do
  echo "  • $provider  →  $tags_file"
done <<< "$provider_list"

OVERALL_TAGS_CHANGED=false

while IFS="|" read -r provider tags_file; do
  [ -z "$provider" ] && continue

  # Provider-level hash — skip entirely if tags.json unchanged
  new_provider_hash=$(sha256sum "$tags_file" | awk '{print $1}')
  provider_hash_file="$TAG_HASHES_BASE/${provider}/.provider-hash"
  old_provider_hash=""
  [ -f "$provider_hash_file" ] && old_provider_hash=$(tr -d '\r\n[:space:]' < "$provider_hash_file")

  if [ "$new_provider_hash" = "$old_provider_hash" ]; then
    echo ""
    echo "  ✓ Provider '$provider': no changes — skipping"
    continue
  fi

  OVERALL_TAGS_CHANGED=true
  provider_hashes_dir="$TAG_HASHES_BASE/${provider}"
  mkdir -p "$provider_hashes_dir"

  deploy_provider_tags "$provider" "$tags_file" "$provider_hashes_dir"

  # Record new provider-level hash
  echo "$new_provider_hash" > "$provider_hash_file"

done <<< "$provider_list"

if [ "$IS_ZIP" = true ]; then rm -rf "$TEMP_DIR"; fi

if [ "$OVERALL_TAGS_CHANGED" = false ]; then
  echo ""
  echo "  ✓ All providers unchanged — nothing imported"
fi

echo ""
echo "=========================================="
echo "✓ Tag deploy complete!"
echo "  Project:   $PROJECT_NAME"
echo "  Tags:      $([ "$OVERALL_TAGS_CHANGED" = true ] && echo "imported (smart diff per provider)" || echo "all unchanged (skipped)")"
echo "  Gateway:   ${GATEWAY_URL}/web/home"
echo "=========================================="
