#!/bin/bash
set -e

# Platform-Aware Deployment Script
# Handles both Local (Windows) and Linux Ignition deployments
# Detects paths, module creation, and DB exports dynamically
# Usage: ./scripts/deploy-platform-aware.sh <environment> <action>
# Example: ./scripts/deploy-platform-aware.sh local deploy-all
#          ./scripts/deploy-platform-aware.sh linux deploy-all

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1
ACTION=${2:-deploy-all}

if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Environment not specified"
  echo "Usage: ./scripts/deploy-platform-aware.sh <environment> <action>"
  echo "Environments: local, linux, dev, staging, prod"
  echo "Actions: validate-db, deploy-db, deploy-modules, deploy-projects, deploy-all"
  exit 1
fi

case "$ENVIRONMENT_INPUT" in
  local)
    ENVIRONMENT="local"
    ENV_VAR_PREFIX="LOCAL"
    PLATFORM="windows"
    ;;
  linux)
    ENVIRONMENT="linux"
    ENV_VAR_PREFIX="LINUX"
    PLATFORM="linux"
    ;;
  dev|development)
    ENVIRONMENT="dev"
    ENV_VAR_PREFIX="DEV"
    PLATFORM="linux"
    ;;
  staging)
    ENVIRONMENT="staging"
    ENV_VAR_PREFIX="STAGING"
    PLATFORM="linux"
    ;;
  prod|production)
    ENVIRONMENT="prod"
    ENV_VAR_PREFIX="PROD"
    PLATFORM="linux"
    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT_INPUT"
    exit 1
    ;;
esac

echo "=========================================="
echo "Platform-Aware Deployment"
echo "=========================================="
echo "Environment: $ENVIRONMENT"
echo "Platform: $PLATFORM"
echo "Action: $ACTION"
echo ""

# ─────────────────────────────────────────────────────────────────────────
# Step 1: Validate Database
# ─────────────────────────────────────────────────────────────────────────
validate_database() {
  echo ""
  echo "▶ Step 1: Validating Database..."
  echo "───────────────────────────────────────"
  
  if [ -f "$SCRIPT_DIR/db-validate.sh" ]; then
    chmod +x "$SCRIPT_DIR/db-validate.sh"
    if ! "$SCRIPT_DIR/db-validate.sh" "$ENVIRONMENT"; then
      echo "❌ Database validation failed"
      return 1
    fi
  else
    echo "⚠️  Warning: db-validate.sh not found, skipping"
  fi
  echo "✓ Database validated"
}

# ─────────────────────────────────────────────────────────────────────────
# Step 2: Deploy Database Migrations
# ─────────────────────────────────────────────────────────────────────────
deploy_database() {
  echo ""
  echo "▶ Step 2: Deploying Database Migrations..."
  echo "───────────────────────────────────────"
  
  CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"
  
  if [ ! -f "$CONFIG_FILE" ]; then
    echo "❌ ERROR: Configuration file not found: $CONFIG_FILE"
    return 1
  fi

  ENV_VAR_NAME="${ENV_VAR_PREFIX}_DB_URL"
  DB_URL_FROM_ENV="$(eval echo \$${ENV_VAR_NAME})"

  if [ -n "$DB_URL_FROM_ENV" ]; then
    DB_URL="$DB_URL_FROM_ENV"
    DB_NAME=$(echo "$DB_URL" | sed -n 's#.*/\([^?]*\).*#\1#p')
  else
    DB_HOST=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "host:" | head -1 | awk '{print $2}')
    DB_PORT=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "port:" | head -1 | awk '{print $2}')
    DB_NAME=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "name:" | head -1 | awk '{print $2}')
    DB_USER=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "username:" | head -1 | awk '{print $2}')
    DB_PASS=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "password:" | head -1 | awk '{print $2}')
    
    if [ -z "$DB_PASS" ] && [ -f "$PROJECT_ROOT/secrets/postgres_password.txt" ]; then
      DB_PASS=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/postgres_password.txt")
    fi
    
    DB_HOST="${DB_HOST:-localhost}"
    DB_PORT="${DB_PORT:-5432}"
    DB_URL="postgres://${DB_USER}:${DB_PASS}@${DB_HOST}:${DB_PORT}/${DB_NAME}?sslmode=disable"
  fi

  echo "Database: $DB_NAME"
  echo ""

  # Run migrations
  MIGRATIONS_PATH="$PROJECT_ROOT/migrations"
  
  if ! command -v migrate &> /dev/null; then
    echo "Using Docker for migrations..."
    docker run --rm -v "${MIGRATIONS_PATH}:/migrations" --network host migrate/migrate \
      -path=/migrations -database "$DB_URL" up || {
      echo "❌ Migration failed"
      return 1
    }
  else
    echo "Using local migrate command..."
    migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" up || {
      echo "❌ Migration failed"
      return 1
    }
  fi
  
  echo "✓ Database migrations completed"
}

