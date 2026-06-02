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

TAG_STATE_DIR="/c/actions-runner/tag-state/${ENVIRONMENT}"
HASH_FILE="${TAG_STATE_DIR}/${PROJECT_NAME}.hash"
TAGS_LIST_FILE="${TAG_STATE_DIR}/${PROJECT_NAME}.tags"
mkdir -p "$TAG_STATE_DIR" 2>/dev/null || true

echo "=========================================="
echo "Deploying Tags: $PROJECT_NAME"
echo "Environment:    $ENVIRONMENT"
echo "Gateway:        $GATEWAY_URL"
echo "State dir:      $TAG_STATE_DIR"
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

save_tag_list() {
  local tags_file="$1"
  local list_file="$2"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$tags_file" "$list_file" << 'PYEOF'
import json, sys
def get_names(tags, prefix=""):
    out = []
    for t in tags:
        n = (prefix + "/" if prefix else "") + t.get("name", "")
        out.append(n)
        if "tags" in t:
            out.extend(get_names(t["tags"], n))
    return out
with open(sys.argv[1]) as f:
    root = json.load(f)
open(sys.argv[2], "w").write("\n".join(get_names(root.get("tags", []))))
PYEOF
    echo "  Saved tag list : $list_file"
  else
    grep -o '"name"[[:space:]]*:[[:space:]]*"[^"]*"' "$tags_file" \
      | cut -d'"' -f4 > "$list_file" 2>/dev/null || true
    echo "  Saved tag list : $list_file (basic - python3 not available)"
  fi
}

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
    echo "  [WARN] python3 not found - _types_ detected but cannot extract separately"
    echo "  [INFO] Install python3 on runner for reliable UDT handling"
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

# STEP 2 - SMART TAG IMPORT
echo ""
echo "=========================================="
echo "STEP 2 - Smart Tag Import"
echo "=========================================="

CURRENT_HASH=$(sha256sum "$TAGS_FILE" | cut -d' ' -f1)
echo "  Current hash : $CURRENT_HASH"

if [ ! -f "$HASH_FILE" ]; then
  echo "  Saved hash   : (none)"
  echo "  Mode         : FIRST DEPLOYMENT - importing all tags"
  echo ""
  do_import "Full Tag Import" "$TAGS_FILE" "$TAGS_PROVIDER"
  echo "$CURRENT_HASH" > "$HASH_FILE"
  save_tag_list "$TAGS_FILE" "$TAGS_LIST_FILE"
  echo "  Saved hash   : $HASH_FILE"

else
  SAVED_HASH=$(cat "$HASH_FILE")
  echo "  Saved hash   : $SAVED_HASH"

  if [ "$CURRENT_HASH" = "$SAVED_HASH" ]; then
    echo "  Mode         : NO CHANGES - skipping import"

  else
    echo "  Mode         : CHANGES DETECTED - importing new tags only"
    echo ""

    if command -v python3 >/dev/null 2>&1 && [ -f "$TAGS_LIST_FILE" ]; then
      python3 - "$TAGS_FILE" "$TAGS_LIST_FILE" "$NEW_TAGS_FILE" << 'PYEOF'
import json, sys
def get_all(tags, prefix=""):
    out = {}
    for t in tags:
        n = (prefix + "/" if prefix else "") + t.get("name", "")
        out[n] = t
        if "tags" in t:
            out.update(get_all(t["tags"], n))
    return out
with open(sys.argv[1]) as f:
    root = json.load(f)
with open(sys.argv[2]) as f:
    saved = set(l.strip() for l in f if l.strip())
all_tags  = get_all(root.get("tags", []))
new_names = [k for k in all_tags if k not in saved]
if not new_names:
    sys.exit(0)
print(f"NEW:{len(new_names)}")
for n in new_names:
    print(f"  + {n}")
new_top = []
seen = set()
for tag in root.get("tags", []):
    name = tag.get("name", "")
    if name not in saved and name not in seen:
        new_top.append(tag)
        seen.add(name)
    elif "tags" in tag:
        new_children = [c for c in tag["tags"] if name+"/"+c.get("name","") not in saved]
        if new_children:
            copy = {k: v for k, v in tag.items() if k != "tags"}
            copy["tags"] = new_children
            new_top.append(copy)
if new_top:
    with open(sys.argv[3], "w") as f:
        json.dump({"tagType": root.get("tagType","Folder"), "tags": new_top}, f, indent=2)
PYEOF

      if [ -f "$NEW_TAGS_FILE" ] && [ -s "$NEW_TAGS_FILE" ]; then
        do_import "New Tags Only" "$NEW_TAGS_FILE" "$TAGS_PROVIDER"
      else
        echo "  No new tags found in diff - nothing to import"
      fi

    else
      echo "  [WARN] Cannot diff - falling back to full MergeOverwrite import"
      echo ""
      do_import "Full Tag Import (fallback)" "$TAGS_FILE" "$TAGS_PROVIDER"
    fi

    echo "$CURRENT_HASH" > "$HASH_FILE"
    save_tag_list "$TAGS_FILE" "$TAGS_LIST_FILE"
    echo "  Updated hash : $HASH_FILE"
  fi
fi

echo ""
echo "=========================================="
echo "Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
