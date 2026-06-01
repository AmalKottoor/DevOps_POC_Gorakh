#!/bin/bash
set -e

# Database Validation Script
# Checks database state before running migrations on both Local (Windows) and Linux
# Usage: ./scripts/db-validate.sh <environment>
# Example: ./scripts/db-validate.sh local

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1

if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Environment not specified"
  echo "Usage: ./scripts/db-validate.sh <environment>"
  echo "Available environments: local, dev, staging, prod"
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
    exit 1
    ;;
esac

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Configuration file not found: $CONFIG_FILE"
  exit 1
fi

# Check for environment-specific DB_URL variable (CI/CD - prefer this)
ENV_VAR_NAME="${ENV_VAR_PREFIX}_DB_URL"
DB_URL_FROM_ENV="$(eval echo \$${ENV_VAR_NAME})"

if [ -n "$DB_URL_FROM_ENV" ]; then
  # Use environment variable if set (preferred in CI/CD)
  DB_URL="$DB_URL_FROM_ENV"
  DB_NAME=$(echo "$DB_URL" | sed -n 's#.*/\([^?]*\).*#\1#p')
  # Extract credentials from URL
  DB_USER=$(echo "$DB_URL" | sed -n 's#postgres://\([^:]*\):.*#\1#p')
  DB_PASS=$(echo "$DB_URL" | sed -n 's#postgres://[^:]*:\([^@]*\)@.*#\1#p')
  DB_HOST=$(echo "$DB_URL" | sed -n 's#postgres://[^@]*@\([^:]*\):.*#\1#p')
  DB_PORT=$(echo "$DB_URL" | sed -n 's#.*:\([0-9]*\)/.*#\1#p')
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
fi

# Set defaults
DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-5432}"
DB_USER="${DB_USER:-postgres}"

echo "=========================================="
echo "Database Validation - $ENVIRONMENT"
echo "=========================================="
echo "Host: $DB_HOST:$DB_PORT"
echo "Database: $DB_NAME"
echo "User: $DB_USER"
echo ""

# Export for psql
export PGPASSWORD="${DB_PASS}"

# Test connection
echo "Testing database connection..."
if ! psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -c "SELECT 1;" > /dev/null 2>&1; then
  echo "❌ ERROR: Cannot connect to database"
  echo "  Host: $DB_HOST:$DB_PORT"
  echo "  Database: $DB_NAME"
  echo "  User: $DB_USER"
  exit 1
fi
echo "✓ Database connection successful"

# Check if app schema exists
echo ""
echo "Checking schema state..."
SCHEMA_EXISTS=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -t -c \
  "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = 'app';" 2>/dev/null || echo "0")
SCHEMA_EXISTS=$(echo "$SCHEMA_EXISTS" | tr -d ' ')

if [ "$SCHEMA_EXISTS" -eq 0 ]; then
  echo "ℹ️  Schema 'app' does not exist (fresh database)"
else
  echo "✓ Schema 'app' exists"
  
  # Check equipment table
  echo ""
  echo "Checking tables..."
  EQUIPMENT_TABLE=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -t -c \
    "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='app' AND table_name='equipment';" 2>/dev/null || echo "0")
  EQUIPMENT_TABLE=$(echo "$EQUIPMENT_TABLE" | tr -d ' ')
  
  if [ "$EQUIPMENT_TABLE" -gt 0 ]; then
    echo "✓ Table 'equipment' exists"
    
    # Check for problematic triggers
    echo ""
    echo "Checking existing triggers (for re-run compatibility)..."
    TRIGGER_EXISTS=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -t -c \
      "SELECT COUNT(*) FROM pg_trigger WHERE tgname = 'update_equipment_updated_at' AND tgrelid = 'app.equipment'::regclass;" 2>/dev/null || echo "0")
    TRIGGER_EXISTS=$(echo "$TRIGGER_EXISTS" | tr -d ' ')
    
    if [ "$TRIGGER_EXISTS" -gt 0 ]; then
      echo "✓ Trigger 'update_equipment_updated_at' exists (safe - will be re-created)"
    else
      echo "ℹ️  Trigger 'update_equipment_updated_at' not found (will be created)"
    fi
  fi
fi

# Check for migrations table (for golang-migrate or custom tracking)
echo ""
echo "Checking migrations tracking..."
MIGRATIONS_TABLE=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -t -c \
  "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='app' AND table_name='migrations';" 2>/dev/null || echo "0")
MIGRATIONS_TABLE=$(echo "$MIGRATIONS_TABLE" | tr -d ' ')

if [ "$MIGRATIONS_TABLE" -eq 0 ]; then
  echo "ℹ️  Migrations tracking table not created yet"
else
  echo "✓ Migrations tracking table exists"
  MIGRATION_COUNT=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -t -c \
    "SELECT COUNT(*) FROM app.migrations;" 2>/dev/null || echo "0")
  MIGRATION_COUNT=$(echo "$MIGRATION_COUNT" | tr -d ' ')
  echo "  Applied migrations: $MIGRATION_COUNT"
fi

echo ""
echo "=========================================="
echo "✓ Database validation completed successfully"
echo "=========================================="
