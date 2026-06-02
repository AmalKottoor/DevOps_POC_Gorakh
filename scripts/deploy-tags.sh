#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>
# Example: ./scripts/deploy-tags.sh local projects/TestProject
#
# FLOW:
#   STEP 1 — Extract & import UDT definitions first (_types_)
#             Ensures UDT types exist before instances reference them
#   STEP 2 — Import full tags.json (MergeOverwrite)
#             Regular tags + UDT instances created/updated
#             Anything not in json left untouched on gateway
#   STEP 3 — Tag value overrides (local only)
#             Write environment-specific values to specific tags

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT=$1
PROJECT_PATH=$2

# =========================================================
# VALIDATION
# =========================================================
if [ -z "$ENVIRONMENT" ]; then
  echo "Error: Environment not specified"
  echo "Usage: ./scripts/deploy-tags.sh <environment> <project_path>"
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

# =========================================================
# ENVIRONMENT SETUP
# =========================================================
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
  echo "Error: Gateway URL not configured. Set ${ENV_VAR_PREFIX}_GATEWAY_URL"
  exit 1
fi
if [ -z "$API_KEY" ]; then
  echo "Error: API Key not configured. Set ${ENV_VAR_PREFIX}_GATEWAY_API_KEY"
  exit 1
fi

GATEWAY_URL="${GATEWAY_URL%/}"

echo "=========================================="
echo "Deploying Tags: $PROJECT_NAME"
echo "Environment:    $ENVIRONMENT"
echo "Gateway:        $GATEWAY_URL"
echo "=========================================="
echo ""

# =========================================================
# LOCATE TAGS FILE
# =========================================================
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

# =========================================================
# GATEWAY HEALTH CHECK
# =========================================================
echo "Checking gateway health..."
HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
  "${GATEWAY_URL}/StatusPing" 2>/dev/null || echo "000")

if [ "$HTTP_STATUS" != "200" ]; then
  echo "Gateway not responding (HTTP $HTTP_STATUS)"
  exit 1
fi
echo "Gateway is healthy"
echo ""

# =========================================================
# TEMP DIR
# =========================================================
TEMP_DIR=$(mktemp -d)
trap "rm -rf $TEMP_DIR" EXIT
UDT_TYPES_FILE="$TEMP_DIR/udt-types.json"

# =========================================================
# HELPER: import and check result
# =========================================================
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
    echo "  failures     : $FAILURES"
    echo "FAIL: $label had failures"
    return 1
  fi

  echo "OK: $label complete"
  return 0
}

# =========================================================
# STEP 1 — UDT DEFINITIONS FIRST
# =========================================================
echo "=========================================="
echo "STEP 1 — UDT Definitions Import"
echo "=========================================="

HAS_TYPES=false

if command -v python3 &>/dev/null; then
  python3 - "$TAGS_FILE" "$UDT_TYPES_FILE" << 'PYEOF'
import json, sys

tags_file    = sys.argv[1]
udt_out_file = sys.argv[2]

with open(tags_file) as f:
    root = json.load(f)

tags_list = root.get("tags", [])
types_entry = None

for tag in tags_list:
    name = tag.get("name", "")
    if name == "_types_":
        types_entry = tag
        break

if types_entry is None:
    print("NO_TYPES")
    sys.exit(0)

udt_wrapper = {
    "tagType": root.get("tagType", "Folder"),
    "tags":    [types_entry]
}

with open(udt_out_file, "w") as f:
    json.dump(udt_wrapper, f, indent=2)

print("HAS_TYPES")
PYEOF

  if [ -f "$UDT_TYPES_FILE" ] && [ -s "$UDT_TYPES_FILE" ]; then
    HAS_TYPES=true
  fi
else
  if grep -q '"_types_"' "$TAGS_FILE" 2>/dev/null; then
    echo "  [WARN] python3 not found — cannot extract UDT types separately"
    echo "  [WARN] Proceeding with full import only"
  fi
fi

if [ "$HAS_TYPES" = "true" ]; then
  echo "  Found UDT definitions (_types_) — importing types first"
  echo ""
  do_import "UDT Definitions" "$UDT_TYPES_FILE" "$TAGS_PROVIDER"
  echo ""
  echo "  Waiting 2s for gateway to register UDT types..."
  sleep 2
else
  echo "  No UDT definitions (_types_) found — skipping STEP 1"
fi

# =========================================================
# STEP 2 — FULL IMPORT
# =========================================================
echo ""
echo "=========================================="
echo "STEP 2 — Full Tag Import (MergeOverwrite)"
echo "=========================================="
echo "  New regular tags      : CREATED"
echo "  Existing regular tags : UPDATED"
echo "  New UDT instances     : CREATED"
echo "  Existing UDT instances: UPDATED"
echo "  Tags not in json      : UNTOUCHED"
echo ""

do_import "Full Tag Import" "$TAGS_FILE" "$TAGS_PROVIDER"

