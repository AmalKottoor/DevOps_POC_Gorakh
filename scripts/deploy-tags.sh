#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>

set -e

JQ="/c/tools/jq.exe"
if [ ! -f "$JQ" ]; then
  echo "[FAIL] jq not found at /c/tools/jq.exe"
  exit 1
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
echo "jq:             $($JQ --version)"
echo "=========================================="
echo ""

# =========================================================
# Find tags.json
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
# VALIDATE JSON
# =========================================================
if ! "$JQ" empty "$TAGS_FILE" 2>/dev/null; then
  echo "[FAIL] tags.json is invalid JSON"
  exit 1
fi
echo "tags.json valid: OK"

TAGS_PROVIDER=$("$JQ" -r '.provider // empty' "$TAGS_FILE" 2>/dev/null || echo "")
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

# =========================================================
# TEMP DIR
# =========================================================
TEMP_DIR="/c/actions-runner/tag-temp/$$"
mkdir -p "$TEMP_DIR"
trap "rm -rf $TEMP_DIR" EXIT

GATEWAY_EXPORT_FILE="$TEMP_DIR/gateway-export.json"
CURL_RESPONSE_FILE="$TEMP_DIR/curl-response.txt"

# =========================================================
# HELPER: import a single tag/UDT file via API
# Uses temp file — avoids head -n -1 issue
# =========================================================
do_import() {
  local label="$1"
  local file="$2"
  local provider="$3"

  local resp_file="$TEMP_DIR/import-resp.json"

  RESP_CODE=$(curl -s \
    -o "$resp_file" \
    -w "%{http_code}" \
    -X POST "${GATEWAY_URL}/data/api/v1/tags/import?provider=${provider}&type=json&collisionPolicy=MergeOverwrite" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary "@${file}")

  if [ "$RESP_CODE" != "200" ]; then
    echo "    [FAIL] $label (HTTP $RESP_CODE)"
    return 1
  fi

  S_COUNT=$("$JQ" -r '.successCount // 0' "$resp_file" 2>/dev/null || echo "0")
  F_COUNT=$("$JQ" -r '.failureCount // 0' "$resp_file" 2>/dev/null || echo "0")

  if [ "${F_COUNT:-0}" -gt 0 ]; then
    echo "    [FAIL] $label had import failures"
    return 1
  fi

  echo "    [OK] imported (successCount: ${S_COUNT:-0})"
  return 0
}

# =========================================================
# EXPORT ALL TAGS FROM GATEWAY
# Uses temp file — avoids head -n -1 truncation issue
# =========================================================
echo "Exporting existing tags from gateway..."

