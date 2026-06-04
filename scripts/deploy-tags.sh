#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>
#
# FLOW:
#   STEP 1 — UDT definitions import first (_types_)
#   STEP 2 — Export tags from gateway
#             For each tag in tags.json:
#               Tag exists on gateway → SKIP
#               Tag not on gateway   → import only that tag

set -e

PYTHON3="/c/tools/python/python.exe"
if [ ! -f "$PYTHON3" ]; then
  PYTHON3=""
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
SINGLE_TAG_FILE="$TEMP_DIR/single-tag.json"
GATEWAY_EXPORT_FILE="$TEMP_DIR/gateway-export.json"

do_import() {
  local label="$1"
  local file="$2"
  local provider="$3"
  RESP=$(curl -s -w "\n%{http_code}" \
    -X POST "${GATEWAY_URL}/data/api/v1/tags/import?provider=${provider}&type=json&collisionPolicy=MergeOverwrite" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary "@${file}")
  RESP_BODY=$(echo "$RESP" | head -n -1)
  RESP_CODE=$(echo "$RESP" | tail -n 1)
  if [ "$RESP_CODE" != "200" ]; then
    echo "    FAIL: $label (HTTP $RESP_CODE)"
    return 1
  fi
  S_COUNT=$(echo "$RESP_BODY" | grep -o '"successCount":[0-9]*' | cut -d':' -f2)
  F_COUNT=$(echo "$RESP_BODY" | grep -o '"failureCount":[0-9]*' | cut -d':' -f2)
  if [ "${F_COUNT:-0}" -gt 0 ]; then
    echo "    FAIL: $label had failures"
    return 1
  fi
  echo "    OK: imported (successCount: ${S_COUNT:-0})"
  return 0
}

# =========================================================
# STEP 1 - UDT DEFINITIONS FIRST
# =========================================================
echo "=========================================="
echo "STEP 1 - UDT Definitions Import"
echo "=========================================="

HAS_TYPES=false

if [ -n "$PYTHON3" ]; then
  "$PYTHON3" - "$TAGS_FILE" "$UDT_TYPES_FILE" << 'PYEOF'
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
    echo "  [WARN] python3 not found - _types_ detected but cannot extract separately"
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

# =========================================================
# STEP 2 - TAG BY TAG IMPORT
#
# Export all tags from gateway
# For each tag in tags.json:
#   Tag name exists on gateway → SKIP
#   Tag name not on gateway   → import only that tag
# =========================================================
echo ""
echo "=========================================="
echo "STEP 2 - Tag by Tag Import"
echo "=========================================="

if [ -z "$PYTHON3" ]; then
  echo "  [WARN] python3 not found - doing full MergeOverwrite import"
  RESP=$(curl -s -w "\n%{http_code}" \
    -X POST "${GATEWAY_URL}/data/api/v1/tags/import?provider=${TAGS_PROVIDER}&type=json&collisionPolicy=MergeOverwrite" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary "@${TAGS_FILE}")
  RESP_BODY=$(echo "$RESP" | head -n -1)
  RESP_CODE=$(echo "$RESP" | tail -n 1)
  echo "  HTTP Status : $RESP_CODE"
  echo "  Response    : $RESP_BODY"
  echo ""
  echo "=========================================="
  echo "Tag deployment completed for $PROJECT_NAME"
  echo "=========================================="
  exit 0
fi

