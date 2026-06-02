#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>

set -e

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
GATEWAY_TAGS_FILE="$TEMP_DIR/gateway-tags.json"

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

# STEP 2 - SMART IMPORT USING GATEWAY AS SOURCE OF TRUTH
echo ""
echo "=========================================="
echo "STEP 2 - Smart Tag Import (Gateway diff)"
echo "=========================================="

echo "  Browsing existing tags on gateway..."

BROWSE_RESP=$(curl -s -w "\n%{http_code}" \
  -X GET "${GATEWAY_URL}/data/api/v1/tags/browse?provider=${TAGS_PROVIDER}&tagPath=" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Accept: application/json")

BROWSE_BODY=$(echo "$BROWSE_RESP" | head -n -1)
BROWSE_CODE=$(echo "$BROWSE_RESP" | tail -n 1)

echo "  Browse HTTP : $BROWSE_CODE"

if [ "$BROWSE_CODE" != "200" ]; then
  echo "  [WARN] Cannot browse gateway tags (HTTP $BROWSE_CODE)"
  echo "  [WARN] Falling back to full MergeOverwrite import"
  echo ""
  do_import "Full Tag Import (fallback)" "$TAGS_FILE" "$TAGS_PROVIDER"
else
  echo "$BROWSE_BODY" > "$GATEWAY_TAGS_FILE"

  if command -v python3 >/dev/null 2>&1; then
    python3 - "$TAGS_FILE" "$GATEWAY_TAGS_FILE" "$NEW_TAGS_FILE" << 'PYEOF'
import json, sys

with open(sys.argv[1]) as f:
    root = json.load(f)

with open(sys.argv[2]) as f:
    browse = json.load(f)

# Extract tag names from gateway browse response
gateway_tags = set()
results = browse.get("results", browse.get("tags", browse.get("data", [])))
for r in results:
    name = r.get("name", r.get("tagName", r.get("fullPath", "")))
    if name:
        gateway_tags.add(name.split("/")[-1])

print(f"  Gateway tags ({len(gateway_tags)}): {sorted(gateway_tags)}", file=sys.stderr)

json_tags = root.get("tags", [])
print(f"  JSON tags ({len(json_tags)}): {[t.get('name','') for t in json_tags]}", file=sys.stderr)

new_tags = [t for t in json_tags if t.get("name", "") not in gateway_tags]

if not new_tags:
    print("NO_NEW_TAGS")
    sys.exit(0)

print(f"NEW_TAGS:{len(new_tags)}")
for t in new_tags:
    print(f"  + {t.get('name', '')}")

with open(sys.argv[3], "w") as f:
    json.dump({"tagType": root.get("tagType", "Folder"), "tags": new_tags}, f, indent=2)
PYEOF

    DIFF_EXIT=$?

    if grep -q "NO_NEW_TAGS" "$TEMP_DIR/diff_out" 2>/dev/null || [ $DIFF_EXIT -eq 0 ] && [ ! -s "$NEW_TAGS_FILE" ]; then
      echo ""
      echo "  All tags already exist on gateway - nothing to import"

    elif [ -f "$NEW_TAGS_FILE" ] && [ -s "$NEW_TAGS_FILE" ]; then
      echo ""
      do_import "New Tags Only" "$NEW_TAGS_FILE" "$TAGS_PROVIDER"

    else
      echo "  All tags already on gateway - skipping import"
    fi

  else
    echo "  [WARN] python3 not found - doing full import"
    echo ""
    do_import "Full Tag Import (no python3)" "$TAGS_FILE" "$TAGS_PROVIDER"
  fi
fi

echo ""
echo "=========================================="
echo "Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
