#!/bin/bash
# =============================================================
# db-setup.sh
# Linux equivalent of db-setup.ps1
# Section 1 - Validate connection
# Section 2 - Create DB if not exists
# Section 3 - Create app schema if not exists
# Section 4 - Create app.migrations table if not exists
# Section 5 - Run *.up.sql files, skip already applied
#
# Required env vars: DB_HOST, DB_PORT, DB_USER or DB_USERNAME, DB_NAME, DB_PASSWORD
# =============================================================

set -e

echo "=========================================="
echo "SECTION 1 - Connection"
echo "=========================================="

# Accept both DB_USER and DB_USERNAME
DB_USER=${DB_USER:-${DB_USERNAME:-}}

if [ -z "$DB_HOST" ] || [ -z "$DB_PORT" ] || [ -z "$DB_USER" ] || [ -z "$DB_NAME" ] || [ -z "$DB_PASSWORD" ]; then
  echo "[FAIL] Missing required env vars"
  echo "       DB_HOST=$DB_HOST DB_PORT=$DB_PORT DB_USER=$DB_USER DB_NAME=$DB_NAME"
  exit 1
fi

echo "Host:     $DB_HOST:$DB_PORT"
echo "User:     $DB_USER"
echo "Database: $DB_NAME"
echo ""

echo "Testing connection..."
EXISTS=$(PGPASSWORD="$DB_PASSWORD" psql \
  -h "$DB_HOST" \
  -p "$DB_PORT" \
  -U "$DB_USER" \
  -d postgres \
  -tAc "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'" | tr -d '[:space:]')

if [ -z "$EXISTS" ]; then
  echo "[FAIL] Cannot connect to postgres at $DB_HOST:$DB_PORT"
  exit 1
fi
echo "[OK] Connection successful"

echo ""
echo "=========================================="
echo "SECTION 2 - Database"
echo "=========================================="

echo "Checking database '$DB_NAME'..."
if [ "$EXISTS" = "1" ]; then
  echo "[OK] Database '$DB_NAME' already exists - skipping"
else
  echo "Creating database '$DB_NAME'..."
  PGPASSWORD="$DB_PASSWORD" psql \
    -h "$DB_HOST" \
    -p "$DB_PORT" \
    -U "$DB_USER" \
    -d postgres \
    -c "CREATE DATABASE \"$DB_NAME\";"
  echo "[OK] Database '$DB_NAME' created"
fi

echo ""
echo "=========================================="
echo "SECTION 3 - Schema"
echo "=========================================="

echo "Checking schema 'app'..."
SCHEMA_EXISTS=$(PGPASSWORD="$DB_PASSWORD" psql \
  -h "$DB_HOST" \
  -p "$DB_PORT" \
  -U "$DB_USER" \
  -d "$DB_NAME" \
  -tAc "SELECT 1 FROM information_schema.schemata WHERE schema_name='app'" | tr -d '[:space:]')

if [ "$SCHEMA_EXISTS" = "1" ]; then
  echo "[OK] Schema 'app' already exists - skipping"
else
  echo "Creating schema 'app'..."
  PGPASSWORD="$DB_PASSWORD" psql \
    -h "$DB_HOST" \
    -p "$DB_PORT" \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -c "CREATE SCHEMA IF NOT EXISTS app;"
  echo "[OK] Schema 'app' created"
fi

echo ""
echo "=========================================="
echo "SECTION 4 - Migration Tracker"
echo "=========================================="

echo "Checking app.migrations table..."
TABLE_EXISTS=$(PGPASSWORD="$DB_PASSWORD" psql \
  -h "$DB_HOST" \
  -p "$DB_PORT" \
  -U "$DB_USER" \
  -d "$DB_NAME" \
  -tAc "SELECT 1 FROM information_schema.tables WHERE table_schema='app' AND table_name='migrations'" | tr -d '[:space:]')

if [ "$TABLE_EXISTS" = "1" ]; then
  echo "[OK] app.migrations table already exists - skipping"
  COUNT=$(PGPASSWORD="$DB_PASSWORD" psql \
    -h "$DB_HOST" \
    -p "$DB_PORT" \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -tAc "SELECT COUNT(*) FROM app.migrations" | tr -d '[:space:]')
  echo "[OK] Migrations already applied: $COUNT"
else
  echo "Creating app.migrations table..."
  PGPASSWORD="$DB_PASSWORD" psql \
    -h "$DB_HOST" \
    -p "$DB_PORT" \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    -c "CREATE TABLE IF NOT EXISTS app.migrations (
      id SERIAL PRIMARY KEY,
      filename VARCHAR(255) UNIQUE NOT NULL,
      applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    );"
  echo "[OK] app.migrations table created"
fi

echo ""
echo "=========================================="
echo "SECTION 5 - Migrations"
echo "=========================================="

if [ ! -d "migrations" ]; then
  echo "[INFO] No migrations/ folder found - skipping"
  echo ""
  echo "=========================================="
  echo "[OK] DB Setup Complete"
  echo "=========================================="
  exit 0
fi

MIGRATIONS=$(find migrations -name "*.up.sql" | sort)
if [ -z "$MIGRATIONS" ]; then
  echo "[INFO] No .up.sql files found - skipping"
else
  TOTAL=$(echo "$MIGRATIONS" | wc -l | tr -d '[:space:]')
  echo "Found $TOTAL migration file(s):"
  echo "$MIGRATIONS" | while read -r f; do echo "  - $(basename "$f")"; done
  echo ""

  APPLIED=0
  SKIPPED=0
  FAILED=0

  while IFS= read -r f; do
    [ -f "$f" ] || continue
    fname=$(basename "$f")

    IS_APPLIED=$(PGPASSWORD="$DB_PASSWORD" psql \
      -h "$DB_HOST" \
      -p "$DB_PORT" \
      -U "$DB_USER" \
      -d "$DB_NAME" \
      -tAc "SELECT COUNT(*) FROM app.migrations WHERE filename='$fname'" | tr -d '[:space:]')

    if [ "$IS_APPLIED" = "1" ]; then
      echo "[SKIP] $fname (already applied)"
      SKIPPED=$((SKIPPED + 1))
      continue
    fi

    echo "[RUN]  $fname ..."
    PGPASSWORD="$DB_PASSWORD" psql \
      -h "$DB_HOST" \
      -p "$DB_PORT" \
      -U "$DB_USER" \
      -d "$DB_NAME" \
      -f "$f"

    if [ $? -eq 0 ]; then
      PGPASSWORD="$DB_PASSWORD" psql \
        -h "$DB_HOST" \
        -p "$DB_PORT" \
        -U "$DB_USER" \
        -d "$DB_NAME" \
        -c "INSERT INTO app.migrations (filename) VALUES ('$fname') ON CONFLICT DO NOTHING;" > /dev/null
      echo "[OK]   $fname applied and recorded"
      APPLIED=$((APPLIED + 1))
    else
      echo "[FAIL] $fname failed - stopping"
      FAILED=$((FAILED + 1))
      break
    fi
  done <<< "$MIGRATIONS"

  echo ""
  echo "Migration Summary:"
  echo "  Applied : $APPLIED"
  echo "  Skipped : $SKIPPED"
  echo "  Failed  : $FAILED"

  if [ "$FAILED" -gt 0 ]; then
    echo "[WARN] Some migrations failed"
    exit 1
  fi
fi

echo ""
echo "=========================================="
echo "[OK] DB Setup Complete"
echo "=========================================="