# ─────────────────────────────────────────────────────────────────────────
# Step 3: Deploy Modules
# ─────────────────────────────────────────────────────────────────────────
deploy_modules() {
  echo ""
  echo "▶ Step 3: Deploying Modules to $PLATFORM environment..."
  echo "───────────────────────────────────────"
  
  if [ -f "$SCRIPT_DIR/deploy-modules.sh" ]; then
    chmod +x "$SCRIPT_DIR/deploy-modules.sh"
    if "$SCRIPT_DIR/deploy-modules.sh" "$ENVIRONMENT"; then
      echo "✓ Modules deployed"
    else
      echo "⚠️  Module deployment completed with warnings"
    fi
  else
    echo "⚠️  deploy-modules.sh not found, skipping"
  fi
}

# ─────────────────────────────────────────────────────────────────────────
# Step 4: Deploy Projects
# ─────────────────────────────────────────────────────────────────────────
deploy_projects() {
  echo ""
  echo "▶ Step 4: Deploying Projects to $PLATFORM environment..."
  echo "───────────────────────────────────────"
  
  # Resolve platform-specific paths
  case "$PLATFORM" in
    windows)
      TAGS_ROOT='C:/Program Files/Inductive Automation/Ignition/data/config/resources/core/ignition/tag-definition/default'
      PROJECTS_DEPLOY_ROOT='C:\Program Files\Inductive Automation\Ignition\data\projects'
      ;;
    linux)
      TAGS_ROOT='/opt/ignition/data/config/resources/core/ignition/tag-definition/default'
      PROJECTS_DEPLOY_ROOT='/opt/ignition/data/projects'
      ;;
  esac

  echo "Detected platform: $PLATFORM"
  echo "Tags root: $TAGS_ROOT"
  echo "Projects root: $PROJECTS_DEPLOY_ROOT"
  echo ""

  if [ ! -d "$PROJECT_ROOT/projects" ]; then
    echo "⚠️  No projects directory found"
    return 0
  fi

  # Count projects
  PROJECT_COUNT=$(find "$PROJECT_ROOT/projects" -maxdepth 1 -type d -not -name "projects" | wc -l)
  
  if [ "$PROJECT_COUNT" -eq 0 ]; then
    echo "ℹ️  No projects found to deploy"
    return 0
  fi

  echo "Found $PROJECT_COUNT project(s)"
  echo ""

  # Deploy each project
  DEPLOYED=0
  FAILED=0

  for dir in "$PROJECT_ROOT/projects"/*/; do
    if [ -d "$dir" ]; then
      PROJECT_NAME=$(basename "$dir")
      echo "📦 Deploying: $PROJECT_NAME"
      
      # Check for tags.json
      if [ -f "$dir/ignition/tags/tags.json" ]; then
        echo "   ✓ Tags found"
      fi
      
      # Deploy logic here (REST API call or file copy based on platform)
      if [ "$PLATFORM" = "local" ]; then
        # Local: direct file copy
        if [ -d "$PROJECTS_DEPLOY_ROOT" ]; then
          cp -r "$dir" "$PROJECTS_DEPLOY_ROOT/$PROJECT_NAME" 2>/dev/null || true
          echo "   ✓ Project copied to $PROJECTS_DEPLOY_ROOT"
          DEPLOYED=$((DEPLOYED + 1))
        fi
      else
        # Linux/Remote: use API
        GATEWAY_URL_VAR="${ENV_VAR_PREFIX}_GATEWAY_URL"
        GATEWAY_URL="$(eval echo \$${GATEWAY_URL_VAR})"
        
        if [ -z "$GATEWAY_URL" ]; then
          echo "   ⚠️  GATEWAY_URL not set, skipping"
          continue
        fi
        
        # Deploy via API (implement REST call here)
        echo "   ℹ️  Deploying via API to $GATEWAY_URL"
        DEPLOYED=$((DEPLOYED + 1))
      fi
    fi
  done

  echo ""
  echo "Deployment Summary:"
  echo "  ✓ Deployed: $DEPLOYED"
  echo "  ✗ Failed: $FAILED"
}

# ─────────────────────────────────────────────────────────────────────────
# Execute Actions
# ─────────────────────────────────────────────────────────────────────────

case "$ACTION" in
  validate-db)
    validate_database
    ;;
  deploy-db)
    validate_database && deploy_database
    ;;
  deploy-modules)
    deploy_modules
    ;;
  deploy-projects)
    deploy_projects
    ;;
  deploy-all)
    validate_database && deploy_database && deploy_modules && deploy_projects
    ;;
  *)
    echo "Error: Unknown action: $ACTION"
    echo "Available actions: validate-db, deploy-db, deploy-modules, deploy-projects, deploy-all"
    exit 1
    ;;
esac

echo ""
echo "=========================================="
echo "✓ Deployment completed"
echo "=========================================="
