#!/bin/bash
set -e

# Database Migration Script using golang-migrate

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

# ✅ ENVIRONMENT (ADDED LINUX)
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
  linux)
    ENVIRONMENT="linux"
    ENV_VAR_PREFIX="LINUX"
    ;;
  *)
    echo "Error: Unknown environment: $ENVIRONMENT_INPUT"
    echo "Available environments: local, linux, dev, staging, prod"
    exit 1
    ;;
esac

CONFIG_FILE="$PROJECT_ROOT/config/environments/${ENVIRONMENT}.yaml"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "Error: Configuration file not found: $CONFIG_FILE"
  exit 1
fi

# ✅ DB URL FROM ENV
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

  # ✅ FIXED &&
  if [ -z "$DB_PASS" ] && [ -f "$PROJECT_ROOT/secrets/postgres_password.txt" ]; then
    # ✅ FIXED <
    DB_PASS=$(tr -d '\r\n' < "$PROJECT_ROOT/secrets/postgres_password.txt")
  fi

  if [ -z "$DB_PASS" ]; then
    echo "Error: Database password not found"
    exit 1
  fi

  DB_URL="postgres://${DB_USER}:${DB_PASS}@${DB_HOST}:${DB_PORT}/${DB_NAME}?sslmode=disable"
fi

MIGRATIONS_PATH="$PROJECT_ROOT/migrations"

echo "=========================================="
echo "Database Migration - $ENVIRONMENT"
echo "=========================================="
echo "Database: $DB_NAME"
echo "Command: $COMMAND"
echo ""

# ✅ FIXED redirect
if ! command -v migrate > /dev/null 2>&1; then
  echo "Using Docker for migration..."

  MIGRATE_CMD="docker run --rm -v ${MIGRATIONS_PATH}:/migrations --network host migrate/migrate"
else
  MIGRATE_CMD="migrate"
fi

# =========================================================
# ✅ EXECUTE
# =========================================================
case "$COMMAND" in

  up)
    echo "Running migrations..."
    if [ "$MIGRATE_CMD" = "migrate" ]; then
      migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" up
    else
      docker run --rm -v "${MIGRATIONS_PATH}:/migrations" --network host migrate/migrate \
        -path=/migrations -database "$DB_URL" up
    fi
    ;;

  down)
    echo "Rolling back..."
    if [ "$MIGRATE_CMD" = "migrate" ]; then
      migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" down 1
    else
      docker run --rm -v "${MIGRATIONS_PATH}:/migrations" --network host migrate/migrate \
        -path=/migrations -database "$DB_URL" down 1
    fi
    ;;

  goto)
    VERSION=$3
    if [ -z "$VERSION" ]; then
      echo "Need version"
      exit 1
    fi
    if [ "$MIGRATE_CMD" = "migrate" ]; then
      migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" goto "$VERSION"
    else
      docker run --rm -v "${MIGRATIONS_PATH}:/migrations" --network host migrate/migrate \
        -path=/migrations -database "$DB_URL" goto "$VERSION"
    fi
    ;;

  version)
    if [ "$MIGRATE_CMD" = "migrate" ]; then
      migrate -path "$MIGRATIONS_PATH" -database "$DB_URL" version
    else
      docker run --rm -v "${MIGRATIONS_PATH}:/migrations" --network host migrate/migrate \
        -path=/migrations -database "$DB_URL" version
    fi
    ;;

  *)
    echo "Invalid command"
    exit 1
    ;;
esac

echo "✅ Done"
``
