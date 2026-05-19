#!/bin/bash
set -e

# Usage:
# ./deploy-project.sh <environment> <source> [branch(optional)]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

ENVIRONMENT_INPUT=$1
PROJECT_SOURCE=$2
USER_BRANCH=$3

if [ -z "$ENVIRONMENT_INPUT" ] || [ -z "$PROJECT_SOURCE" ]; then
  echo "Error: Missing required arguments"
  echo "Usage: ./deploy-project.sh <environment> <source> [branch]"
  exit 1
fi

# ------------------------------------------
# Environment Mapping
# ------------------------------------------
case "$ENVIRONMENT_INPUT" in
  local)
    ENVIRONMENT="local"
    ENV_VAR_PREFIX="LOCAL"
    DEFAULT_BRANCH="local"
    ;;
  dev|development)
    ENVIRONMENT="dev"
    ENV_VAR_PREFIX="DEV"
    DEFAULT_BRANCH="develop"
    ;;
  staging)
    ENVIRONMENT="staging"
    ENV_VAR_PREFIX="STAGING"
    DEFAULT_BRANCH="staging"
    ;;
  prod|production)
    ENVIRONMENT="prod"
    ENV_VAR_PREFIX="PROD"
    DEFAULT_BRANCH="main"
    ;;
  linux)
    ENVIRONMENT="linux"
    ENV_VAR_PREFIX="LINUX"
    DEFAULT_BRANCH="linux"
    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT_INPUT"
    echo "Available environments: local, dev, staging, prod, linux"
    exit 1
    ;;
esac

GIT_BRANCH="${USER_BRANCH:-$DEFAULT_BRANCH}"

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Config file not found: $CONFIG_FILE"
  exit 1
fi

# ------------------------------------------
# Load config
# ------------------------------------------
DEPLOY_ROOT=$(grep "^deploy_root:" "$CONFIG_FILE" | awk '{print $2}' | tr -d '"')
GATEWAY_URL_FROM_CONFIG=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY_FROM_CONFIG=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

# Check environment variables first, fall back to config
GATEWAY_URL_ENV_VAR="${ENV_VAR_PREFIX}_GATEWAY_URL"
GATEWAY_API_KEY_ENV_VAR="${ENV_VAR_PREFIX}_GATEWAY_API_KEY"

GATEWAY_URL="$(eval echo \$${GATEWAY_URL_ENV_VAR})"
API_KEY="$(eval echo \$${GATEWAY_API_KEY_ENV_VAR})"

if [ -z "$GATEWAY_URL" ]; then
  GATEWAY_URL="$GATEWAY_URL_FROM_CONFIG"
fi
if [ -z "$API_KEY" ]; then
  API_KEY="$API_KEY_FROM_CONFIG"
fi

if [ -z "$GATEWAY_URL" ]; then
  echo "Error: Gateway URL not set in config or environment variable $GATEWAY_URL_ENV_VAR"
  exit 1
fi

DEPLOY_TARGET="${DEPLOY_ROOT:-$PROJECT_ROOT}"

# ------------------------------------------
# Gateway health check (early validation)
# ------------------------------------------
echo "Checking gateway health..."
if ! curl -sf "${GATEWAY_URL}/StatusPing" > /dev/null 2>&1; then
  echo "Error: Gateway is not reachable at ${GATEWAY_URL}"
  exit 1
fi
echo "✓ Gateway is healthy"
echo ""

# ------------------------------------------
# Detect source
# ------------------------------------------
IS_GIT=false
IS_ZIP=false

if [[ "$PROJECT_SOURCE" == *.git ]]; then
  IS_GIT=true
elif [[ "$PROJECT_SOURCE" == *.zip ]]; then
  IS_ZIP=true
fi

TEMP_DIR=""
# ------------------------------------------
# Source handling
# ------------------------------------------
if [ "$IS_GIT" = true ]; then
  TEMP_DIR=$(mktemp -d)
  trap "rm -rf $TEMP_DIR" EXIT

  echo "Cloning repository..."
  git clone --quiet "$PROJECT_SOURCE" "$TEMP_DIR" || {
    echo "Error: Failed to clone repository: $PROJECT_SOURCE"
    exit 1
  }

  echo "Checking out branch: $GIT_BRANCH"
  cd "$TEMP_DIR"
  if ! git checkout "$GIT_BRANCH" 2>/dev/null; then
    echo "Error: Branch '$GIT_BRANCH' not found in repository"
    cd - > /dev/null
    exit 1
  fi
  cd - > /dev/null

  SOURCE_DIR="$TEMP_DIR"
  PROJECT_NAME=$(basename "$PROJECT_SOURCE" .git)

elif [ "$IS_ZIP" = true ]; then
  TEMP_DIR=$(mktemp -d)
  trap "rm -rf $TEMP_DIR" EXIT

  echo "Extracting ZIP file..."
  if ! unzip -q "$PROJECT_SOURCE" -d "$TEMP_DIR"; then
    echo "Error: Failed to extract ZIP file: $PROJECT_SOURCE"
    exit 1
  fi

  # Handle ZIP files that may have a root folder
  if [ $(ls -1 "$TEMP_DIR" | wc -l) -eq 1 ] && [ -d "$TEMP_DIR"/* ]; then
    SOURCE_DIR="$TEMP_DIR"/*
  else
    SOURCE_DIR="$TEMP_DIR"
  fi

  PROJECT_NAME=$(basename "$PROJECT_SOURCE" .zip)

else
  SOURCE_DIR="$PROJECT_SOURCE"
  PROJECT_NAME=$(basename "$PROJECT_SOURCE")
fi

DEPLOY_DIR="$DEPLOY_TARGET/$PROJECT_NAME"

# ------------------------------------------
# Deploy
# ------------------------------------------
echo "==========================================="
echo "Project: $PROJECT_NAME"
echo "Environment: $ENVIRONMENT"
echo "Branch: $GIT_BRANCH"
echo "Deploy Target: $DEPLOY_DIR"
echo "==========================================="
echo ""

echo "Deploying project..."
rm -rf "$DEPLOY_DIR"
mkdir -p "$(dirname "$DEPLOY_DIR")"

if ! cp -r "$SOURCE_DIR" "$DEPLOY_DIR"; then
  echo "Error: Failed to copy project files"
  exit 1
fi

echo "✓ Project deployed"
echo ""

# Cleanup temp directory
[ -n "$TEMP_DIR" ] && rm -rf "$TEMP_DIR"

# ------------------------------------------
# Trigger scans
# ------------------------------------------
if [ -n "$API_KEY" ]; then
  echo "Triggering gateway scans..."
  
  SCAN_HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/config")
  echo "  Config Scan: HTTP $SCAN_HTTP_CODE"

  SCAN_HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/projects")
  echo "  Project Scan: HTTP $SCAN_HTTP_CODE"
else
  echo "⚠ No API key configured, skipping gateway scans"
fi

echo ""
echo "=========================================="
echo "✅ Deployment Successful"
echo "=========================================="
echo "Project: $PROJECT_NAME"
echo "Environment: $ENVIRONMENT"
echo "Branch: $GIT_BRANCH"
echo "Location: $DEPLOY_DIR"
echo ""
