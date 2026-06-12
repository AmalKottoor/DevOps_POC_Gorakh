# =============================================================
# db-setup.ps1
# Windows: Validate connection + Create DB/Schema/Migrations
#
# Required env vars: DB_HOST, DB_PORT, DB_USERNAME, DB_NAME
# Optional env vars: DB_PASSWORD (default: postgres)
# =============================================================

$ErrorActionPreference = "Continue"

# ============================================================
# FIND psql.exe (use installed PostgreSQL first, C:\tools fallback)
# ============================================================
function Find-Psql {
    $candidates = @(
        "C:\Program Files\PostgreSQL\18\bin\psql.exe",
        "C:\Program Files\PostgreSQL\15\bin\psql.exe",
        "C:\Program Files\PostgreSQL\16\bin\psql.exe",
        "C:\Program Files (x86)\PostgreSQL\18\bin\psql.exe",
        "C:\tools\psql.exe"
    )
    
    foreach ($path in $candidates) {
        if (Test-Path $path) {
            $test = & $path --version 2>&1
            if ($LASTEXITCODE -eq 0) {
                return $path
            }
        }
    }
    
    # Last resort: PATH
    $cmd = Get-Command psql.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    
    return $null
}

$psql = Find-Psql

if (-not $psql) {
    Write-Host "[FAIL] psql.exe not found or not working"
    Write-Host "Checked: C:\Program Files\PostgreSQL\18\bin, C:\tools, PATH"
    exit 1
}

Write-Host "[OK] psql: $psql"
& $psql --version

# ============================================================
# SET ENVIRONMENT
# ============================================================
$env:PGPASSWORD = if ($env:DB_PASSWORD) { $env:DB_PASSWORD } else { "postgres" }
$env:PGSSLMODE = if ($env:PGSSLMODE) { $env:PGSSLMODE } else { "prefer" }

$DB_USER = if ($env:DB_USER) { $env:DB_USER } else { $env:DB_USERNAME }
$h = $env:DB_HOST
$p = $env:DB_PORT
$d = $env:DB_NAME

if (-not $h -or -not $p -or -not $DB_USER -or -not $d) {
    Write-Host "[FAIL] Missing env vars"
    Write-Host "  DB_HOST=$h DB_PORT=$p DB_USERNAME=$DB_USER DB_NAME=$d"
    exit 1
}

Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 1 - Connection"
Write-Host "=========================================="
Write-Host "Host:     $h`:$p"
Write-Host "User:     $DB_USER"
Write-Host "Database: $d"
Write-Host ""

# TCP Test
Write-Host "Testing TCP..."
$tcp = Test-NetConnection -ComputerName $h -Port ([int]$p) -WarningAction SilentlyContinue
if (-not $tcp.TcpTestSucceeded) {
    Write-Host "[FAIL] TCP to $h`:$p failed"
    exit 1
}
Write-Host "[OK] TCP works"

# psql Test (capture output to variable, don't let stderr crash)
Write-Host "Testing psql..."
$connOutput = & $psql -h $h -p $p -U $DB_USER -d postgres -c "SELECT 1 as test;" 2>&1
$connExit = $LASTEXITCODE

if ($connOutput) { Write-Host "psql output: $connOutput" }
if ($connExit -ne 0) {
    Write-Host "[FAIL] psql connection failed (exit: $connExit)"
    exit 1
}
Write-Host "[OK] psql works"

# ============================================================
# SECTION 2 - Database
# ============================================================
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 2 - Database"
Write-Host "=========================================="

$dbCheck = (& $psql -h $h -p $p -U $DB_USER -d postgres -t -c "SELECT 1 FROM pg_database WHERE datname='$d';" 2>&1)
$dbCheck = $dbCheck | Where-Object { $_ -match '\S' } | ForEach-Object { $_.Trim() }
$dbCheck = $dbCheck -join ""

