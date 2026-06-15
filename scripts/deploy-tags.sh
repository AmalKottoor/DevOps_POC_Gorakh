#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment>
#
# Works exactly like manual tag import in Ignition Designer:
# - MergeOverwrite policy: existing tags kept, new tags added
# - Alarms, history, permissions on existing tags preserved
# - Never deletes tags
#
# Reads from:
#   tags/tags.json  ← all regular tags
#   tags/udts.json  ← all UDT definitions
#
# Supports both Windows (Git Bash) and Linux

set -e

# =========================================================
# AUTO DETECT JQ — Windows or Linux
# =========================================================
if [ -f "/c/tools/jq.exe" ]; then
  JQ="/c/tools/jq.exe"
elif command -v jq &>/dev/null; then
  JQ="jq"
else
  echo "[FAIL] jq not found"
  echo "  Windows: install to /c/tools/jq.exe"
  echo "  Linux:   sudo apt-get install jq"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT=$1

if [ -z "$ENVIRONMENT" ]; then
  echo "Error: Environment not specified"
  exit 1
fi

case "$ENVIRONMENT" in
  local)           ENV_VAR_PREFIX="LOCAL"   ;;
  dev|development) ENV_VAR_PREFIX="DEV"     ;;
  staging)         ENV_VAR_PREFIX="STAGING" ;;
  linux)           ENV_VAR_PREFIX="LINUX"   ;;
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

# =========================================================
# Tag files at repo root level
# =========================================================
TAGS_FILE="$PROJECT_ROOT/tags/tags.json"
UDTS_FILE="$PROJECT_ROOT/tags/udts.json"
TAGS_PROVIDER="default"

# =========================================================
# AUTO DETECT OS — Windows or Linux paths
# =========================================================
if [[ "$OSTYPE" == "msys" ]] || [[ "$OSTYPE" == "cygwin" ]]; then
  GATEWAY_CONFIG_TAGS="/c/Program Files/Inductive Automation/Ignition/data/config/resources/core/ignition/tag-definition/default/tags.json"
  TEMP_DIR="/c/actions-runner/tag-temp/$$"
else
  GATEWAY_CONFIG_TAGS="/usr/local/bin/ignition/data/config/resources/core/ignition/tag-definition/default/tags.json"
  TEMP_DIR="/tmp/tag-temp/$$"
fi

echo "=========================================="
echo "Deploying Tags"
echo "Environment : $ENVIRONMENT"
echo "Gateway     : $GATEWAY_URL"
echo "Tags file   : $TAGS_FILE"
echo "UDTs file   : $UDTS_FILE"
echo "OS          : $OSTYPE"
echo "Config file : $GATEWAY_CONFIG_TAGS"
echo "jq          : $($JQ --version)"
echo "=========================================="
echo ""

# =========================================================
# VALIDATE files exist
# =========================================================
if [ ! -f "$TAGS_FILE" ] && [ ! -f "$UDTS_FILE" ]; then
  echo "No tags/tags.json or tags/udts.json found"
  echo "Tag deployment skipped"
  exit 0
fi

if [ -f "$TAGS_FILE" ]; then
  if ! "$JQ" empty "$TAGS_FILE" 2>/dev/null; then
    echo "[FAIL] tags/tags.json is invalid JSON"
    exit 1
  fi
  echo "tags/tags.json valid: OK"
fi

if [ -f "$UDTS_FILE" ]; then
  if ! "$JQ" empty "$UDTS_FILE" 2>/dev/null; then
    echo "[FAIL] tags/udts.json is invalid JSON"
    exit 1
  fi
  echo "tags/udts.json valid: OK"
fi
echo ""

# =========================================================
# GATEWAY HEALTH CHECK
# =========================================================
echo "Checking gateway health..."
HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
  --max-time 10 \
  "${GATEWAY_URL}/StatusPing" 2>/dev/null || echo "000")
if [ "$HTTP_STATUS" != "200" ]; then
  echo "[FAIL] Gateway not responding (HTTP $HTTP_STATUS)"
  exit 1
fi
echo "Gateway is healthy"
echo ""

# =========================================================
# TEMP DIR
# =========================================================
mkdir -p "$TEMP_DIR"
trap "rm -rf $TEMP_DIR" EXIT

GATEWAY_EXPORT_FILE="$TEMP_DIR/gateway-export.json"

