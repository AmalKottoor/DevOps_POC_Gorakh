#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1

# ─── Argument check
if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Missing required argument"
  echo "Usage: ./scripts/deploy-modules.sh <environment>"
  echo "       Environments: local | dev | staging | linux | prod"
  exit 1
fi

# ─── Environment mapping
case "$ENVIRONMENT_INPUT" in
  local)            ENVIRONMENT="local";   ENV_VAR_PREFIX="LOCAL"   ;;
  dev|development)  ENVIRONMENT="dev";     ENV_VAR_PREFIX="DEV"     ;;
  staging)          ENVIRONMENT="staging"; ENV_VAR_PREFIX="STAGING" ;;
  linux)            ENVIRONMENT="linux";   ENV_VAR_PREFIX="LINUX"   ;;
  prod|production)  ENVIRONMENT="prod";    ENV_VAR_PREFIX="PROD"    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT_INPUT"
    echo "       Valid: local | dev | staging | linux | prod"
    exit 1
    ;;
esac

# ─── Config file check
CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Config file not found: $CONFIG_FILE"
  exit 1
fi

# ─── Read config values
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

# ─── Resolve credentials
GATEWAY_URL="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_URL)"
API_KEY="$(eval echo \$${ENV_VAR_PREFIX}_GATEWAY_API_KEY)"

if [ -z "$GATEWAY_URL" ]; then GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"; fi
if [ -z "$API_KEY" ];     then API_KEY="$API_KEY_FROM_CONFIG"; fi
if [ -z "$API_KEY" ] && [ -f "$PROJECT_ROOT/secrets/gateway_api_key" ]; then
  API_KEY=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/gateway_api_key")
fi

if [ -z "$GATEWAY_URL" ]; then echo "✗ GATEWAY_URL not configured"; exit 1; fi
if [ -z "$API_KEY" ];     then echo "✗ API_KEY not configured";     exit 1; fi

GATEWAY_URL="${GATEWAY_URL%/}"
MODULES_SOURCE="$PROJECT_ROOT/third-party-modules"

echo "=========================================="
echo " Deploying Ignition Modules via API"
echo " Environment : $ENVIRONMENT"
echo " Gateway     : $GATEWAY_URL"
echo " Source      : $MODULES_SOURCE"
echo "=========================================="

# ─── Source folder check
if [ ! -d "$MODULES_SOURCE" ]; then
  echo "✗ third-party-modules folder not found"
  exit 1
fi

