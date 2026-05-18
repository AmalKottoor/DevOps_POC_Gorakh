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
  linux)   #  your branch support
    ENVIRONMENT="linux"
    ENV_VAR_PREFIX="LINUX"
    DEFAULT_BRANCH="linux"
    ;;
  *)
    echo "Unknown environment: $ENVIRONMENT_INPUT"
    exit 1
    ;;
esac

GIT_BRANCH="${USER_BRANCH:-$DEFAULT_BRANCH}"

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "Config not found: $CONFIG_FILE"
  exit 1
fi

# ------------------------------------------
# Load config
# ------------------------------------------
DEPLOY_ROOT=$(grep "^deploy_root:" "$CONFIG_FILE" | awk '{print $2}' | tr -d '"')
GATEWAY_URL=$(grep "url:" "$CONFIG_FILE" | head -1 | awk '{print $2}')
API_KEY=$(grep "api_key:" "$CONFIG_FILE" | head -1 | awk '{print $2}')

DEPLOY_TARGET="${DEPLOY_ROOT:-$PROJECT_ROOT}"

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

  echo "Cloning repo..."
  git clone --quiet "$PROJECT_SOURCE" "$TEMP_DIR"

  echo "Checking out branch: $GIT_BRANCH"
  cd "$TEMP_DIR"
  git checkout "$GIT_BRANCH"
  cd - > /dev/null

  SOURCE_DIR="$TEMP_DIR"
  PROJECT_NAME=$(basename "$PROJECT_SOURCE" .git)

elif [ "$IS_ZIP" = true ]; then
  TEMP_DIR=$(mktemp -d)
  unzip -q "$PROJECT_SOURCE" -d "$TEMP_DIR"

  SOURCE_DIR="$TEMP_DIR"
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
echo "==========================================="

rm -rf "$DEPLOY_DIR"
mkdir -p "$(dirname "$DEPLOY_DIR")"

cp -r "$SOURCE_DIR" "$DEPLOY_DIR"

[ -n "$TEMP_DIR" ] && rm -rf "$TEMP_DIR"

# ------------------------------------------
# Gateway check
# ------------------------------------------
echo "Checking gateway..."

if ! curl -sf "${GATEWAY_URL}/StatusPing" > /dev/null; then
  echo "Gateway not reachable"
  exit 1
fi

echo "Gateway OK"

# ------------------------------------------
# Trigger scans
# ------------------------------------------
if [ -n "$API_KEY" ]; then
  curl -s -o /dev/null -w "Config Scan: %{http_code}\n" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/config"

  curl -s -o /dev/null -w "Project Scan: %{http_code}\n" \
    -H "X-Ignition-API-Token: $API_KEY" \
    -X POST "${GATEWAY_URL}/data/api/v1/scan/projects"
fi

echo ""
echo "✅ Deployment Successful"
echo "Project: $PROJECT_NAME"
echo "Branch: $GIT_BRANCH"
echo "Location: $DEPLOY_DIR"
echo ""
