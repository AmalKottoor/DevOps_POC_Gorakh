#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1

if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Missing required argument"
  echo "Usage: ./scripts/deploy-modules.sh <environment>"
  exit 1
fi

case "$ENVIRONMENT_INPUT" in
  local)            ENVIRONMENT="local";   ENV_VAR_PREFIX="LOCAL"   ;;
  dev|development)  ENVIRONMENT="dev";     ENV_VAR_PREFIX="DEV"     ;;
  staging)          ENVIRONMENT="staging"; ENV_VAR_PREFIX="STAGING" ;;
  prod|production)  ENVIRONMENT="prod";    ENV_VAR_PREFIX="PROD"    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT_INPUT"
    exit 1
    ;;
esac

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

if [ -z "$GATEWAY_URL" ]; then
  echo "✗ GATEWAY_URL not configured"
  exit 1
fi

if [ -z "$API_KEY" ]; then
  echo "✗ API_KEY not configured"
  exit 1
fi

MODULES_SOURCE="$PROJECT_ROOT/third-party-modules"

echo "=========================================="
echo "Deploying Modules via API"
echo "Environment: $ENVIRONMENT"
echo "Gateway:     $GATEWAY_URL"
echo "=========================================="

# ─── Check source folder
if [ ! -d "$MODULES_SOURCE" ]; then
  echo "✗ third-party-modules folder not found"
  exit 1
fi

HAS_FILES=false
for f in "$MODULES_SOURCE"/*.modl "$MODULES_SOURCE"/*.jar; do
  [ -f "$f" ] && HAS_FILES=true && break
done

if [ "$HAS_FILES" = false ]; then
  echo "⚠ No .modl/.jar files found, skipping"
  exit 0
fi

# ─── Gateway health check
echo ""
echo "Verifying gateway..."
if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "✗ Gateway not responding"
  exit 1
fi
echo "✓ Gateway is healthy"

# ─── Function: Install one module via API
install_module() {
  local modl_file="$1"
  local filename
  filename=$(basename "$modl_file")

  echo ""
  echo "------------------------------------------"
  echo "Installing: $filename"
  echo "------------------------------------------"

  # Step 1: Upload
  echo "  [1/4] Uploading..."
  UPLOAD_RESPONSE=$(curl -s -w "\n%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -F "fileName=${filename}" \
    -F "file=@${modl_file}" \
    -X POST "${GATEWAY_URL}/data/api/v1/modules/upload")

  UPLOAD_BODY=$(echo "$UPLOAD_RESPONSE" | head -n -1)
  UPLOAD_CODE=$(echo "$UPLOAD_RESPONSE" | tail -n 1)

  if [ "$UPLOAD_CODE" != "200" ]; then
    echo "  ✗ Upload failed (HTTP $UPLOAD_CODE)"
    echo "  Response: $UPLOAD_BODY"
    return 1
  fi
  echo "  ✓ Upload successful"
  echo "  Upload Response: $UPLOAD_BODY"

  # moduleId extract karo
  MODULE_ID=$(echo "$UPLOAD_BODY" | grep -o '"moduleId":"[^"]*"' | cut -d'"' -f4)
  echo "  Module ID: $MODULE_ID"

  if [ -z "$MODULE_ID" ]; then
    echo "  ✗ moduleId not found in upload response"
    return 1
  fi

  # Step 2: Accept Certificate
  echo "  [2/4] Accepting certificate..."
  CERT_RESPONSE=$(curl -s -w "\n%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    -d "{\"moduleId\": \"${MODULE_ID}\", \"accepted\": true}" \
    -X POST "${GATEWAY_URL}/data/api/v1/modules/certificate")

  CERT_BODY=$(echo "$CERT_RESPONSE" | head -n -1)
  CERT_CODE=$(echo "$CERT_RESPONSE" | tail -n 1)

  echo "  Certificate Response ($CERT_CODE): $CERT_BODY"

  if [ "$CERT_CODE" != "200" ]; then
    echo "  ✗ Certificate acceptance failed (HTTP $CERT_CODE)"
    return 1
  fi
  echo "  ✓ Certificate accepted"

  # Step 3: Accept EULA
  echo "  [3/4] Accepting EULA..."
  EULA_RESPONSE=$(curl -s -w "\n%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    -d "{\"moduleId\": \"${MODULE_ID}\", \"accepted\": true}" \
    -X POST "${GATEWAY_URL}/data/api/v1/modules/eula")

  EULA_BODY=$(echo "$EULA_RESPONSE" | head -n -1)
  EULA_CODE=$(echo "$EULA_RESPONSE" | tail -n 1)

  echo "  EULA Response ($EULA_CODE): $EULA_BODY"

  if [ "$EULA_CODE" != "200" ]; then
    echo "  ✗ EULA acceptance failed (HTTP $EULA_CODE)"
    return 1
  fi
  echo "  ✓ EULA accepted"

  # Step 4: Install
  echo "  [4/4] Installing..."
  INSTALL_RESPONSE=$(curl -s -w "\n%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    -d "{\"moduleId\": \"${MODULE_ID}\"}" \
    -X POST "${GATEWAY_URL}/data/api/v1/modules/install")

  INSTALL_BODY=$(echo "$INSTALL_RESPONSE" | head -n -1)
  INSTALL_CODE=$(echo "$INSTALL_RESPONSE" | tail -n 1)

  echo "  Install Response ($INSTALL_CODE): $INSTALL_BODY"

  if [ "$INSTALL_CODE" != "200" ]; then
    echo "  ✗ Install failed (HTTP $INSTALL_CODE)"
    return 1
  fi
  echo "  ✓ $filename installed successfully!"
}

# ─── Loop through all modules
SUCCESS=0
FAILED=0

for modl_file in "$MODULES_SOURCE"/*.modl "$MODULES_SOURCE"/*.jar; do
  [ -f "$modl_file" ] || continue
  if install_module "$modl_file"; then
    SUCCESS=$((SUCCESS + 1))
  else
    FAILED=$((FAILED + 1))
  fi
  sleep 2
done

echo ""
echo "=========================================="
echo "✓ Module deployment complete!"
echo "  Installed: $SUCCESS"
echo "  Failed:    $FAILED"
echo "  ⚠ No gateway restart needed!"
echo "=========================================="

if [ "$FAILED" -gt 0 ]; then
  exit 1
fi
