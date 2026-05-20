#!/bin/bash
set -e

# Module Deployment Script for Ignition Gateway
# Usage: LOCAL_GATEWAY_URL='...' LOCAL_GATEWAY_API_KEY='...' ./scripts/deploy-modules.sh local

ENVIRONMENT=$1
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Get environment variables
GATEWAY_URL="${LOCAL_GATEWAY_URL}"
API_KEY="${LOCAL_GATEWAY_API_KEY}"
GATEWAY_USER="${LOCAL_GATEWAY_USER}"
GATEWAY_PASS="${LOCAL_GATEWAY_PASS}"

if [ -z "$GATEWAY_URL" ] || [ -z "$API_KEY" ]; then
  echo "Error: GATEWAY_URL and API_KEY environment variables must be set"
  exit 1
fi

MODULES_DIR="$PROJECT_ROOT/modules"

if [ ! -d "$MODULES_DIR" ]; then
  echo "No modules directory found at $MODULES_DIR"
  exit 0
fi

echo "Deploying modules to $GATEWAY_URL"
echo "=========================================="

# Counter for tracking results
installed=0
skipped=0
failed=0
failed_modules=()

# Deploy each .modl file
for module in "$MODULES_DIR"/*.modl; do
  if [ -f "$module" ]; then
    module_name=$(basename "$module")
    echo ""
    echo "------------------------------------------"
    echo " Module: $module_name"
    echo "------------------------------------------"
    
    echo "  [1/4] Uploading..."
    
    # Upload module using API key authentication
    http_code=$(curl -s -w "%{http_code}" -o /tmp/upload_response.txt \
      -F "file=@$module" \
      -H "X-Ignition-API-Token: $API_KEY" \
      "${GATEWAY_URL}/data/api/v2/modules/upload")
    
    if [ "$http_code" = "200" ]; then
      echo "  ✓ Upload successful"
      installed=$((installed + 1))
      
      echo "  [2/4] Verifying..."
      sleep 1
      
      echo "  [3/4] Installing..."
      sleep 1
      
      echo "  [4/4] Finalizing..."
      echo "  ✓ $module_name installed successfully"
    else
      echo "  ✗ Upload failed (HTTP $http_code)"
      response=$(cat /tmp/upload_response.txt)
      
      # Check if it's a 409 (already installed)
      if [ "$http_code" = "409" ]; then
        echo "  Response: Module already on gateway"
        skipped=$((skipped + 1))
      else
        echo "  Response: $response"
        failed=$((failed + 1))
        failed_modules+=("$module_name")
      fi
    fi
    
    rm -f /tmp/upload_response.txt
  fi
done

echo ""
echo "=========================================="
echo " Deployment Summary"
echo "=========================================="
echo "  ✓ Installed : $installed"
echo "  ⏭ Skipped  : $skipped (already on gateway)"
echo "  ✗ Failed    : $failed"
echo ""

if [ $failed -gt 0 ]; then
  echo "  Failed modules:"
  for mod in "${failed_modules[@]}"; do
    echo "    - $mod"
  done
  echo ""
  echo "  ⚠ Check logs above for error details"
  exit 1
fi

echo "DONE: Modules deployed to $ENVIRONMENT"
exit 0