# =========================================================
# STEP 3 — TAG VALUE OVERRIDES (local only)
# =========================================================
echo ""
echo "=========================================="
echo "STEP 3 — Tag Value Overrides (local only)"
echo "=========================================="

if [ "$ENVIRONMENT" != "local" ]; then
  echo "  Skipping — overrides only run for local environment"
else
  HAS_OVERRIDES=$(grep -c "^tag_overrides:" "$CONFIG_FILE" 2>/dev/null || echo "0")

  if [ "$HAS_OVERRIDES" = "0" ]; then
    echo "  No tag_overrides section in $CONFIG_FILE — skipping"
    echo "  Add tag_overrides: block to local.yaml to enable"
  else
    echo "  Reading from : $CONFIG_FILE"
    echo ""

    if ! command -v python3 &>/dev/null; then
      echo "  [WARN] python3 not found — cannot parse YAML overrides"
    else
      PAIRS=$(python3 - "$CONFIG_FILE" << 'PYEOF'
import sys

config_file = sys.argv[1]
overrides = []
in_overrides = False
current = {}

with open(config_file) as f:
    for line in f:
        stripped = line.rstrip()
        if stripped.startswith('tag_overrides:'):
            in_overrides = True
            continue
        if in_overrides:
            if stripped and not stripped.startswith(' ') and not stripped.startswith('-'):
                break
            s = stripped.strip()
            if s.startswith('- tag:'):
                if current:
                    overrides.append(current)
                current = {
                    'tag':   s.split('tag:')[1].strip().strip('"').strip("'"),
                    'value': '',
                    'note':  ''
                }
            elif s.startswith('value:') and current:
                current['value'] = s.split('value:')[1].strip().strip('"').strip("'")
            elif s.startswith('note:') and current:
                current['note'] = s.split('note:')[1].strip().strip('"').strip("'")

if current:
    overrides.append(current)

for o in overrides:
    if o['tag']:
        print(f"{o['tag']}|||{o['value']}|||{o['note']}")
PYEOF
)

      TOTAL=$(echo "$PAIRS" | grep -c '|||' 2>/dev/null || echo "0")
      echo "  Overrides to apply: $TOTAL"
      echo ""

      OVERRIDE_SUCCESS=0
      OVERRIDE_FAILED=0
      OVERRIDE_FAILED_LIST=()

      while IFS= read -r line; do
        [ -z "$line" ] && continue

        TAG_PATH=$(echo "$line"  | awk -F'[|][|][|]' '{print $1}')
        TAG_VALUE=$(echo "$line" | awk -F'[|][|][|]' '{print $2}')
        TAG_NOTE=$(echo "$line"  | awk -F'[|][|][|]' '{print $3}')

        [ -z "$TAG_PATH" ] && continue

        echo "  ------------------------------------------"
        echo "  Tag   : $TAG_PATH"
        echo "  Value : $TAG_VALUE"
        [ -n "$TAG_NOTE" ] && echo "  Note  : $TAG_NOTE"

        if echo "$TAG_VALUE" | grep -qE '^[0-9]+(\.[0-9]+)?$|^true$|^false$'; then
          WRITE_BODY="{\"tags\":[\"${TAG_PATH}\"],\"values\":[${TAG_VALUE}]}"
        else
          WRITE_BODY="{\"tags\":[\"${TAG_PATH}\"],\"values\":[\"${TAG_VALUE}\"]}"
        fi

        WRITE_RESPONSE=$(curl -s -w "\n%{http_code}" \
          -X POST "${GATEWAY_URL}/data/api/v1/tags/write" \
          -H "X-Ignition-API-Token: $API_KEY" \
          -H "Content-Type: application/json" \
          -d "$WRITE_BODY")

        WRITE_RESP_BODY=$(echo "$WRITE_RESPONSE" | head -n -1)
        WRITE_CODE=$(echo      "$WRITE_RESPONSE" | tail -n 1)

        echo "  HTTP  : $WRITE_CODE"
        echo "  Resp  : $WRITE_RESP_BODY"

        if [ "$WRITE_CODE" = "200" ]; then
          echo "  OK: Value updated"
          OVERRIDE_SUCCESS=$((OVERRIDE_SUCCESS + 1))
        else
          echo "  FAIL (HTTP $WRITE_CODE)"
          OVERRIDE_FAILED=$((OVERRIDE_FAILED + 1))
          OVERRIDE_FAILED_LIST+=("$TAG_PATH")
        fi

      done <<< "$PAIRS"

      echo ""
      echo "  Override Summary:"
      echo "    Applied : $OVERRIDE_SUCCESS / $TOTAL"
      echo "    Failed  : $OVERRIDE_FAILED"

      if [ ${#OVERRIDE_FAILED_LIST[@]} -gt 0 ]; then
        echo "  Failed tags:"
        for t in "${OVERRIDE_FAILED_LIST[@]}"; do
          echo "    - $t"
        done
      fi
    fi
  fi
fi

echo ""
echo "=========================================="
echo "Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
