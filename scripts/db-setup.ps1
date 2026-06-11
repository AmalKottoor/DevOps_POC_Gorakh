# =============================================================
# db-setup.ps1
# Windows equivalent of db-setup.sh
# Uses PGPASSWORD as native env var (same as Linux bash)
# =============================================================

$ErrorActionPreference = "Stop"

# ============================================================
# Set PGPASSWORD as native env var at the very top
# ============================================================
$env:PGPASSWORD = if ($env:DB_PASSWORD) { $env:DB_PASSWORD } else { "postgres" }
$env:PGSSLMODE = if ($env:PGSSLMODE) { $env:PGSSLMODE } else { "prefer" }

# Accept both DB_USER and DB_USERNAME
$DB_USER = if ($env:DB_USER) { $env:DB_USER } else { $env:DB_USERNAME }

Write-Host "=========================================="
Write-Host "SECTION 1 - Connection"
Write-Host "=========================================="

if (-not $env:DB_HOST -or -not $env:DB_PORT -or -not $DB_USER -or -not $env:DB_NAME) {
    Write-Host "[FAIL] Missing required env vars"
    Write-Host "       DB_HOST=$($env:DB_HOST) DB_PORT=$($env:DB_PORT) DB_USER=$DB_USER DB_NAME=$($env:DB_NAME)"
    exit 1
}

Write-Host "Host:     $($env:DB_HOST):$($env:DB_PORT)"
Write-Host "User:     $DB_USER"
Write-Host "Database: $($env:DB_NAME)"
Write-Host "SSL Mode: $($env:PGSSLMODE)"
Write-Host "PGPASSWORD: $(if ($env:PGPASSWORD) { "SET (length: $($env:PGPASSWORD.Length))" } else { "NOT SET" })"
Write-Host ""

Write-Host "Testing connection..."
$EXISTS = & psql.exe `
    -h "$($env:DB_HOST)" `
    -p "$($env:DB_PORT)" `
    -U "$DB_USER" `
    -d postgres `
    -tAc "SELECT 1 FROM pg_database WHERE datname='$($env:DB_NAME)'" 2>&1

$EXISTS = $EXISTS.Trim()

if ([string]::IsNullOrWhiteSpace($EXISTS)) {
    Write-Host "[FAIL] Cannot connect to postgres at $($env:DB_HOST):$($env:DB_PORT)"
    Write-Host "Error output: $EXISTS"
    exit 1
}
Write-Host "[OK] Connection successful"

Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 2 - Database"
Write-Host "=========================================="

Write-Host "Checking database '$($env:DB_NAME)'..."
if ($EXISTS -eq "1") {
    Write-Host "[OK] Database '$($env:DB_NAME)' already exists - skipping"
} else {
    Write-Host "Creating database '$($env:DB_NAME)'..."
    & psql.exe `
        -h "$($env:DB_HOST)" `
        -p "$($env:DB_PORT)" `
        -U "$DB_USER" `
        -d postgres `
        -c "CREATE DATABASE `"$($env:DB_NAME)`";"
    Write-Host "[OK] Database '$($env:DB_NAME)' created"
}

Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 3 - Schema"
Write-Host "=========================================="

Write-Host "Checking schema 'app'..."
$SCHEMA_EXISTS = & psql.exe `
    -h "$($env:DB_HOST)" `
    -p "$($env:DB_PORT)" `
    -U "$DB_USER" `
    -d "$($env:DB_NAME)" `
    -tAc "SELECT 1 FROM information_schema.schemata WHERE schema_name='app'" 2>&1

$SCHEMA_EXISTS = $SCHEMA_EXISTS.Trim()

