#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>
#
# FLOW:
#   STEP 1 — UDT definitions (_types_)
#             Export UDTs from gateway
#             Compare each UDT → import only NEW UDTs
#   STEP 2 — Tag by tag
#             Export all tags from gateway
#             Compare each tag → import only NEW tags
#             Existing tags → SKIP
#   If export fails or python3 missing → FAIL (no import)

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

# =========================================================
# Find tags.json — support both folder structures:
#   projects/<name>/ignition/tags/tags.json  (standard)
#   projects/<name>/tags/tags.json           (flat)
# =========================================================
TAGS_FILE=""
if [ -f "$PROJECT_PATH/ignition/tags/tags.json" ]; then
  TAGS_FILE="$PROJECT_PATH/ignition/tags/tags.json"
elif [ -f "$PROJECT_PATH/tags/tags.json" ]; then
  TAGS_FILE="$PROJECT_PATH/tags/tags.json"
fi

if [ -z "$TAGS_FILE" ]; then
  echo "No tags.json found in:"
  echo "  $PROJECT_PATH/ignition/tags/tags.json"
  echo "  $PROJECT_PATH/tags/tags.json"
  echo "Tag deployment skipped for $PROJECT_NAME"
  exit 0
fi

echo "Found tags file: $TAGS_FILE"

# =========================================================
# CHECK python3 — required for export + diff
# =========================================================
if [ -z "$PYTHON3" ]; then
  echo "[FAIL] python3 not found at /c/tools/python/python.exe"
  echo "       Tag deployment skipped - fix python3 path and retry"
  exit 1
fi
echo "python3: $($PYTHON3 --version 2>&1)"

# =========================================================
# VALIDATE JSON
# =========================================================
JSON_CHECK=$("$PYTHON3" -c "
import json, sys
try:
    with open(sys.argv[1]) as f:
        json.load(f)
    print('OK')
except json.JSONDecodeError as e:
    print(f'ERROR: {e}')
    sys.exit(1)
" "$TAGS_FILE" 2>&1)
if echo "$JSON_CHECK" | grep -q "ERROR"; then
  echo "[FAIL] tags.json is invalid JSON: $JSON_CHECK"
  echo "       Fix the file and recommit before deploying"
  exit 1
fi
echo "tags.json valid: OK"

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
HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" "${GATEWAY_URL}/StatusPing" 2>/dev/null || echo "000")
if [ "$HTTP_STATUS" != "200" ]; then
  echo "[FAIL] Gateway not responding (HTTP $HTTP_STATUS)"
  exit 1
fi
echo "Gateway is healthy"
echo ""

TEMP_DIR=$(mktemp -d)
trap "rm -rf $TEMP_DIR" EXIT
GATEWAY_EXPORT_FILE="$TEMP_DIR/gateway-export.json"

# =========================================================
# HELPER: convert Windows path to bash path
# =========================================================
convert_to_bash_path() {
  local p="$1"
  p=$(echo "$p" | sed 's|\\|/|g')
  if echo "$p" | grep -qE "^[A-Za-z]:/"; then
    p=$(echo "$p" | sed 's|^\([A-Za-z]\):/|/\L\1/|')
  fi
  echo "$p"
}

# =========================================================
# HELPER: import a single tag/UDT file via API
# =========================================================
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
    echo "    [FAIL] $label (HTTP $RESP_CODE)"
    return 1
  fi
  S_COUNT=$(echo "$RESP_BODY" | grep -o '"successCount":[0-9]*' | cut -d':' -f2)
  F_COUNT=$(echo "$RESP_BODY" | grep -o '"failureCount":[0-9]*' | cut -d':' -f2)
  if [ "${F_COUNT:-0}" -gt 0 ]; then
    echo "    [FAIL] $label had import failures"
    return 1
  fi
  echo "    [OK] imported (successCount: ${S_COUNT:-0})"
  return 0
}