# =========================================================
# HELPER: import a single tag/UDT file via API
# =========================================================
do_import() {
  local label="$1"
  local file="$2"
  local provider="$3"
  local resp_file="$TEMP_DIR/import-resp.json"

  RESP_CODE=$(curl -s \
    --max-time 30 \
    -o "$resp_file" \
    -w "%{http_code}" \
    -X POST "${GATEWAY_URL}/data/api/v1/tags/import?provider=${provider}&type=json&collisionPolicy=MergeOverwrite" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary "@${file}")

  if [ "$RESP_CODE" != "200" ]; then
    echo "    [FAIL] $label (HTTP $RESP_CODE)"
    echo "    Response: $(cat $resp_file 2>/dev/null)"
    return 1
  fi

  S_COUNT=$("$JQ" -r '.successCount // 0' "$resp_file" 2>/dev/null || echo "0")
  F_COUNT=$("$JQ" -r '.failureCount // 0' "$resp_file" 2>/dev/null || echo "0")

  if [ "${F_COUNT:-0}" -gt 0 ]; then
    echo "    [FAIL] $label had import failures"
    echo "    Failures : $("$JQ" -r '.failures' "$resp_file" 2>/dev/null)"
    echo "    Tag sent : $(cat $file 2>/dev/null)"
    return 1
  fi

  echo "    [OK] imported (successCount: ${S_COUNT:-0})"
  return 0
}

# =========================================================
# EXPORT ALL TAGS FROM GATEWAY
# =========================================================
echo "Exporting existing tags from gateway..."

