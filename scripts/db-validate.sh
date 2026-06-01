#!/bin/bash
set -e

# Database Validation Script
# Checks database state before running migrations
# Usage: ./scripts/db-validate.sh <environment>
# Example: ./scripts/db-validate.sh local

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1

if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Environment not specified"
  echo "Usage: ./scripts/db-validate.sh <environment>"
  exit 1
fi

case "$ENVIRONMENT_INPUT" in
  dev|development)
    ENVIRONMENT="dev"
    ENV_VAR_PREFIX="DEV"
    ;;
  staging)
    ENVIRONMENT="staging"
    ENV_VAR_PREFIX="STAGING"
    ;;
  prod|production)
    ENVIRONMENT="prod"
    ENV_VAR_PREFIX="PROD"
    ;;
  local)
    ENVIRONMENT="local"
    ENV_VAR_PREFIX="LOCAL"
    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT_INPUT"
    echo "Available environments: local, dev, staging, prod"
    exit 1
    ;;
esac

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Configuration file not found: $CONFIG_FILE"
  exit 1
fi

# Check for environment-specific DB_URL variable (CI/CD)
ENV_VAR_NAME="${ENV_VAR_PREFIX}_DB_URL"
DB_URL_FROM_ENV="$(eval echo \$${ENV_VAR_NAME})"

if [ -n "$DB_URL_FROM_ENV" ]; then
  DB_URL="$DB_URL_FROM_ENV"
  DB_NAME=$(echo "$DB_URL" | sed -n 's#.*/\([^?]*\).*#\1#p')
else
  # Fall back to parsing config file
  DB_HOST=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "host:" | head -1 | awk '{print $2}')
  DB_PORT=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "port:" | head -1 | awk '{print $2}')
  DB_NAME=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "name:" | head -1 | awk '{print $2}')
  DB_USER=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "username:" | head -1 | awk '{print $2}')
  DB_PASS=$(grep -A 5 "^database:" "$CONFIG_FILE" | grep "password:" | head -1 | awk '{print $2}')

  if [ -z "$DB_PASS" ] && [ -f "$PROJECT_ROOT/secrets/postgres_password.txt" ]; then
    DB_PASS=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/postgres_password.txt")
  fi

  DB_URL="postgres://${DB_USER}:${DB_PASS}@${DB_HOST}:${DB_PORT}/${DB_NAME}?sslmode=disable"
fi

echo "=========================================="
echo "Database Validation - $ENVIRONMENT"
echo "=========================================="
echo "Database: $DB_NAME"
echo ""

# Export for psql
export PGPASSWORD="${DB_PASS}"
DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-5432}"
DB_USER="${DB_USER:-postgres}"

# Test connection
echo "Testing database connection..."
if ! psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -c "SELECT 1" > /dev/null 2>&1; then
  echo "❌ ERROR: Cannot connect to database"
  exit 1
fi
echo "✓ Database connection successful"

# Check if schema exists
echo ""
echo "Checking schema state..."
SCHEMA_EXISTS=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -t -c \
  "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = 'app'")
SCHEMA_EXISTS=$(echo "$SCHEMA_EXISTS" | tr -d ' ')

if [ "$SCHEMA_EXISTS" -eq 0 ]; then
  echo "⚠️  Schema 'app' does not exist (first run)"
  EXIT_CODE=0
else
  echo "✓ Schema 'app' exists"
  
  # Check for problematic triggers that might cause re-run failures
  echo ""
  echo "Checking existing triggers..."
  TRIGGER_EXISTS=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -t -c \
    "SELECT COUNT(*) FROM pg_trigger WHERE tgname = 'update_equipment_updated_at'")
  TRIGGER_EXISTS=$(echo "$TRIGGER_EXISTS" | tr -d ' ')
  
  if [ "$TRIGGER_EXISTS" -gt 0 ]; then
    echo "⚠️  Found existing trigger 'update_equipment_updated_at'"
    echo "   This is safe - migrations will skip re-creation"
  fi
fi

echo ""
echo "=========================================="
echo "✓ Database validation completed"
echo "=========================================="