HAS_FILES=false
for f in "$MODULES_SOURCE"/*.modl "$MODULES_SOURCE"/*.jar; do
  [ -f "$f" ] && HAS_FILES=true && break
done
if [ "$HAS_FILES" = false ]; then
  echo "⚠ No .modl/.jar files found — skipping"
  exit 0
fi

# ─── Gateway health check
echo ""
echo "Verifying gateway health..."
HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
  --max-time 10 \
  "${GATEWAY_URL}/StatusPing" 2>/dev/null || echo "000")
if [ "$HTTP_STATUS" != "200" ]; then
  echo "✗ Gateway not responding (HTTP $HTTP_STATUS)"
  exit 1
fi
echo "✓ Gateway is healthy"

# =========================================================
# FETCH INSTALLED MODULES — once only
# =========================================================
echo ""
echo "Fetching installed modules list..."
INSTALLED_RESPONSE=$(curl -s -w "\n%{http_code}" \
  --max-time 30 \
  -X GET "${GATEWAY_URL}/data/api/v1/modules/healthy" \
  -H "X-Ignition-API-Token: $API_KEY" \
  -H "Accept: application/json")

INSTALLED_BODY=$(echo "$INSTALLED_RESPONSE" | head -n -1)
INSTALLED_CODE=$(echo "$INSTALLED_RESPONSE" | tail -n 1)

if [ "$INSTALLED_CODE" != "200" ]; then
  echo "⚠ Could not fetch installed modules (HTTP $INSTALLED_CODE) — will install all"
  INSTALLED_BODY=""
else
  TOTAL=$(echo "$INSTALLED_BODY" | grep -o '"total":[0-9]*' | cut -d':' -f2)
  echo "✓ Found $TOTAL installed modules on gateway"
fi

# =========================================================
# HELPER: check if module ID already installed
# =========================================================
is_module_installed() {
  local module_id="$1"
  [ -z "$INSTALLED_BODY" ] && return 1
  echo "$INSTALLED_BODY" | grep -q "\"id\":\"${module_id}\""
  return $?
}

# =========================================================
# HELPER: fast keyword match — no loop, no broken pipe
# Maps filename → keyword → grep installed list
# =========================================================
get_installed_id_by_name() {
  local filename="$1"
  [ -z "$INSTALLED_BODY" ] && echo "" && return

  local keyword=""
  case "$(echo "$filename" | tr '[:upper:]' '[:lower:]')" in
    *distributor*)  keyword="distributor"  ;;
    *engine*)       keyword="engine"       ;;
    *transmission*) keyword="transmission" ;;
    *apexcharts*)   keyword="apexcharts"   ;;
    *embr*)         keyword="embr"         ;;
    *charts*)       keyword="charts"       ;;
    *perspective*)  keyword="perspective"  ;;
    *vision*)       keyword="vision"       ;;
    *reporting*)    keyword="reporting"    ;;
    *alarm*)        keyword="alarm"        ;;
    *tag*)          keyword="tag"          ;;
    *opc*)          keyword="opc"          ;;
    *sql*)          keyword="sql"          ;;
    *sfc*)          keyword="sfc"          ;;
    *)
      keyword=$(echo "$filename" \
        | sed 's/-signed//g;s/\.modl//g;s/\.jar//g' \
        | tr '[:upper:]' '[:lower:]' \
        | tr '-' '.' \
        | cut -d'.' -f1)
      ;;
  esac

  # Single grep — fast, no loop, no broken pipe
  echo "$INSTALLED_BODY" \
    | grep -o "\"id\":\"[^\"]*${keyword}[^\"]*\"" 2>/dev/null \
    | head -1 \
    | cut -d'"' -f4
}

# =========================================================
# MAIN LOOP
# =========================================================
SUCCESS=0
SKIPPED=0
FAILED=0
FAILED_LIST=()

for modl_file in "$MODULES_SOURCE"/*.modl "$MODULES_SOURCE"/*.jar; do
  [ -f "$modl_file" ] || continue
  filename=$(basename "$modl_file")

  echo ""
  echo "------------------------------------------"
  echo " Module: $filename"
  echo "------------------------------------------"

  # =========================================================
  # PRE-CHECK — keyword match before upload
  # skips upload entirely if already installed
  # =========================================================
  PRECHECK_ID=$(get_installed_id_by_name "$filename")
  if [ -n "$PRECHECK_ID" ]; then
    echo "  ⏭ Already installed ($PRECHECK_ID) — skipping upload"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  # ─── STEP 1: Upload
  echo "  [1/4] Uploading..."
  UPLOAD_RESPONSE=$(curl -s -w "\n%{http_code}" \
    --max-time 60 \
    --connect-timeout 15 \
    -X POST "${GATEWAY_URL}/data/api/v1/modules/upload?fileName=${filename}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/octet-stream" \
    --data-binary "@${modl_file}")

  UPLOAD_BODY=$(echo "$UPLOAD_RESPONSE" | head -n -1)
  UPLOAD_CODE=$(echo "$UPLOAD_RESPONSE" | tail -n 1)

  if [ "$UPLOAD_CODE" != "200" ]; then
    echo "  ✗ Upload failed (HTTP $UPLOAD_CODE)"
    echo "  Response: $UPLOAD_BODY"
    FAILED=$((FAILED + 1))
    FAILED_LIST+=("$filename")
    continue
  fi
  echo "  ✓ Upload successful (HTTP $UPLOAD_CODE)"

  MODULE_ID=$(echo "$UPLOAD_BODY"        | grep -o '"moduleId":"[^"]*"'       | cut -d'"' -f4)
  CONTAINS_EULA=$(echo "$UPLOAD_BODY"    | grep -o '"containsEula":[^,}]*'    | cut -d':' -f2 | tr -d ' ')
  CONTAINS_CERT=$(echo "$UPLOAD_BODY"    | grep -o '"containsCert":[^,}]*'    | cut -d':' -f2 | tr -d ' ')
  LICENSE_ACCEPTED=$(echo "$UPLOAD_BODY" | grep -o '"licenseAccepted":[^,}]*' | cut -d':' -f2 | tr -d ' ')
  CERT_ACCEPTED=$(echo "$UPLOAD_BODY"    | grep -o '"certAccepted":[^,}]*'    | cut -d':' -f2 | tr -d ' ')

  if [ -z "$MODULE_ID" ]; then
    echo "  ✗ moduleId not found in upload response"
    FAILED=$((FAILED + 1))
    FAILED_LIST+=("$filename")
    continue
  fi

  echo "  Module ID       : $MODULE_ID"
  echo "  containsEula    : $CONTAINS_EULA"
  echo "  containsCert    : $CONTAINS_CERT"
  echo "  licenseAccepted : $LICENSE_ACCEPTED"
  echo "  certAccepted    : $CERT_ACCEPTED"

  # Double check after upload
  if is_module_installed "$MODULE_ID"; then
    echo "  ⏭ Already installed on gateway — skipping cert/eula/install"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi
  echo "  → Not yet installed, proceeding..."

  # ─── STEP 2: Certificate
  if [ "$CONTAINS_CERT" = "true" ] && [ "$CERT_ACCEPTED" != "true" ]; then
    echo "  [2/4] Accepting certificate..."
    CERT_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      --max-time 30 \
      -X POST "${GATEWAY_URL}/data/api/v1/modules/certificate?moduleId=${MODULE_ID}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -H "Content-Type: application/json" \
      -d '{"accepted": true}')
    if [ "$CERT_CODE" != "200" ]; then
      echo "  ✗ Certificate failed (HTTP $CERT_CODE)"
      FAILED=$((FAILED + 1))
      FAILED_LIST+=("$filename")
      continue
    fi
    echo "  ✓ Certificate accepted"
  else
    echo "  [2/4] Certificate — skipping"
  fi

  # ─── STEP 3: EULA
  if [ "$CONTAINS_EULA" = "true" ] && [ "$LICENSE_ACCEPTED" != "true" ]; then
    echo "  [3/4] Accepting EULA..."
    EULA_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
      --max-time 30 \
      -X POST "${GATEWAY_URL}/data/api/v1/modules/eula?moduleId=${MODULE_ID}" \
      -H "X-Ignition-API-Token: $API_KEY" \
      -H "Content-Type: application/json" \
      -d '{"accepted": true}')
    if [ "$EULA_CODE" != "200" ]; then
      echo "  ✗ EULA failed (HTTP $EULA_CODE)"
      FAILED=$((FAILED + 1))
      FAILED_LIST+=("$filename")
      continue
    fi
    echo "  ✓ EULA accepted"
  else
    echo "  [3/4] EULA — skipping"
  fi

  # ─── STEP 4: Install
  echo "  [4/4] Installing..."
  INSTALL_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    --max-time 60 \
    -X POST "${GATEWAY_URL}/data/api/v1/modules/install?moduleId=${MODULE_ID}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json")
  if [ "$INSTALL_CODE" != "200" ]; then
    echo "  ✗ Install failed (HTTP $INSTALL_CODE)"
    FAILED=$((FAILED + 1))
    FAILED_LIST+=("$filename")
    continue
  fi
  echo "  ✓ $filename installed!"
  SUCCESS=$((SUCCESS + 1))
  sleep 1
done

# =========================================================
# SUMMARY
# =========================================================
echo ""
echo "=========================================="
echo " Deployment Summary"
echo "=========================================="
echo " ✓ Installed : $SUCCESS"
echo " ⏭ Skipped  : $SKIPPED (already on gateway)"
echo " ✗ Failed    : $FAILED"

if [ ${#FAILED_LIST[@]} -gt 0 ]; then
  echo ""
  echo " Failed modules:"
  for f in "${FAILED_LIST[@]}"; do
    echo "   - $f"
  done
  echo " ⚠ Check logs above for error details"
  exit 1
fi

echo ""
echo " ✅ All modules processed successfully!"
echo " ⚠  No gateway restart needed!"
echo "=========================================="
exit 0
