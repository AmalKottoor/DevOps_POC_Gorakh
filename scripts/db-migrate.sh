#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
ENVIRONMENT_INPUT=$1
COMMAND=${2:-up}

if [ -z "$ENVIRONMENT_INPUT" ]; then
  echo "Error: Environment not specified"
  echo "Usage: ./scripts/db-migrate.sh <environment> <command>"
  echo "Commands: up, down, goto <version>, version"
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

# Priority 1: Direct env vars matching GitHub secret names exactly
DB_HOST="${DB_HOST:-}"
DB_PORT="${DB_PORT:-}"
DB_USER="${DB_USERNAME:-}"
DB_NAME="${DB_NAME:-}"
DB_PASS="${DB_PASSWORD:-}"
DB_SSLMODE="${DB_SSLMODE:-disable}"

# Priority 2: Config file fallback
if [ -z "$DB_HOST" ] || [ -z "$DB_NAME" ]; then
  DB_HOST=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "host:"     | head -1 | awk '{print $2}')
  DB_PORT=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "port:"     | head -1 | awk '{print $2}')
  DB_NAME=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "name:"     | head -1 | awk '{print $2}')
  DB_USER=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "username:" | head -1 | awk '{print $2}')
  DB_PASS=$(grep -A 10 "^database:" "$CONFIG_FILE" | grep "password:" | head -1 | awk '{print $2}')
fi

# Priority 3: Secrets file fallback
if [ -z "$DB_PASS" ] && [ -f "$PROJECT_ROOT/secrets/postgres_password.txt" ]; then
  DB_PASS=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/postgres_password.txt")
fi

# Defaults
DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-5432}"
DB_USER="${DB_USER:-postgres}"
DB_SSLMODE="${DB_SSLMODE:-disable}"

if [ -z "$DB_PASS" ]; then
  echo "Error: DB_PASSWORD not set"
  exit 1
fi

if [ -z "$DB_NAME" ]; then
  echo "Error: DB_NAME not set"
  exit 1
fi

# Build connection URL
DB_URL="postgresql://${DB_USER}:${DB_PASS}@${DB_HOST}:${DB_PORT}/${DB_NAME}?sslmode=${DB_SSLMODE}"

MIGRATIONS_PATH="$PROJECT_ROOT/migrations"

echo "=========================================="
echo "Database Migration - $ENVIRONMENT"
echo "=========================================="
echo "Host:     $DB_HOST:$DB_PORT"
echo "Database: $DB_NAME"
echo "User:     $DB_USER"
echo "SSLMode:  $DB_SSLMODE"
echo "Command:  $COMMAND"
echo ""

if ! command -v migrate &> /dev/null; then
  echo "Error: golang-migrate not found"
  echo "Windows: download from https://github.com/golang-migrate/migrate/releases"
  echo "         extract migrate.exe to C:\\tools\\ and add to PATH"
  exit 1
fi

case "$COMMAND" in
  up)
    echo "Running all pending migrations..."
    migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" up
    echo "[OK] Migrations completed"
    ;;
  down)
    echo "Rolling back last migration..."
    migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" down 1
    echo "[OK] Rollback completed"
    ;;
  goto)
    VERSION=$3
    [ -z "$VERSION" ] && echo "Error: Version required for goto" && exit 1
    echo "Migrating to version $VERSION..."
    migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" goto "$VERSION"
    echo "[OK] Done"
    ;;
  version)
    echo "Current version:"
    migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" version
    ;;
  *)
    echo "Error: Unknown command: $COMMAND"
    echo "Commands: up, down, goto <version>, version"
    exit 1
    ;;
esac

echo ""
