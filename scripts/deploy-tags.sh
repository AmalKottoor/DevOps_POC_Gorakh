#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>

set -e

# Windows runner - add Python to PATH for Git Bash
for PY_PATH in \
  "/c/Users/$USERNAME/AppData/Local/Programs/Python/Python311" \
  "/c/Program Files/Python311" \
  "/c/Python311"; do
  if [ -f "$PY_PATH/python.exe" ] || [ -f "$PY_PATH/python3.exe" ]; then
    export PATH="$PY_PATH:$PATH"
    break
  fi
done

if command -v python3 >/dev/null 2>&1; then
  echo "  python3: $(python3 --version 2>&1)"
else
  echo "  [WARN] python3 not found - diff will use fallback"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT=$1
PROJECT_PATH=$2

if [ -z "$ENVIRONMENT" ]; then
  echo "Error: Environment not specified"
  exit 1
fi

if [ -z "$PROJECT_PATH" ]; then
  echo "Error: Project path not specified"
  exit 1
fi

if [ ! -d "$PROJECT_PATH" ]; then
  echo "Error: Project path not found: $PROJECT_PATH"
  exit 1
fi

PROJECT_NAME=$(basename "$PROJECT_PATH")

case "$ENVIRONMENT" in
  local)           ENV_VAR_PREFIX="LOCAL"   ;;
  dev|development) ENV_VAR_PREFIX="DEV"     ;;
  staging)         ENV_VAR_PREFIX="STAGING" ;;
  prod|production) ENV_VAR_PREFIX="PROD"    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT"
    exit 1
    ;;
esac

GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval      echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Config file not found: $CONFIG_FILE"
  exit 1
fi

if [ -z "$GATEWAY_URL" ]; then
  GATEWAY_URL=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
fi
if [ -z "$API_KEY" ]; then
  API_KEY=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
fi

if [ -z "$GATEWAY_URL" ]; then
  echo "Error: Gateway URL not configured"
  exit 1
fi
if [ -z "$API_KEY" ]; then
  echo "Error: API Key not configured"
  exit 1
fi

GATEWAY_URL="${GATEWAY_URL%/}"

echo "=========================================="
echo "Deploying Tags: $PROJECT_NAME"
echo "Environment:    $ENVIRONMENT"
echo "Gateway:        $GATEWAY_URL"
echo "=========================================="
echo ""

TAGS_FILE="$PROJECT_PATH/ignition/tags/tags.json"

if [ ! -f "$TAGS_FILE" ]; then
  echo "No tags.json found in $PROJECT_PATH/ignition/tags/"
  echo "Tag deployment skipped for $PROJECT_NAME"
  exit 0
fi

echo "Found tags file: $TAGS_FILE"

TAGS_PROVIDER=$(grep -o '"provider"[[:space:]]*:[[:space:]]*"[^"]*"' "$TAGS_FILE" | head -1 | cut -d'"' -f4)
if [ -z "$TAGS_PROVIDER" ]; then
  TAGS_PROVIDER="default"
fi
echo "Tags Provider:  $TAGS_PROVIDER"
echo ""

echo "Checking gateway health..."
HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" "${GATEWAY_URL}/StatusPing" 2>/dev/null || echo "000")
if [ "$HTTP_STATUS" != "200" ]; then
  echo "Gateway not responding (HTTP $HTTP_STATUS)"
  exit 1
fi
echo "Gateway is healthy"
echo ""

TEMP_DIR=$(mktemp -d)
trap "rm -rf $TEMP_DIR" EXIT
UDT_TYPES_FILE="$TEMP_DIR/udt-types.json"
NEW_TAGS_FILE="$TEMP_DIR/new-tags.json"
GATEWAY_EXPORT_FILE="$TEMP_DIR/gateway-export.json"

do_import() {
  local label="$1"
  local file="$2"
  local provider="$3"
  echo "  Endpoint : ${GATEWAY_URL}/data/api/v1/tags/import"
  echo "  Provider : $provider"
  echo "  Policy   : MergeOverwrite"
  echo "  File     : $file"
  echo ""
  RESP=$(curl -s -w "\n%{http_code}" \
    -X POST "${GATEWAY_URL}/data/api/v1/tags/import?provider=${provider}&type=json&collisionPolicy=MergeOverwrite" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary "@${file}")
  RESP_BODY=$(echo "$RESP" | head -n -1)
  RESP_CODE=$(echo "$RESP" | tail -n 1)
  echo "  HTTP Status  : $RESP_CODE"
  echo "  Response     : $RESP_BODY"
  echo ""
  if [ "$RESP_CODE" != "200" ]; then
    echo "FAIL: $label (HTTP $RESP_CODE)"
    return 1
  fi
  S_COUNT=$(echo "$RESP_BODY" | grep -o '"successCount":[0-9]*' | cut -d':' -f2)
  F_COUNT=$(echo "$RESP_BODY" | grep -o '"failureCount":[0-9]*' | cut -d':' -f2)
  FAILURES=$(echo "$RESP_BODY" | grep -o '"failures":\[[^]]*\]')
  echo "  successCount : ${S_COUNT:-unknown}"
  echo "  failureCount : ${F_COUNT:-0}"
  if [ "${F_COUNT:-0}" -gt 0 ]; then
    echo "  failures : $FAILURES"
    echo "FAIL: $label had failures"
    return 1
  fi
  echo "OK: $label complete"
  return 0
}

# STEP 1 - UDT DEFINITIONS
echo "=========================================="
echo "STEP 1 - UDT Definitions Import"
echo "=========================================="

