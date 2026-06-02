#!/bin/bash
# Deploy Ignition Tags to Gateway via REST API
# Usage: ./scripts/deploy-tags.sh <environment> <project_path>
# Example: ./scripts/deploy-tags.sh local projects/TestProject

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
  echo "Usage: ./scripts/deploy-tags.sh <environment> <project_path>"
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

# ─── Resolve credentials from env vars
GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval      echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"

# ─── Fallback to config file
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
  echo "⚠️  No tags.json found in $PROJECT_PATH/ignition/tags/"
  echo "Tag deployment skipped for $PROJECT_NAME"
  exit 0
fi

echo "✓ Found tags file: $TAGS_FILE"

# =========================================================
# AUTO-DETECT TAGS PROVIDER
# =========================================================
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
  echo "✗ Gateway not responding (HTTP $HTTP_STATUS)"
  exit 1
fi
echo "✓ Gateway is healthy"
echo ""

# =========================================================
# STEP 1 — BULK IMPORT (MergeOverwrite)
# - Tags in tags.json  → created or updated
# - Tags NOT in json   → completely untouched on gateway
# =========================================================
echo "=========================================="
echo "STEP 1 — Bulk Tag Import (MergeOverwrite)"
echo "=========================================="
echo "  → Tags in tags.json : created or updated"
echo "  → Tags not in json  : untouched on gateway"
echo ""

RESPONSE=$(curl -s -w "\n%{http_code}" \
  -X POST "${GATEWAY_URL}/data/api/v1/tags/import?provider=${TAGS_PROVIDER}&type=json&collisionPolicy=MergeOverwrite" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Content-Type: application/json" \
  --data-binary "@${TAGS_FILE}")

BODY=$(echo "$RESPONSE" | head -n -1)
CODE=$(echo "$RESPONSE" | tail -n 1)

echo "  HTTP Status  : $CODE"
echo "  Response     : $BODY"
echo ""

if [ "$CODE" != "200" ]; then
  echo "✗ Tag import failed (HTTP $CODE)"
  exit 1
fi

SUCCESS_COUNT=$(echo "$BODY" | grep -o '"successCount":[0-9]*' | cut -d':' -f2)
FAILURE_COUNT=$(echo "$BODY" | grep -o '"failureCount":[0-9]*' | cut -d':' -f2)
FAILURES=$(echo      "$BODY" | grep -o '"failures":\[[^]]*\]')

echo "  successCount : ${SUCCESS_COUNT:-unknown}"
echo "  failureCount : ${FAILURE_COUNT:-0}"

if [ "${FAILURE_COUNT:-0}" -gt 0 ]; then
  echo "  failures : $FAILURES"
  echo "✗ Some tags failed to import"
  exit 1
fi

echo "✓ Bulk import completed"

# =========================================================
# STEP 2 — TAG VALUE OVERRIDES (local only)
# Reads tag_overrides section from config/environments/local.yaml
# Writes only the VALUE of each listed tag via tags/write API
# Every other tag and tag config remains completely untouched
# =========================================================
echo ""
echo "=========================================="
echo "STEP 2 — Tag Value Overrides"
echo "=========================================="

if [ "$ENVIRONMENT" != "local" ]; then
  echo "  [INFO] Overrides only apply to local environment — skipping"
else
  # Check if tag_overrides section exists in local.yaml
  HAS_OVERRIDES=$(grep -c "^tag_overrides:" "$CONFIG_FILE" 2>/dev/null || echo "0")

  if [ "$HAS_OVERRIDES" = "0" ]; then
    echo "  [INFO] No tag_overrides section in $CONFIG_FILE — skipping"
    echo "  [INFO] Add a tag_overrides: block to local.yaml to enable this"
  else
    echo "  Reading overrides from: $CONFIG_FILE"
    echo "  Note: only listed tag VALUES are written — nothing else changes"
    echo ""

    if ! command -v python3 &>/dev/null; then
      echo "  [WARN] python3 not found — cannot parse YAML overrides"
    else
      # Parse tag_overrides from local.yaml using python3
      # Outputs: TAG|||VALUE|||NOTE per line
      PAIRS=$(python3 -c "
import sys

overrides = []
in_overrides = False
current = {}

with open('$CONFIG_FILE') as f:
    for line in f:
        stripped = line.rstrip()

        if stripped.startswith('tag_overrides:'):
            in_overrides = True
            continue

        if in_overrides:
            # Stop if new top-level key
            if stripped and not stripped.startswith(' ') and not stripped.startswith('-'):
                break
            if stripped.strip().startswith('- tag:'):
                if current:
                    overrides.append(current)
                current = {'tag': stripped.split('tag:')[1].strip().strip('\"').strip(\"'\"), 'value': '', 'note': ''}
            elif stripped.strip().startswith('value:') and current:
                current['value'] = stripped.split('value:')[1].strip().strip('\"').strip(\"'\")
            elif stripped.strip().startswith('note:') and current:
                current['note'] = stripped.split('note:')[1].strip().strip('\"').strip(\"'\")

if current:
    overrides.append(current)

for o in overrides:
    if o['tag']:
        print(f\"{o['tag']}|||{o['value']}|||{o['note']}\")
")

      TOTAL=$(echo "$PAIRS" | grep -c '|||' || echo "0")
      echo "  Overrides to apply: $TOTAL"
      echo ""

      OVERRIDE_SUCCESS=0
      OVERRIDE_FAILED=0
      OVERRIDE_FAILED_LIST=()

      while IFS= read -r line; do
        [ -z "$line" ] && continue

        TAG_PATH=$(echo "$line" | cut -d'|' -f1)
        TAG_VALUE=$(echo "$line" | cut -d'|' -f4)
        TAG_NOTE=$(echo "$line"  | cut -d'|' -f7)

        [ -z "$TAG_PATH" ] && continue

        echo "  ------------------------------------------"
        echo "  Tag   : $TAG_PATH"
        echo "  Value : $TAG_VALUE"
        [ -n "$TAG_NOTE" ] && echo "  Note  : $TAG_NOTE"

        # Wrap value in quotes if it looks like a string (not number/bool)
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

        WRITE_BODY_RESP=$(echo "$WRITE_RESPONSE" | head -n -1)
        WRITE_CODE=$(echo      "$WRITE_RESPONSE" | tail -n 1)

        echo "  HTTP  : $WRITE_CODE"
        echo "  Resp  : $WRITE_BODY_RESP"

        if [ "$WRITE_CODE" = "200" ]; then
          echo "  ✓ Value updated"
          OVERRIDE_SUCCESS=$((OVERRIDE_SUCCESS + 1))
        else
          echo "  ✗ Failed (HTTP $WRITE_CODE)"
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
echo "✓ Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
exit 0
