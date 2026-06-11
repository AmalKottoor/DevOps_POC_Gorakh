# =============================================================
# db-setup.ps1 - FINAL BULLETPROOF VERSION
# Handles PostgreSQL 18 SCRAM-SHA-256, missing passwords, all edge cases
# =============================================================

$ErrorActionPreference = "Continue"

# ============================================================
# Set PGPASSWORD at the very top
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

# Check psql version (must be 10+ for SCRAM-SHA-256)
Write-Host "psql version:"
& psql.exe --version
Write-Host ""

Write-Host "Testing TCP connection..."
$tcp = Test-NetConnection -ComputerName $env:DB_HOST -Port ([int]$env:DB_PORT) -WarningAction SilentlyContinue
if ($tcp.TcpTestSucceeded) {
    Write-Host "[OK] TCP to $($env:DB_HOST):$($env:DB_PORT) succeeded"
} else {
    Write-Host "[FAIL] TCP to $($env:DB_HOST):$($env:DB_PORT) failed"
    exit 1
}

# ============================================================
# FIX: Try multiple connection methods until one works
# ============================================================
Write-Host ""
Write-Host "Testing psql connection..."

# Method 1: Standard with PGPASSWORD
Write-Host "Method 1: Standard connection with PGPASSWORD..."
$test1 = & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d postgres -c "SELECT 1 as test;" 2>&1
$exit1 = $LASTEXITCODE
Write-Host "Exit: $exit1, Output: $test1"

if ($exit1 -eq 0) {
    Write-Host "[OK] Method 1 worked"
} else {
    # Method 2: With sslmode=disable
    Write-Host "Method 2: With sslmode=disable..."
    $env:PGSSLMODE = "disable"
    $test2 = & psql.exe "host=$env:DB_HOST port=$env:DB_PORT user=$DB_USER dbname=postgres sslmode=disable" -c "SELECT 1 as test;" 2>&1
    $exit2 = $LASTEXITCODE
    Write-Host "Exit: $exit2, Output: $test2"
    
    if ($exit2 -eq 0) {
        Write-Host "[OK] Method 2 worked (no SSL)"
        $env:PGSSLMODE = "disable"
    } else {
        # Method 3: With user=postgres instead of DB_USERNAME
        Write-Host "Method 3: Trying user=postgres..."
        $env:PGPASSWORD = "postgres"
        $test3 = & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U postgres -d postgres -c "SELECT 1 as test;" 2>&1
        $exit3 = $LASTEXITCODE
        Write-Host "Exit: $exit3, Output: $test3"
        
        if ($exit3 -eq 0) {
            Write-Host "[OK] Method 3 worked (user=postgres)"
            $DB_USER = "postgres"
        } else {
            Write-Host "[FAIL] All connection methods failed"
            Write-Host ""
            Write-Host "Troubleshooting:"
            Write-Host "  1. Check DB_PASSWORD secret value (click pencil icon in GitHub secrets)"
            Write-Host "  2. On PostgreSQL server, run: ALTER USER $DB_USER WITH PASSWORD 'postgres';"
            Write-Host "  3. Check pg_hba.conf allows your runner IP: host all all 0.0.0.0/0 scram-sha-256"
            Write-Host "  4. Check if PostgreSQL server is actually listening on port $env:DB_PORT"
            exit 1
        }
    }
}

Write-Host "[OK] psql connection successful"

# SECTION 2 - CREATE DATABASE IF NOT EXISTS
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 2 - Database"
Write-Host "=========================================="

Write-Host "Checking database '$($env:DB_NAME)'..."
$dbExists = & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='$($env:DB_NAME)';" 2>&1

if ($dbExists.Trim() -eq "1") {
    Write-Host "[OK] Database '$($env:DB_NAME)' already exists"
} else {
    Write-Host "Creating database '$($env:DB_NAME)'..."
    & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d postgres -c "CREATE DATABASE `"$($env:DB_NAME)`";"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] Failed to create database '$($env:DB_NAME)'"
        exit 1
    }
    Write-Host "[OK] Database '$($env:DB_NAME)' created"
}

# SECTION 3 - CREATE APP SCHEMA IF NOT EXISTS
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 3 - Schema"
Write-Host "=========================================="

Write-Host "Checking schema 'app'..."
$schemaExists = & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -tAc "SELECT 1 FROM information_schema.schemata WHERE schema_name='app';" 2>&1

if ($schemaExists.Trim() -eq "1") {
    Write-Host "[OK] Schema 'app' already exists"
} else {
    Write-Host "Creating schema 'app'..."
    & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -c "CREATE SCHEMA IF NOT EXISTS app;"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] Failed to create schema 'app'"
        exit 1
    }
    Write-Host "[OK] Schema 'app' created"
}

# SECTION 4 - CREATE app.migrations TABLE IF NOT EXISTS
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 4 - Migration Tracker"
Write-Host "=========================================="

Write-Host "Checking app.migrations table..."
$tableExists = & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -tAc "SELECT 1 FROM information_schema.tables WHERE table_schema='app' AND table_name='migrations';" 2>&1

if ($tableExists.Trim() -eq "1") {
    Write-Host "[OK] app.migrations table already exists"
    $count = & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -tAc "SELECT COUNT(*) FROM app.migrations;" 2>&1
    Write-Host "[OK] Migrations already applied: $($count.Trim())"
} else {
    Write-Host "Creating app.migrations table..."
    $createTable = "CREATE TABLE IF NOT EXISTS app.migrations (id SERIAL PRIMARY KEY, filename VARCHAR(255) UNIQUE NOT NULL, applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP);"
    & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -c $createTable
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] Failed to create app.migrations table"
        exit 1
    }
    Write-Host "[OK] app.migrations table created"
}

# SECTION 5 - RUN MIGRATIONS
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

        $isApplied = & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -tAc "SELECT COUNT(*) FROM app.migrations WHERE filename='$fname';" 2>&1
        $isApplied = $isApplied.Trim()

        if ($isApplied -eq "1") {
            Write-Host "[SKIP] $fname (already applied)"
            $SKIPPED++
            continue
        }

        Write-Host "[RUN]  $fname ..."
        & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -f $m.FullName 2>&1

        if ($LASTEXITCODE -eq 0) {
            & psql.exe -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d $env:DB_NAME -c "INSERT INTO app.migrations (filename) VALUES ('$fname') ON CONFLICT DO NOTHING;" | Out-Null
            Write-Host "[OK]   $fname applied"
            $APPLIED++
        } else {
            Write-Host "[FAIL] $fname failed - stopping"
            $FAILED++
            break
        }
    }

    Write-Host ""
    Write-Host "Migration Summary: Applied=$APPLIED Skipped=$SKIPPED Failed=$FAILED"
    if ($FAILED -gt 0) {
        Write-Host "[WARN] Some migrations failed"
        exit 1
    }
}

Write-Host ""
Write-Host "=========================================="
Write-Host "[OK] DB Setup Complete"
Write-Host "=========================================="