HAS_TYPES=false

if command -v python3 >/dev/null 2>&1; then
  python3 - "$TAGS_FILE" "$UDT_TYPES_FILE" << 'PYEOF'
import json, sys
with open(sys.argv[1]) as f:
    root = json.load(f)
types_entry = next((t for t in root.get("tags", []) if t.get("name") == "_types_"), None)
if types_entry:
    with open(sys.argv[2], "w") as f:
        json.dump({"tagType": root.get("tagType", "Folder"), "tags": [types_entry]}, f, indent=2)
PYEOF
  if [ -f "$UDT_TYPES_FILE" ] && [ -s "$UDT_TYPES_FILE" ]; then
    HAS_TYPES=true
  fi
else
  if grep -q '"_types_"' "$TAGS_FILE" 2>/dev/null; then
    echo "  [WARN] python3 not found - cannot extract UDT types separately"
  fi
fi

if [ "$HAS_TYPES" = "true" ]; then
  echo "  Found _types_ - importing UDT definitions first"
  echo ""
  do_import "UDT Definitions" "$UDT_TYPES_FILE" "$TAGS_PROVIDER"
  echo "  Waiting 2s for gateway to register UDT types..."
  sleep 2
else
  echo "  No _types_ found - skipping STEP 1"
fi

# STEP 2 - SMART IMPORT USING EXPORT API
echo ""
echo "=========================================="
echo "STEP 2 - Smart Tag Import (Export diff)"
echo "=========================================="

echo "  Exporting existing tags from gateway..."
echo "  GET ${GATEWAY_URL}/data/api/v1/tags/export?provider=${TAGS_PROVIDER}&type=json&recursive=true&includeUdts=true"
echo ""

EXPORT_RESP=$(curl -s -w "\n%{http_code}" \
  -X GET "${GATEWAY_URL}/data/api/v1/tags/export?provider=${TAGS_PROVIDER}&type=json&recursive=true&includeUdts=true" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Accept: application/json")

EXPORT_BODY=$(echo "$EXPORT_RESP" | head -n -1)
EXPORT_CODE=$(echo "$EXPORT_RESP" | tail -n 1)

echo "  Export HTTP : $EXPORT_CODE"

if [ "$EXPORT_CODE" != "200" ]; then
  # Export failed - fall back to full import
  echo "  [WARN] Cannot export gateway tags (HTTP $EXPORT_CODE)"
  echo "  [WARN] Falling back to full MergeOverwrite import"
  echo ""
  do_import "Full Tag Import (fallback)" "$TAGS_FILE" "$TAGS_PROVIDER"

else
  echo "$EXPORT_BODY" > "$GATEWAY_EXPORT_FILE"
  echo "  Export successful - comparing with tags.json..."
  echo ""

  if command -v python3 >/dev/null 2>&1; then
    python3 - "$TAGS_FILE" "$GATEWAY_EXPORT_FILE" "$NEW_TAGS_FILE" << 'PYEOF'
import json, sys

def get_all_names(tags, prefix=""):
    out = set()
    for t in tags:
        name = t.get("name", "")
        full = (prefix + "/" if prefix else "") + name
        out.add(full)
        if "tags" in t:
            out.update(get_all_names(t["tags"], full))
    return out

# Load local tags.json
with open(sys.argv[1]) as f:
    local_root = json.load(f)

# Load gateway export
with open(sys.argv[2]) as f:
    gateway_root = json.load(f)

# Get all tag names from gateway
gateway_names = get_all_names(gateway_root.get("tags", []))
print(f"  Gateway has {len(gateway_names)} tags", file=sys.stderr)

# Get all tag names from local json
local_names = get_all_names(local_root.get("tags", []))
print(f"  Local json has {len(local_names)} tags", file=sys.stderr)

# Find new tags - in local but NOT on gateway
local_tags = local_root.get("tags", [])
new_top_tags = []

for tag in local_tags:
    name = tag.get("name", "")
    if name not in gateway_names:
        new_top_tags.append(tag)
        print(f"  + NEW: {name}")
    elif "tags" in tag:
        # Check children
        new_children = []
        for child in tag.get("tags", []):
            child_path = name + "/" + child.get("name", "")
            if child_path not in gateway_names:
                new_children.append(child)
                print(f"  + NEW: {child_path}")
        if new_children:
            folder_copy = {k: v for k, v in tag.items() if k != "tags"}
            folder_copy["tags"] = new_children
            new_top_tags.append(folder_copy)

if not new_top_tags:
    print("NO_NEW_TAGS")
    sys.exit(0)

print(f"NEW_TAGS:{len(new_top_tags)}")
with open(sys.argv[3], "w") as f:
    json.dump({
        "tagType": local_root.get("tagType", "Folder"),
        "tags": new_top_tags
    }, f, indent=2)
PYEOF

    if [ -f "$NEW_TAGS_FILE" ] && [ -s "$NEW_TAGS_FILE" ]; then
      echo ""
      echo "  New tags found - importing only new tags"
      echo ""
      do_import "New Tags Only" "$NEW_TAGS_FILE" "$TAGS_PROVIDER"
    else
      echo "  All tags already exist on gateway - nothing to import"
    fi

  else
    # No python3 - full import
    echo "  [WARN] python3 not found - doing full MergeOverwrite import"
    echo ""
    do_import "Full Tag Import (no python3)" "$TAGS_FILE" "$TAGS_PROVIDER"
  fi
fi

echo ""
echo "=========================================="
echo "Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