echo "  Exporting existing tags from gateway..."
EXPORT_RESP=$(curl -s -w "\n%{http_code}" \
  -X GET "${GATEWAY_URL}/data/api/v1/tags/export?provider=${TAGS_PROVIDER}&type=json&recursive=true&includeUdts=true" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Accept: application/json")

EXPORT_BODY=$(echo "$EXPORT_RESP" | head -n -1)
EXPORT_CODE=$(echo "$EXPORT_RESP" | tail -n 1)
echo "  Export HTTP : $EXPORT_CODE"
echo ""

if [ "$EXPORT_CODE" != "200" ]; then
  echo "  [WARN] Export failed - doing full MergeOverwrite import"
  RESP=$(curl -s -w "\n%{http_code}" \
    -X POST "${GATEWAY_URL}/data/api/v1/tags/import?provider=${TAGS_PROVIDER}&type=json&collisionPolicy=MergeOverwrite" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary "@${TAGS_FILE}")
  RESP_BODY=$(echo "$RESP" | head -n -1)
  RESP_CODE=$(echo "$RESP" | tail -n 1)
  echo "  HTTP Status : $RESP_CODE"
  echo "  Response    : $RESP_BODY"
  echo ""
  echo "=========================================="
  echo "Tag deployment completed for $PROJECT_NAME"
  echo "=========================================="
  exit 0
fi

echo "$EXPORT_BODY" > "$GATEWAY_EXPORT_FILE"

# Process tag by tag
"$PYTHON3" - "$TAGS_FILE" "$GATEWAY_EXPORT_FILE" "$TEMP_DIR" << 'PYEOF'
import json, sys, os

def get_all_names(tags, prefix=""):
    out = set()
    for t in tags:
        name = t.get("name", "")
        full = (prefix + "/" if prefix else "") + name
        out.add(full)
        out.add(name)
        if "tags" in t:
            out.update(get_all_names(t["tags"], full))
    return out

with open(sys.argv[1]) as f:
    repo_root = json.load(f)

with open(sys.argv[2]) as f:
    gateway_root = json.load(f)

gateway_tags  = gateway_root.get("tags", [])
gateway_names = get_all_names(gateway_tags)
repo_tags     = repo_root.get("tags", [])
tag_type      = repo_root.get("tagType", "Folder")

temp_dir = sys.argv[3]

for tag in repo_tags:
    name = tag.get("name", "")
    if not name or name == "_types_":
        continue

    if name in gateway_names:
        print(f"  [SKIP]   {name}")
    else:
        print(f"  [IMPORT] {name}")
        # Write single tag to file
        single = {"tagType": tag_type, "tags": [tag]}
        out_file = os.path.join(temp_dir, f"tag_{name.replace(' ', '_')}.json")
        with open(out_file, "w") as f:
            json.dump(single, f, indent=2)
        print(f"  FILE:{out_file}")
PYEOF

# Now import each tag that was marked for import
IMPORTED=0
SKIPPED=0
FAILED=0

while IFS= read -r line; do
  if echo "$line" | grep -q "^\[SKIP\]\|^\[IMPORT\]"; then
    echo "$line"
  fi
  if echo "$line" | grep -q "^  FILE:"; then
    TAG_FILE="${line#*FILE:}"
    TAG_FILE=$(echo "$TAG_FILE" | tr -d '[:space:]')
    if [ -f "$TAG_FILE" ]; then
      do_import "tag" "$TAG_FILE" "$TAGS_PROVIDER"
      if [ $? -eq 0 ]; then
        IMPORTED=$((IMPORTED + 1))
      else
        FAILED=$((FAILED + 1))
      fi
    fi
  fi
  if echo "$line" | grep -q "^\[SKIP\]"; then
    SKIPPED=$((SKIPPED + 1))
  fi
done < <("$PYTHON3" - "$TAGS_FILE" "$GATEWAY_EXPORT_FILE" "$TEMP_DIR" << 'PYEOF'
import json, sys, os

def get_all_names(tags, prefix=""):
    out = set()
    for t in tags:
        name = t.get("name", "")
        full = (prefix + "/" if prefix else "") + name
        out.add(full)
        out.add(name)
        if "tags" in t:
            out.update(get_all_names(t["tags"], full))
    return out

with open(sys.argv[1]) as f:
    repo_root = json.load(f)

with open(sys.argv[2]) as f:
    gateway_root = json.load(f)

gateway_tags  = gateway_root.get("tags", [])
gateway_names = get_all_names(gateway_tags)
repo_tags     = repo_root.get("tags", [])
tag_type      = repo_root.get("tagType", "Folder")
temp_dir      = sys.argv[3]

for tag in repo_tags:
    name = tag.get("name", "")
    if not name or name == "_types_":
        continue
    if name in gateway_names:
        print(f"  [SKIP]   {name}")
    else:
        print(f"  [IMPORT] {name}")
        single   = {"tagType": tag_type, "tags": [tag]}
        out_file = os.path.join(temp_dir, f"tag_{name.replace(' ', '_')}.json")
        with open(out_file, "w") as f:
            json.dump(single, f, indent=2)
        print(f"FILE:{out_file}")
PYEOF
)

echo ""
echo "  Summary:"
echo "    Skipped  : $SKIPPED  (already on gateway)"
echo "    Imported : $IMPORTED (new tags)"
echo "    Failed   : $FAILED"

echo ""
echo "=========================================="
echo "Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