if ($SCHEMA_EXISTS -eq "1") {
    Write-Host "[OK] Schema 'app' already exists - skipping"
} else {
    Write-Host "Creating schema 'app'..."
    & psql.exe `
        -h "$($env:DB_HOST)" `
        -p "$($env:DB_PORT)" `
        -U "$DB_USER" `
        -d "$($env:DB_NAME)" `
        -c "CREATE SCHEMA IF NOT EXISTS app;"
    Write-Host "[OK] Schema 'app' created"
}

Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 4 - Migration Tracker"
Write-Host "=========================================="

Write-Host "Checking app.migrations table..."
$TABLE_EXISTS = & psql.exe `
    -h "$($env:DB_HOST)" `
    -p "$($env:DB_PORT)" `
    -U "$DB_USER" `
    -d "$($env:DB_NAME)" `
    -tAc "SELECT 1 FROM information_schema.tables WHERE table_schema='app' AND table_name='migrations'" 2>&1

$TABLE_EXISTS = $TABLE_EXISTS.Trim()

if ($TABLE_EXISTS -eq "1") {
    Write-Host "[OK] app.migrations table already exists - skipping"
    $COUNT = & psql.exe `
        -h "$($env:DB_HOST)" `
        -p "$($env:DB_PORT)" `
        -U "$DB_USER" `
        -d "$($env:DB_NAME)" `
        -tAc "SELECT COUNT(*) FROM app.migrations" 2>&1
    $COUNT = $COUNT.Trim()
    Write-Host "[OK] Migrations already applied: $COUNT"
} else {
    Write-Host "Creating app.migrations table..."
    & psql.exe `
        -h "$($env:DB_HOST)" `
        -p "$($env:DB_PORT)" `
        -U "$DB_USER" `
        -d "$($env:DB_NAME)" `
        -c "CREATE TABLE IF NOT EXISTS app.migrations (
            id SERIAL PRIMARY KEY,
            filename VARCHAR(255) UNIQUE NOT NULL,
            applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );"
    Write-Host "[OK] app.migrations table created"
}

Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 5 - Migrations"
Write-Host "=========================================="

if (-not (Test-Path "migrations")) {
    Write-Host "[INFO] No migrations/ folder found - skipping"
    Write-Host ""
    Write-Host "=========================================="
    Write-Host "[OK] DB Setup Complete"
    Write-Host "=========================================="
    exit 0
}

$migrations = Get-ChildItem -Path "migrations" -Filter "*.up.sql" -ErrorAction SilentlyContinue | Sort-Object Name

if ($null -eq $migrations -or $migrations.Count -eq 0) {
    Write-Host "[INFO] No .up.sql files found - skipping"
} else {
    Write-Host "Found $($migrations.Count) migration file(s):"
    foreach ($m in $migrations) {
        Write-Host "  - $($m.Name)"
    }
    Write-Host ""

    $APPLIED = 0
    $SKIPPED = 0
    $FAILED = 0

    foreach ($m in $migrations) {
        $fname = $m.Name

        $IS_APPLIED = & psql.exe `
            -h "$($env:DB_HOST)" `
            -p "$($env:DB_PORT)" `
            -U "$DB_USER" `
            -d "$($env:DB_NAME)" `
            -tAc "SELECT COUNT(*) FROM app.migrations WHERE filename='$fname'" 2>&1

        $IS_APPLIED = $IS_APPLIED.Trim()

        if ($IS_APPLIED -eq "1") {
            Write-Host "[SKIP] $fname (already applied)"
            $SKIPPED++
            continue
        }

        Write-Host "[RUN]  $fname ..."
        & psql.exe `
            -h "$($env:DB_HOST)" `
            -p "$($env:DB_PORT)" `
            -U "$DB_USER" `
            -d "$($env:DB_NAME)" `
            -f $m.FullName

        if ($LASTEXITCODE -eq 0) {
            & psql.exe `
                -h "$($env:DB_HOST)" `
                -p "$($env:DB_PORT)" `
                -U "$DB_USER" `
                -d "$($env:DB_NAME)" `
                -c "INSERT INTO app.migrations (filename) VALUES ('$fname') ON CONFLICT DO NOTHING;" | Out-Null
            Write-Host "[OK]   $fname applied and recorded"
            $APPLIED++
        } else {
            Write-Host "[FAIL] $fname failed - stopping"
            $FAILED++
            break
        }
    }

    Write-Host ""
    Write-Host "Migration Summary:"
    Write-Host "  Applied : $APPLIED"
    Write-Host "  Skipped : $SKIPPED"
    Write-Host "  Failed  : $FAILED"

    if ($FAILED -gt 0) {
        Write-Host "[WARN] Some migrations failed"
        exit 1
    }
}

Write-Host ""
Write-Host "=========================================="
Write-Host "[OK] DB Setup Complete"
Write-Host "=========================================="
