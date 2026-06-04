#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>
#
# FLOW:
#   STEP 1 — UDT definitions import first (_types_)
#   STEP 2 — Export tags from gateway
#             Gateway empty  → import ALL (first deployment)
#             Gateway has tags → import only NEW tags not on gateway

set -e

# Direct path to python3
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
# STEP 2 - EXPORT + DIFF + SMART IMPORT
#
# Export current tags from gateway
# If gateway empty  → import ALL (first deployment)
# If gateway has tags → import ONLY new tags not on gateway
# =========================================================
echo ""
echo "=========================================="
echo "STEP 2 - Smart Tag Import (Export + Diff)"
echo "=========================================="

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
  echo "  [WARN] Export failed - falling back to full MergeOverwrite import"
  echo ""
  do_import "Full Tag Import (fallback)" "$TAGS_FILE" "$TAGS_PROVIDER"
  echo ""
  echo "=========================================="
  echo "Tag deployment completed for $PROJECT_NAME"
  echo "=========================================="
  exit 0
fi

echo "$EXPORT_BODY" > "$GATEWAY_EXPORT_FILE"

if [ -z "$PYTHON3" ]; then
  echo "  [WARN] python3 not found - doing full MergeOverwrite import"
  echo ""
  do_import "Full Tag Import (no python3)" "$TAGS_FILE" "$TAGS_PROVIDER"
  echo ""
  echo "=========================================="
  echo "Tag deployment completed for $PROJECT_NAME"
  echo "=========================================="
  exit 0
fi

# Diff using python3
DIFF_OUT=$("$PYTHON3" - "$TAGS_FILE" "$GATEWAY_EXPORT_FILE" "$NEW_TAGS_FILE" 2>&1 << 'PYEOF'
import json, sys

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

gateway_tags = gateway_root.get("tags", [])
gateway_names = get_all_names(gateway_tags)
repo_tags = repo_root.get("tags", [])

# Check if gateway is empty (exclude _types_)
non_type_gateway = [t for t in gateway_tags if t.get("name") != "_types_"]

if len(non_type_gateway) == 0:
    print("FIRST_DEPLOYMENT")
    sys.exit(0)

# Find new tags in repo not on gateway
new_tags = []
for tag in repo_tags:
    name = tag.get("name", "")
    if name == "_types_":
        continue
    if name not in gateway_names:
        new_tags.append(tag)
        print(f"  + NEW: {name}")

if not new_tags:
    print("NO_NEW_TAGS")
    sys.exit(0)

print(f"NEW_TAGS_COUNT:{len(new_tags)}")
with open(sys.argv[3], "w") as f:
    json.dump({
        "tagType": repo_root.get("tagType", "Folder"),
        "tags": new_tags
    }, f, indent=2)
PYEOF
)

echo "$DIFF_OUT"

if echo "$DIFF_OUT" | grep -q "FIRST_DEPLOYMENT"; then
  echo "  Mode: FIRST DEPLOYMENT - gateway has no tags"
  echo "  Importing ALL tags from repo..."
  echo ""
  do_import "Full Tag Import (first deployment)" "$TAGS_FILE" "$TAGS_PROVIDER"

elif echo "$DIFF_OUT" | grep -q "NO_NEW_TAGS"; then
  echo "  Mode: NO NEW TAGS - all repo tags already on gateway"
  echo "  Nothing to import"

elif [ -f "$NEW_TAGS_FILE" ] && [ -s "$NEW_TAGS_FILE" ]; then
  echo "  Mode: NEW TAGS FOUND - importing only new tags"
  echo ""
  do_import "New Tags Only" "$NEW_TAGS_FILE" "$TAGS_PROVIDER"

else
  echo "  [WARN] Unexpected result - falling back to full import"
  do_import "Full Tag Import (fallback)" "$TAGS_FILE" "$TAGS_PROVIDER"
fi

echo ""
echo "=========================================="
echo "Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