EXPORT_CODE=$(curl -s \
  -o "$GATEWAY_EXPORT_FILE" \
  -w "%{http_code}" \
  -X GET "${GATEWAY_URL}/data/api/v1/tags/export?provider=${TAGS_PROVIDER}&type=json&recursive=true&includeUdts=true" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Accept: application/json")

echo "Export HTTP : $EXPORT_CODE"
echo ""

if [ "$EXPORT_CODE" != "200" ]; then
  echo "[FAIL] Cannot export tags from gateway (HTTP $EXPORT_CODE)"
  echo "       Tag deployment skipped"
  exit 1
fi

# Verify export file is valid JSON
if ! "$JQ" empty "$GATEWAY_EXPORT_FILE" 2>/dev/null; then
  echo "[FAIL] Gateway export returned invalid JSON"
  exit 1
fi

GATEWAY_TAG_COUNT=$("$JQ" -r '.tags | length' "$GATEWAY_EXPORT_FILE")
echo "  Gateway tags found: $GATEWAY_TAG_COUNT"
echo ""

# =========================================================
# STEP 1 - UDT DEFINITIONS
# =========================================================
echo "=========================================="
echo "STEP 1 - UDT Definitions"
echo "=========================================="

HAS_TYPES=$("$JQ" -r '[.tags[] | select(.name == "_types_")] | length' "$TAGS_FILE")

if [ "$HAS_TYPES" = "0" ]; then
  echo "  No _types_ found - skipping STEP 1"
else
  echo "  Found _types_ in tags.json"

  UDT_IMPORTED=0
  UDT_SKIPPED=0
  UDT_FAILED=0

  TAG_TYPE=$("$JQ" -r '.tagType' "$TAGS_FILE")

  GATEWAY_UDT_NAMES=$("$JQ" -r '
    (.tags[] | select(.name == "_types_") | .tags[]?.name) // empty
  ' "$GATEWAY_EXPORT_FILE" 2>/dev/null || echo "")

  while IFS= read -r UDT_NAME; do
    [ -z "$UDT_NAME" ] && continue
    UDT_NAME=$(echo "$UDT_NAME" | tr -d '\r')

    if echo "$GATEWAY_UDT_NAMES" | grep -qx "$UDT_NAME"; then
      echo "  [SKIP]   UDT: $UDT_NAME"
      UDT_SKIPPED=$((UDT_SKIPPED + 1))
    else
      echo "  [IMPORT] UDT: $UDT_NAME"
      UDT_FILE="$TEMP_DIR/udt_${UDT_NAME// /_}.json"
      "$JQ" --arg name "$UDT_NAME" --arg tagtype "$TAG_TYPE" '{
        tagType: $tagtype,
        tags: [{
          name: "_types_",
          tagType: "Folder",
          tags: [.tags[] | select(.name == "_types_") | .tags[] | select(.name == $name)]
        }]
      }' "$TAGS_FILE" > "$UDT_FILE"

      do_import "UDT: $UDT_NAME" "$UDT_FILE" "$TAGS_PROVIDER"
      if [ $? -eq 0 ]; then
        UDT_IMPORTED=$((UDT_IMPORTED + 1))
      else
        UDT_FAILED=$((UDT_FAILED + 1))
      fi
    fi

  done < <("$JQ" -r '.tags[] | select(.name == "_types_") | .tags[]?.name' "$TAGS_FILE" 2>/dev/null)

  echo ""
  echo "  UDT Summary:"
  echo "    Skipped  : $UDT_SKIPPED  (already on gateway)"
  echo "    Imported : $UDT_IMPORTED (new UDTs)"
  echo "    Failed   : $UDT_FAILED"

  if [ "$UDT_FAILED" -gt 0 ]; then
    echo "[FAIL] $UDT_FAILED UDT(s) failed - stopping"
    exit 1
  fi

  if [ "$UDT_IMPORTED" -gt 0 ]; then
    echo "  Waiting 2s for gateway to register UDT types..."
    sleep 2
  fi
fi

# =========================================================
# STEP 2 - TAG BY TAG IMPORT
# =========================================================
echo ""
echo "=========================================="
echo "STEP 2 - Tag by Tag Import"
echo "=========================================="

IMPORTED=0
SKIPPED=0
FAILED=0

TAG_TYPE=$("$JQ" -r '.tagType' "$TAGS_FILE")

# Get all tag names from gateway export
GATEWAY_TAG_NAMES=$("$JQ" -r '.tags[].name' "$GATEWAY_EXPORT_FILE")

while IFS= read -r TAG_NAME; do
  [ -z "$TAG_NAME" ] && continue
  TAG_NAME=$(echo "$TAG_NAME" | tr -d '\r')
  [ "$TAG_NAME" = "_types_" ] && continue

  if echo "$GATEWAY_TAG_NAMES" | grep -qx "$TAG_NAME"; then
    echo "  [SKIP]   $TAG_NAME"
    SKIPPED=$((SKIPPED + 1))
  else
    echo "  [IMPORT] $TAG_NAME"
    TAG_FILE="$TEMP_DIR/tag_${TAG_NAME// /_}.json"
    "$JQ" --arg name "$TAG_NAME" --arg tagtype "$TAG_TYPE" '{
      tagType: $tagtype,
      tags: [.tags[] | select(.name == $name)]
    }' "$TAGS_FILE" > "$TAG_FILE"

    do_import "$TAG_NAME" "$TAG_FILE" "$TAGS_PROVIDER"
    if [ $? -eq 0 ]; then
      IMPORTED=$((IMPORTED + 1))
    else
      FAILED=$((FAILED + 1))
    fi
  fi

done < <("$JQ" -r '.tags[].name' "$TAGS_FILE")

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
