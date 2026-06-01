#!/bin/bash
set -e

# Database Validation Script
# Usage: ./scripts/db-validate.sh <environment>

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1

if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Environment not specified"
  echo "Usage: ./scripts/db-validate.sh <environment>"
  exit 1
fi

case "$ENVIRONMENT_INPUT" in
  dev|development)  ENVIRONMENT="dev"     ;;
  staging)          ENVIRONMENT="staging" ;;
  prod|production)  ENVIRONMENT="prod"    ;;
  local)            ENVIRONMENT="local"   ;;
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

# =============================================================================
# RESOLVE CONNECTION DETAILS
# Priority:
#   1. Direct env vars : DB_HOST, DB_PORT, DB_USERNAME, DB_NAME, DB_PASSWORD
#   2. Combined URL    : DB_URL (postgresql://user:pass@host:port/db?sslmode=disable)
#   3. Config file     : config/environments/<env>.yaml
#   4. Secrets file    : secrets/postgres_password.txt
# =============================================================================

# Priority 1: Direct env vars (matches GitHub secret names exactly)
DB_HOST="${DB_HOST:-}"
DB_PORT="${DB_PORT:-}"
DB_USER="${DB_USERNAME:-}"
DB_NAME="${DB_NAME:-}"
DB_PASS="${DB_PASSWORD:-}"
DB_SSLMODE="${DB_SSLMODE:-}"

# Priority 2: Combined URL
if [ -z "$DB_HOST" ] || [ -z "$DB_NAME" ]; then
  if [ -n "$DB_URL" ]; then
    DB_NAME=$(echo "$DB_URL"    | sed -n 's#.*/\([^?]*\).*#\1#p')
    DB_USER=$(echo "$DB_URL"    | sed -n 's#postgres\(ql\)\{0,1\}://\([^:]*\):.*#\2#p')
    DB_PASS=$(echo "$DB_URL"    | sed -n 's#postgres\(ql\)\{0,1\}://[^:]*:\([^@]*\)@.*#\2#p')
    DB_HOST=$(echo "$DB_URL"    | sed -n 's#postgres\(ql\)\{0,1\}://[^@]*@\([^:/]*\).*#\2#p')
    DB_PORT=$(echo "$DB_URL"    | sed -n 's#.*:\([0-9]*\)/.*#\1#p')
    DB_SSLMODE=$(echo "$DB_URL" | sed -n 's#.*sslmode=\([^&]*\).*#\1#p')
  fi
fi

# Priority 3: Config file
if [ -z "$DB_HOST" ]; then
  DB_HOST=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "host:"     | head -1 | awk '{print $2}')
  DB_PORT=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "port:"     | head -1 | awk '{print $2}')
  DB_NAME=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "name:"     | head -1 | awk '{print $2}')
  DB_USER=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "username:" | head -1 | awk '{print $2}')
  DB_PASS=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "password:" | head -1 | awk '{print $2}')
fi

# Priority 4: Secrets file
if [ -z "$DB_PASS" ] && [ -f "$PROJECT_ROOT/secrets/postgres_password.txt" ]; then
  DB_PASS=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/postgres_password.txt")
fi

# Defaults
DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-5432}"
DB_USER="${DB_USER:-postgres}"
DB_SSLMODE="${DB_SSLMODE:-disable}"

echo "=========================================="
echo "Database Validation - $ENVIRONMENT"
echo "=========================================="
echo "Host:     $DB_HOST:$DB_PORT"
echo "Database: $DB_NAME"
echo "User:     $DB_USER"
echo "SSLMode:  $DB_SSLMODE"
echo ""

export PGPASSWORD="${DB_PASS}"
export PGSSLMODE="${DB_SSLMODE}"

PSQL_ARGS="-h $DB_HOST -p $DB_PORT -U $DB_USER"

# Test connection - try standard args first, then full URL with sslmode
echo "Testing database connection..."
if ! psql $PSQL_ARGS -d "$DB_NAME" -c "SELECT 1;" > /dev/null 2>&1; then
  CONN_STR="postgresql://${DB_USER}:${DB_PASS}@${DB_HOST}:${DB_PORT}/${DB_NAME}?sslmode=${DB_SSLMODE}"
  if ! psql "$CONN_STR" -c "SELECT 1;" > /dev/null 2>&1; then
    echo "[FAIL] Cannot connect to database"
    echo "  Host: $DB_HOST:$DB_PORT"
    echo "  DB:   $DB_NAME"
    echo "  User: $DB_USER"
    echo "  SSL:  $DB_SSLMODE"
    echo ""
    echo "  Check: DB_HOST, DB_PORT, DB_USERNAME, DB_PASSWORD, DB_NAME secrets"
    echo "  Check: PostgreSQL is running and pg_hba.conf allows this runner IP"
    exit 1
  fi
fi
echo "[OK] Database connection successful"

# Schema check
echo ""
echo "Checking schema..."
SCHEMA_EXISTS=$(psql $PSQL_ARGS -d "$DB_NAME" -t -c \
  "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name='app';" \
  2>/dev/null | tr -d '[:space:]' || echo "0")

if [ "$SCHEMA_EXISTS" = "0" ]; then
  echo "[INFO] Schema 'app' does not exist (fresh database)"
else
  echo "[OK] Schema 'app' exists"
  EQUIPMENT_TABLE=$(psql $PSQL_ARGS -d "$DB_NAME" -t -c \
    "SELECT COUNT(*) FROM information_schema.tables
     WHERE table_schema='app' AND table_name='equipment';" \
    2>/dev/null | tr -d '[:space:]' || echo "0")
  [ "${EQUIPMENT_TABLE:-0}" -gt 0 ] 2>/dev/null && echo "[OK] Table 'equipment' exists" || true
fi

# Migrations check
echo ""
echo "Checking migrations..."
MIGRATIONS_TABLE=$(psql $PSQL_ARGS -d "$DB_NAME" -t -c \
  "SELECT COUNT(*) FROM information_schema.tables
   WHERE table_schema='app' AND table_name='migrations';" \
  2>/dev/null | tr -d '[:space:]' || echo "0")

if [ "$MIGRATIONS_TABLE" = "0" ]; then
  echo "[INFO] Migrations table not created yet"
else
  echo "[OK] Migrations table exists"
  MIGRATION_COUNT=$(psql $PSQL_ARGS -d "$DB_NAME" -t -c \
    "SELECT COUNT(*) FROM app.migrations;" \
    2>/dev/null | tr -d '[:space:]' || echo "0")
  echo "  Applied: $MIGRATION_COUNT migration(s)"
fi

echo ""
echo "=========================================="
echo "[OK] Database validation completed"
echo "=========================================="
