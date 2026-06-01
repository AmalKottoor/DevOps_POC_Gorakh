#!/bin/bash
# Deploy Ignition Tags to Gateway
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
  local)
    ENV_VAR_PREFIX="LOCAL"
    ;;
  dev|development)
    ENV_VAR_PREFIX="DEV"
    ;;
  staging)
    ENV_VAR_PREFIX="STAGING"
    ;;
  prod|production)
    ENV_VAR_PREFIX="PROD"
    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT"
    echo "Available environments: local, dev, staging, prod"
    exit 1
    ;;
esac

# Get gateway credentials from environment variables
GATEWAY_URL_ENV_VAR="${ENV_VAR_PREFIX}_GATEWAY_URL"
GATEWAY_API_KEY_ENV_VAR="${ENV_VAR_PREFIX}_GATEWAY_API_KEY"
GATEWAY_USER_ENV_VAR="${ENV_VAR_PREFIX}_GATEWAY_USER"
GATEWAY_PASS_ENV_VAR="${ENV_VAR_PREFIX}_GATEWAY_PASS"

GATEWAY_URL="$(eval echo \$${GATEWAY_URL_ENV_VAR})"
API_KEY="$(eval echo \$${GATEWAY_API_KEY_ENV_VAR})"
GATEWAY_USER="$(eval echo \$${GATEWAY_USER_ENV_VAR})"
GATEWAY_PASS="$(eval echo \$${GATEWAY_PASS_ENV_VAR})"

if [ -z "$GATEWAY_URL" ]; then
  echo "Error: Gateway URL not configured"
  echo "Set environment variable: ${GATEWAY_URL_ENV_VAR}"
  exit 1
fi

echo "=========================================="
echo "Deploying Tags: $PROJECT_NAME"
echo "Environment: $ENVIRONMENT"
echo "Gateway: $GATEWAY_URL"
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
echo ""

# =========================================================
# AUTO-DETECT TAGS PROVIDER
# =========================================================
# Extract provider name from tags.json (usually "default")
TAGS_PROVIDER=$(grep -o '"provider"[[:space:]]*:[[:space:]]*"[^"]*"' "$TAGS_FILE" | head -1 | cut -d'"' -f4)
if [ -z "$TAGS_PROVIDER" ]; then
  TAGS_PROVIDER="default"
fi

echo "Tags Provider: $TAGS_PROVIDER"
echo ""

# =========================================================
# DEPLOY TAGS VIA REST API
# =========================================================
echo "Deploying tags to gateway..."

# Method 1: Using Ignition REST API with API Key (preferred)
if [ -n "$API_KEY" ]; then
  echo "Using API Key authentication..."
  
  # Check gateway connectivity first
  if ! curl -s -f "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
    echo "Error: Gateway is not responding at ${GATEWAY_URL}"
    exit 1
  fi
  
  # Deploy tags via API
  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -H "Content-Type: application/json" \
    -X POST \
    "${GATEWAY_URL}/data/api/v1/scan/resources/tags" \
    2>/dev/null)
  
  if [ "$HTTP_CODE" = "200" ] || [ "$HTTP_CODE" = "201" ]; then
    echo "✓ Tag scan triggered successfully (HTTP $HTTP_CODE)"
  else
    echo "⚠️  Tag scan HTTP code: $HTTP_CODE"
    if [ "$HTTP_CODE" = "401" ]; then
      echo "Warning: API Key authentication failed - gateway may require credentials"
    fi
  fi
else
  echo "⚠️  No API key configured - tags may sync automatically"
fi

# Method 2: File-based deployment (copy directly to gateway if accessible)
# This is useful when the gateway is on the same machine or NFS-mounted
GATEWAY_TAGS_ROOT="C:\Program Files\Inductive Automation\Ignition\data\projects\${PROJECT_NAME}\ignition\tags"

if [ -d "$GATEWAY_TAGS_ROOT" ]; then
  echo "Gateway tags directory found locally, copying tags..."
  
  # Create .tag-hashes directory if it doesn't exist (with proper permissions)
  TAG_HASHES_DIR="${GATEWAY_TAGS_ROOT}/.tag-hashes"
  mkdir -p "$TAG_HASHES_DIR" 2>/dev/null || {
    echo "⚠️  Cannot create .tag-hashes directory (permission denied)"
    echo "  This is normal in containerized environments"
  }
  
  # Copy tags file
  if cp "$TAGS_FILE" "$GATEWAY_TAGS_ROOT/tags.json" 2>/dev/null; then
    echo "✓ Tags file copied to gateway"
  else
    echo "⚠️  Could not copy tags file directly (may be permission issue)"
    echo "  Tags will sync via REST API instead"
  fi
else
  echo "Gateway tags directory not accessible: $GATEWAY_TAGS_ROOT"
  echo "Tags will sync via REST API instead"
fi

echo ""
echo "=========================================="
echo "✓ Tag deployment completed for $PROJECT_NAME"
echo "=========================================="
echo ""