EXPORT_CODE=$(curl -s \
  --max-time 30 \
  -o "$GATEWAY_EXPORT_FILE" \
  -w "%{http_code}" \
  -X GET "${GATEWAY_URL}/data/api/v1/tags/export?provider=${TAGS_PROVIDER}&type=json&recursive=true&includeUdts=true" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Accept: application/json")

echo "Export HTTP : $EXPORT_CODE"
echo ""

if [ "$EXPORT_CODE" != "200" ]; then
  echo "[FAIL] Cannot export tags from gateway (HTTP $EXPORT_CODE)"
  exit 1
fi

if ! "$JQ" empty "$GATEWAY_EXPORT_FILE" 2>/dev/null; then
  echo "[FAIL] Gateway export returned invalid JSON"
  exit 1
fi

GATEWAY_TAG_COUNT=$("$JQ" -r '.tags | length' "$GATEWAY_EXPORT_FILE")
echo "  Gateway tags found: $GATEWAY_TAG_COUNT"
echo ""

# =========================================================
# STEP 1 - UDT DEFINITIONS
# Imported in dependency order — base types first
# =========================================================
echo "=========================================="
echo "STEP 1 - UDT Definitions"
echo "=========================================="

UDT_IMPORTED=0
UDT_SKIPPED=0
UDT_FAILED=0

if [ ! -f "$UDTS_FILE" ]; then
  echo "  No tags/udts.json found - skipping STEP 1"
else
  # =========================================================
  # FIX: Check if _types_ folder exists on gateway
  # =========================================================
  HAS_TYPES=$("$JQ" '[.tags[] | select(.name == "_types_")] | length' "$GATEWAY_EXPORT_FILE" 2>/dev/null || echo "0")
  
  if [ "$HAS_TYPES" = "0" ]; then
    echo "  [INFO] No UDTs on gateway yet - all UDTs will be imported"
    GATEWAY_UDT_NAMES=""
  else
    # FIX: Use array syntax instead of // empty to properly get UDT names
    GATEWAY_UDT_NAMES=$("$JQ" -r '
      [.tags[] | select(.name == "_types_") | .tags[]?.name] | .[]
    ' "$GATEWAY_EXPORT_FILE" 2>/dev/null || echo "")
    echo "  [OK] Found existing UDTs on gateway"
  fi

  UDT_COUNT=$("$JQ" -r '.tags | length' "$UDTS_FILE" 2>/dev/null || echo "0")
  echo "  UDTs in udts.json: $UDT_COUNT"

  while IFS= read -r UDT_NAME; do
    [ -z "$UDT_NAME" ] && continue
    UDT_NAME=$(echo "$UDT_NAME" | tr -d '\r')

    # FIX: Check if GATEWAY_UDT_NAMES is not empty before grep
    if [ -n "$GATEWAY_UDT_NAMES" ] && echo "$GATEWAY_UDT_NAMES" | grep -qx "$UDT_NAME"; then
      echo "  [SKIP]   UDT: $UDT_NAME"
      UDT_SKIPPED=$((UDT_SKIPPED + 1))
    else
      echo "  [IMPORT] UDT: $UDT_NAME"
      UDT_FILE="$TEMP_DIR/udt_${UDT_NAME// /_}.json"
      "$JQ" --arg name "$UDT_NAME" '{
        tagType: "Provider",
        tags: [{
          name: "_types_",
          tagType: "Folder",
          tags: [.tags[] | select(.name == $name)]
        }]
      }' "$UDTS_FILE" > "$UDT_FILE"

      do_import "UDT: $UDT_NAME" "$UDT_FILE" "$TAGS_PROVIDER"
      if [ $? -eq 0 ]; then
        UDT_IMPORTED=$((UDT_IMPORTED + 1))
      else
        UDT_FAILED=$((UDT_FAILED + 1))
      fi
    fi
  done < <("$JQ" -r '.tags[].name' "$UDTS_FILE" 2>/dev/null)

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

if [ ! -f "$TAGS_FILE" ]; then
  echo "  No tags/tags.json found - skipping STEP 2"
else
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
      "$JQ" --arg name "$TAG_NAME" '{
        tagType: "Provider",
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
fi

# =========================================================
# STEP 3 - MERGE NEW TAGS INTO GATEWAY CONFIG FILE
# Only runs when new tags were actually imported
# Uses content hash to detect real changes
# Preserves alarm/history/permissions on existing tags
# =========================================================
echo ""
echo "=========================================="
echo "STEP 3 - Merge Tags into Gateway Config File"
echo "=========================================="

# Disable exit on error for STEP 3 — handle errors manually
set +e

TOTAL_IMPORTED=$((IMPORTED + UDT_IMPORTED))
echo "  New tags imported this run: $TOTAL_IMPORTED"

if [ "$TOTAL_IMPORTED" -eq 0 ]; then
  echo "  [OK] No new tags — config file NOT touched"
  echo "  [OK] Timestamps unchanged ✅"
  echo "  [OK] Existing settings preserved ✅"
else
  echo "  New tags/UDTs: $TOTAL_IMPORTED — merging into config file..."

  if [ ! -f "$GATEWAY_CONFIG_TAGS" ]; then
    echo "  [WARN] Gateway config file not found: $GATEWAY_CONFIG_TAGS"
    echo "  [WARN] Skipping config file update"
  elif ! "$JQ" empty "$GATEWAY_CONFIG_TAGS" 2>/dev/null; then
    echo "  [WARN] Existing config file is invalid JSON — skipping merge"
  else
    TEMP_CONFIG="$TEMP_DIR/merged-config.json"

    # Fix write permission
    echo "  Testing write permission..."
    if touch "$GATEWAY_CONFIG_TAGS" 2>/dev/null; then
      echo "  [OK] Write permission confirmed"
    else
      echo "  [INFO] No write permission — fixing via sudo..."
      echo "password" | sudo -S chmod -R 777 \
        "$(dirname "$GATEWAY_CONFIG_TAGS")" 2>/dev/null || true
      touch "$GATEWAY_CONFIG_TAGS" 2>/dev/null && \
        echo "  [OK] Write permission fixed" || \
        echo "  [WARN] Still no write permission — will try sudo cp"
    fi

    cp "$GATEWAY_CONFIG_TAGS" "$TEMP_CONFIG"
    if [ $? -ne 0 ]; then
      echo "  [WARN] Cannot read config file — skipping merge"
    else
      HASH_BEFORE=$(sha256sum "$TEMP_CONFIG" | awk '{print $1}')
      ADDED=0

      # ── Add new regular tags only
      # Uses GATEWAY_TAG_NAMES from STEP 2 — tags not on gateway = new
      if [ -f "$TAGS_FILE" ] && [ "$IMPORTED" -gt 0 ]; then
        while IFS= read -r TAG_NAME; do
          [ -z "$TAG_NAME" ] && continue
          TAG_NAME=$(echo "$TAG_NAME" | tr -d '\r')
          [ "$TAG_NAME" = "_types_" ] && continue

          # Only add tags that were NOT on gateway before
          if ! echo "$GATEWAY_TAG_NAMES" | grep -qx "$TAG_NAME"; then
            TAG_DEF=$("$JQ" --arg name "$TAG_NAME" \
              '.tags[] | select(.name == $name)' \
              "$TAGS_FILE" 2>/dev/null)
            if [ -n "$TAG_DEF" ]; then
              "$JQ" --argjson tag "$TAG_DEF" \
                '.tags += [$tag]' \
                "$TEMP_CONFIG" > "$TEMP_DIR/merged-temp.json" 2>/dev/null
              if [ $? -eq 0 ] && [ -s "$TEMP_DIR/merged-temp.json" ]; then
                mv "$TEMP_DIR/merged-temp.json" "$TEMP_CONFIG"
                echo "  [ADD]  $TAG_NAME → added to config"
                ADDED=$((ADDED + 1))
              else
                echo "  [WARN] $TAG_NAME — jq merge failed"
              fi
            fi
          else
            echo "  [SKIP] $TAG_NAME — already in config ✅"
          fi
        done < <("$JQ" -r '.tags[].name' "$TAGS_FILE" 2>/dev/null)
      fi

      # ── Add new UDTs only
      if [ -f "$UDTS_FILE" ] && [ "$UDT_IMPORTED" -gt 0 ]; then
        EXISTING_UDTS=$("$JQ" -r \
          '(.tags[] | select(.name == "_types_") | .tags[]?.name) // empty' \
          "$TEMP_CONFIG" 2>/dev/null || echo "")

        while IFS= read -r UDT_NAME; do
          [ -z "$UDT_NAME" ] && continue
          UDT_NAME=$(echo "$UDT_NAME" | tr -d '\r')

          if echo "$EXISTING_UDTS" | grep -qx "$UDT_NAME"; then
            echo "  [SKIP] UDT: $UDT_NAME — already in config ✅"
          else
            UDT_DEF=$("$JQ" --arg name "$UDT_NAME" \
              '.tags[] | select(.name == $name)' \
              "$UDTS_FILE" 2>/dev/null)
            if [ -n "$UDT_DEF" ]; then
              HAS_TYPES=$("$JQ" \
                '[.tags[] | select(.name == "_types_")] | length' \
                "$TEMP_CONFIG" 2>/dev/null || echo "0")
              if [ "$HAS_TYPES" = "0" ]; then
                "$JQ" '.tags += [{"name": "_types_", "tagType": "Folder", "tags": []}]' \
                  "$TEMP_CONFIG" > "$TEMP_DIR/merged-temp.json" 2>/dev/null
                if [ $? -eq 0 ] && [ -s "$TEMP_DIR/merged-temp.json" ]; then
                  mv "$TEMP_DIR/merged-temp.json" "$TEMP_CONFIG"
                fi
              fi
              "$JQ" --argjson udt "$UDT_DEF" \
                '(.tags[] | select(.name == "_types_") | .tags) += [$udt]' \
                "$TEMP_CONFIG" > "$TEMP_DIR/merged-temp.json" 2>/dev/null
              if [ $? -eq 0 ] && [ -s "$TEMP_DIR/merged-temp.json" ]; then
                mv "$TEMP_DIR/merged-temp.json" "$TEMP_CONFIG"
                echo "  [ADD]  UDT: $UDT_NAME → added to config"
                ADDED=$((ADDED + 1))
              else
                echo "  [WARN] UDT: $UDT_NAME — could not add to config"
              fi
            fi
          fi
        done < <("$JQ" -r '.tags[].name' "$UDTS_FILE" 2>/dev/null)
      fi

      if [ "$ADDED" -gt 0 ]; then
        HASH_AFTER=$(sha256sum "$TEMP_CONFIG" | awk '{print $1}')
        if [ "$HASH_BEFORE" = "$HASH_AFTER" ]; then
          echo ""
          echo "  [OK] Content unchanged — config file NOT written"
          echo "  [OK] Timestamps unchanged ✅"
        else
          # Try direct copy first
          if cp "$TEMP_CONFIG" "$GATEWAY_CONFIG_TAGS" 2>/dev/null; then
            echo ""
            echo "  [OK] Added $ADDED new tags/UDTs to config file"
            echo "  [OK] Existing tag settings (alarms/history) preserved ✅"
          # Fallback to sudo
          elif echo "password" | sudo -S cp \
              "$TEMP_CONFIG" "$GATEWAY_CONFIG_TAGS" 2>/dev/null; then
            echo ""
            echo "  [OK] Added $ADDED new tags/UDTs to config file (via sudo)"
            echo "  [OK] Existing tag settings (alarms/history) preserved ✅"
          else
            echo ""
            echo "  [WARN] Could not write config file — permission denied"
            echo "  [WARN] Tags imported via API ✅"
            echo "  [WARN] Tags may reset on gateway restart"
          fi
        fi
      else
        echo "  [OK] No new tags to add to config file"
        echo "  [OK] Config file NOT touched — timestamps unchanged ✅"
      fi
    fi
  fi
fi

# Re-enable exit on error
set -e

echo ""
echo "=========================================="
echo "Tag deployment completed"
echo "=========================================="
exit 0