if ($dbCheck -eq "1") {
    Write-Host "[OK] Database '$d' already exists"
} else {
    Write-Host "Creating database '$d'..."
    $createDb = & $psql -h $h -p $p -U $DB_USER -d postgres -c "CREATE DATABASE `"$d`";" 2>&1
    $createExit = $LASTEXITCODE
    if ($createOutput) { Write-Host "$createDb" }
    if ($createExit -ne 0) {
        Write-Host "[FAIL] Could not create database"
        exit 1
    }
    Write-Host "[OK] Database '$d' created"
}

# ============================================================
# SECTION 3 - Schema
# ============================================================
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 3 - Schema"
Write-Host "=========================================="

$schemaCheck = (& $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT 1 FROM information_schema.schemata WHERE schema_name='app';" 2>&1)
$schemaCheck = ($schemaCheck | Where-Object { $_ -match '\S' }) -join ""

if ($schemaCheck -eq "1") {
    Write-Host "[OK] Schema 'app' already exists"
} else {
    Write-Host "Creating schema 'app'..."
    $schemaOut = & $psql -h $h -p $p -U $DB_USER -d $d -c "CREATE SCHEMA IF NOT EXISTS app;" 2>&1
    if ($schemaOut) { Write-Host "$schemaOut" }
    Write-Host "[OK] Schema 'app' created"
}

# ============================================================
# SECTION 4 - Migration Tracker
# ============================================================
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 4 - Migration Tracker"
Write-Host "=========================================="

$tableCheck = (& $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT 1 FROM information_schema.tables WHERE table_schema='app' AND table_name='migrations';" 2>&1)
$tableCheck = ($tableCheck | Where-Object { $_ -match '\S' }) -join ""

if ($tableCheck -eq "1") {
    Write-Host "[OK] app.migrations table exists"
    $count = (& $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT COUNT(*) FROM app.migrations;" 2>&1)
    $count = ($count | Where-Object { $_ -match '\S' }) -join ""
    Write-Host "[OK] Migrations applied: $count"
} else {
    Write-Host "Creating app.migrations table..."
    $createTable = "CREATE TABLE IF NOT EXISTS app.migrations (id SERIAL PRIMARY KEY, filename VARCHAR(255) UNIQUE NOT NULL, applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP);"
    $tblOut = & $psql -h $h -p $p -U $DB_USER -d $d -c $createTable 2>&1
    if ($tblOut) { Write-Host "$tblOut" }
    Write-Host "[OK] app.migrations table created"
}

# ============================================================
# SECTION 5 - Migrations
# ============================================================
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 5 - Migrations"
Write-Host "=========================================="

$migrationsPath = "migrations"

if (-not (Test-Path $migrationsPath)) {
    Write-Host "[INFO] No migrations/ folder - skipping"
} else {
    $migrations = Get-ChildItem $migrationsPath -Filter "*.up.sql" -ErrorAction SilentlyContinue | Sort-Object Name

    if ($null -eq $migrations -or $migrations.Count -eq 0) {
        Write-Host "[INFO] No .up.sql files - skipping"
    } else {
        Write-Host "Found $($migrations.Count) migration file(s):"
        $migrations | ForEach-Object { Write-Host "  - $($_.Name)" }
        Write-Host ""

        $applied = 0
        $skipped = 0
        $failed = 0

        foreach ($m in $migrations) {
            $name = $m.Name

            # Check if already applied
            $alreadyApplied = (& $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT COUNT(*) FROM app.migrations WHERE filename='$name';" 2>&1)
            $alreadyApplied = ($alreadyApplied | Where-Object { $_ -match '\S' }) -join ""

            if ($alreadyApplied -eq "1") {
                Write-Host "[SKIP] $name (already applied)"
                $skipped++
                continue
            }

            Write-Host "[RUN]  $name ..."
            
            # CRITICAL FIX: Quote file path, capture ALL output to variable
            $filePath = $m.FullName
            $migrateOutput = & $psql -h $h -p $p -U $DB_USER -d $d -f "`"$filePath`"" 2>&1
            $migrateExit = $LASTEXITCODE
            
            # Show output (notices, errors, etc.)
            if ($migrateOutput) {
                $migrateOutput | ForEach-Object { Write-Host "  $_" }
            }

            if ($migrateExit -eq 0) {
                # Record migration
                & $psql -h $h -p $p -U $DB_USER -d $d -c "INSERT INTO app.migrations (filename) VALUES ('$name') ON CONFLICT DO NOTHING;" 2>&1 | Out-Null
                Write-Host "[OK]   $name applied"
                $applied++
            } else {
                Write-Host "[FAIL] $name failed (exit: $migrateExit)"
                $failed++
                break
            }
        }

        Write-Host ""
        Write-Host "Migration Summary: Applied=$applied Skipped=$skipped Failed=$failed"
        if ($failed -gt 0) {
            Write-Host "[WARN] Some migrations failed"
        }
    }
}

Write-Host ""
Write-Host "=========================================="
Write-Host "[OK] DB Setup Complete"
Write-Host "=========================================="