# =========================================================
# EXPORT ALL TAGS FROM GATEWAY — used by STEP 1 + STEP 2
# =========================================================
echo "Exporting existing tags from gateway..."
EXPORT_RESP=$(curl -s -w "\n%{http_code}" \
  -X GET "${GATEWAY_URL}/data/api/v1/tags/export?provider=${TAGS_PROVIDER}&type=json&recursive=true&includeUdts=true" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Accept: application/json")

EXPORT_BODY=$(echo "$EXPORT_RESP" | head -n -1)
EXPORT_CODE=$(echo "$EXPORT_RESP" | tail -n 1)
echo "Export HTTP : $EXPORT_CODE"
echo ""

if [ "$EXPORT_CODE" != "200" ]; then
  echo "[FAIL] Cannot export tags from gateway (HTTP $EXPORT_CODE)"
  echo "       Tag deployment skipped - cannot determine what is already on gateway"
  echo "       Fix gateway connection and retry"
  exit 1
fi

echo "$EXPORT_BODY" > "$GATEWAY_EXPORT_FILE"

# =========================================================
# STEP 1 - UDT DEFINITIONS
# Export + diff + import only NEW UDTs
# =========================================================
echo "=========================================="
echo "STEP 1 - UDT Definitions"
echo "=========================================="

UDT_IMPORTED=0
UDT_SKIPPED=0
UDT_FAILED=0

while IFS= read -r line; do
  if echo "$line" | grep -q "^NO_TYPES$"; then
    echo "  No _types_ found - skipping STEP 1"

  elif echo "$line" | grep -q "^SKIP:"; then
    UDT_NAME="${line#SKIP:}"
    echo "  [SKIP]   UDT: $UDT_NAME"
    UDT_SKIPPED=$((UDT_SKIPPED + 1))

  elif echo "$line" | grep -q "^IMPORT:"; then
    UDT_NAME=$(echo "$line" | cut -d':' -f2)
    UDT_FILE=$(echo "$line" | cut -d':' -f3-)
    UDT_FILE=$(convert_to_bash_path "$UDT_FILE")
    echo "  [IMPORT] UDT: $UDT_NAME"
    if [ -f "$UDT_FILE" ]; then
      do_import "UDT: $UDT_NAME" "$UDT_FILE" "$TAGS_PROVIDER"
      if [ $? -eq 0 ]; then
        UDT_IMPORTED=$((UDT_IMPORTED + 1))
      else
        UDT_FAILED=$((UDT_FAILED + 1))
      fi
    else
      echo "    [WARN] file not found: $UDT_FILE"
      UDT_FAILED=$((UDT_FAILED + 1))
    fi
  fi

done < <("$PYTHON3" - "$TAGS_FILE" "$GATEWAY_EXPORT_FILE" "$TEMP_DIR" << 'PYEOF'
import json, sys, os

def get_udt_names(tags):
    out = set()
    for t in tags:
        out.add(t.get("name", ""))
    return out

with open(sys.argv[1]) as f:
    repo_root = json.load(f)

with open(sys.argv[2]) as f:
    gateway_root = json.load(f)

gateway_tags  = gateway_root.get("tags", [])
gateway_types = next((t for t in gateway_tags if t.get("name") == "_types_"), None)
gateway_udt_names = get_udt_names(gateway_types.get("tags", [])) if gateway_types else set()

repo_tags  = repo_root.get("tags", [])
repo_types = next((t for t in repo_tags if t.get("name") == "_types_"), None)

if not repo_types:
    print("NO_TYPES")
    sys.exit(0)

repo_udts = repo_types.get("tags", [])
tag_type  = repo_root.get("tagType", "Folder")
temp_dir  = sys.argv[3]

for udt in repo_udts:
    name = udt.get("name", "")
    if not name:
        continue
    if name in gateway_udt_names:
        print(f"SKIP:{name}")
    else:
        safe_name = name.replace(' ', '_').replace('/', '_')
        out_file  = os.path.join(temp_dir, f"udt_{safe_name}.json")
        single    = {
            "tagType": tag_type,
            "tags": [{"name": "_types_", "tagType": "Folder", "tags": [udt]}]
        }
        with open(out_file, "w") as f:
            json.dump(single, f, indent=2)
        print(f"IMPORT:{name}:{out_file}")
PYEOF
)

if [ $((UDT_IMPORTED + UDT_SKIPPED + UDT_FAILED)) -gt 0 ]; then
  echo ""
  echo "  UDT Summary:"
  echo "    Skipped  : $UDT_SKIPPED  (already on gateway)"
  echo "    Imported : $UDT_IMPORTED (new UDTs)"
  echo "    Failed   : $UDT_FAILED"
  if [ "$UDT_FAILED" -gt 0 ]; then
    echo ""
    echo "[FAIL] $UDT_FAILED UDT(s) failed to import - stopping deployment"
    exit 1
  fi
  if [ "$UDT_IMPORTED" -gt 0 ]; then
    echo "  Waiting 2s for gateway to register UDT types..."
    sleep 2
  fi
fi

# =========================================================
# STEP 2 - TAG BY TAG IMPORT
# Export + diff + import only NEW tags
# =========================================================
echo ""
echo "=========================================="
echo "STEP 2 - Tag by Tag Import"
echo "=========================================="

IMPORTED=0
SKIPPED=0
FAILED=0

while IFS= read -r line; do
  if echo "$line" | grep -q "^SKIP:"; then
    TAG_NAME="${line#SKIP:}"
    echo "  [SKIP]   $TAG_NAME"
    SKIPPED=$((SKIPPED + 1))

  elif echo "$line" | grep -q "^IMPORT:"; then
    TAG_NAME=$(echo "$line" | cut -d':' -f2)
    TAG_FILE=$(echo "$line" | cut -d':' -f3-)
    TAG_FILE=$(convert_to_bash_path "$TAG_FILE")
    echo "  [IMPORT] $TAG_NAME"
    if [ -f "$TAG_FILE" ]; then
      do_import "$TAG_NAME" "$TAG_FILE" "$TAGS_PROVIDER"
      if [ $? -eq 0 ]; then
        IMPORTED=$((IMPORTED + 1))
      else
        FAILED=$((FAILED + 1))
      fi
    else
      echo "    [WARN] file not found: $TAG_FILE"
      FAILED=$((FAILED + 1))
    fi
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
        print(f"SKIP:{name}")
    else:
        safe_name = name.replace(' ', '_').replace('/', '_')
        out_file  = os.path.join(temp_dir, f"tag_{safe_name}.json")
        single    = {"tagType": tag_type, "tags": [tag]}
        with open(out_file, "w") as f:
            json.dump(single, f, indent=2)
        print(f"IMPORT:{name}:{out_file}")
PYEOF
)

echo ""
echo "  Tag Summary:"
echo "    Skipped  : $SKIPPED  (already on gateway)"
echo "    Imported : $IMPORTED (new tags)"
echo "    Failed   : $FAILED"

if [ "$FAILED" -gt 0 ]; then
  echo ""
  echo "[FAIL] $FAILED tag(s) failed to import"
  exit 1
fi

echo ""
echo "=========================================="
echo "Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
