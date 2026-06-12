# =============================================================
# db-setup.ps1
# Windows: Install tools + Ensure DB + Run Migrations
#
# Section 1 - Find psql & Validate connection
# Section 2 - Create DB if not exists
# Section 3 - Create app schema if not exists
# Section 4 - Create app.migrations table if not exists
# Section 5 - Run *.up.sql files, skip already applied
#
# Required env vars: DB_HOST, DB_PORT, DB_USERNAME, DB_NAME
# Optional env vars: DB_PASSWORD (default: postgres)
# =============================================================

$ErrorActionPreference = "Stop"

# ============================================================
# CONFIG: Find psql.exe automatically
# ============================================================
$toolsDir = "C:\tools"
$pgInstallPath = "C:\Program Files\PostgreSQL\18\bin\psql.exe"
$pgInstallPath2 = "C:\Program Files\PostgreSQL\15\bin\psql.exe"
$pgInstallPath3 = "C:\Program Files\PostgreSQL\16\bin\psql.exe"
$pgInstallPath4 = "C:\Program Files (x86)\PostgreSQL\18\bin\psql.exe"

# Try to find working psql.exe
$psql = $null

function Test-PsqlWorks($path) {
    if (-not (Test-Path $path)) { return $false }
    $result = & $path --version 2>&1
    return ($LASTEXITCODE -eq 0)
}

# Priority 1: Installed PostgreSQL (most reliable, all DLLs present)
if (Test-PsqlWorks $pgInstallPath) {
    $psql = $pgInstallPath
    Write-Host "[OK] Using installed PostgreSQL 18: $psql"
} elseif (Test-PsqlWorks $pgInstallPath2) {
    $psql = $pgInstallPath2
    Write-Host "[OK] Using installed PostgreSQL 15: $psql"
} elseif (Test-PsqlWorks $pgInstallPath3) {
    $psql = $pgInstallPath3
    Write-Host "[OK] Using installed PostgreSQL 16: $psql"
} elseif (Test-PsqlWorks $pgInstallPath4) {
    $psql = $pgInstallPath4
    Write-Host "[OK] Using installed PostgreSQL (x86): $psql"
}
# Priority 2: C:\tools (only if it actually works)
elseif (Test-PsqlWorks "$toolsDir\psql.exe") {
    $psql = "$toolsDir\psql.exe"
    Write-Host "[OK] Using C:\tools\psql.exe"
}
# Priority 3: PATH
else {
    $found = Get-Command psql.exe -ErrorAction SilentlyContinue
    if ($found) {
        if (Test-PsqlWorks $found.Source) {
            $psql = $found.Source
            Write-Host "[OK] Using psql from PATH: $psql"
        }
    }
}

if (-not $psql) {
    Write-Host "[FAIL] psql.exe not found or not working"
    Write-Host ""
    Write-Host "Searched locations:"
    Write-Host "  $pgInstallPath"
    Write-Host "  $pgInstallPath2"
    Write-Host "  $pgInstallPath3"
    Write-Host "  $toolsDir\psql.exe"
    Write-Host ""
    Write-Host "Fix: Ensure PostgreSQL is installed, or copy from installed location:"
    Write-Host "  Copy-Item 'C:\Program Files\PostgreSQL\18\bin\psql.exe' 'C:\tools\'"
    Write-Host "  Copy-Item 'C:\Program Files\PostgreSQL\18\bin\*.dll' 'C:\tools\'"
    exit 1
}

# ============================================================
# SECTION 1 - Connection
# ============================================================
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 1 - Connection"
Write-Host "=========================================="

# Set PGPASSWORD
$env:PGPASSWORD = if ($env:DB_PASSWORD) { $env:DB_PASSWORD } else { "postgres" }
$env:PGSSLMODE = if ($env:PGSSLMODE) { $env:PGSSLMODE } else { "prefer" }

$DB_USER = if ($env:DB_USER) { $env:DB_USER } else { $env:DB_USERNAME }
$h = $env:DB_HOST
$p = $env:DB_PORT
$d = $env:DB_NAME

if (-not $h -or -not $p -or -not $DB_USER -or -not $d) {
    Write-Host "[FAIL] Missing env vars"
    Write-Host "  DB_HOST=$h"
    Write-Host "  DB_PORT=$p"
    Write-Host "  DB_USERNAME=$DB_USER"
    Write-Host "  DB_NAME=$d"
    exit 1
}

Write-Host "Host:     $h`:$p"
Write-Host "User:     $DB_USER"
Write-Host "Database: $d"
Write-Host "SSL Mode: $($env:PGSSLMODE)"
Write-Host "psql:     $psql"
Write-Host ""

# Test TCP connection
Write-Host "Testing TCP connection..."
$tcp = Test-NetConnection -ComputerName $h -Port ([int]$p) -WarningAction SilentlyContinue
if ($tcp.TcpTestSucceeded) {
    Write-Host "[OK] TCP connection to $h`:$p succeeded"
} else {
    Write-Host "[FAIL] Cannot reach $h`:$p - check DB_HOST/DB_PORT and firewall"
    Write-Host "       Is PostgreSQL service running?  Get-Service postgresql*"
    exit 1
}

# Test psql connection
Write-Host ""
Write-Host "Testing psql connection..."
$connTest = & $psql -h $h -p $p -U $DB_USER -d postgres -c "SELECT 1 as connection_test;" 2>&1
$exitCode = $LASTEXITCODE

if ($exitCode -ne 0) {
    Write-Host "[FAIL] psql cannot connect to $h`:$p"
    Write-Host ""
    Write-Host "Error output:"
    Write-Host "$connTest"
    Write-Host ""
    Write-Host "Troubleshooting:"
    Write-Host "  1. Check DB_PASSWORD is correct (current: $($env:PGPASSWORD.Length) chars)"
    Write-Host "  2. Check pg_hba.conf allows connection:"
    Write-Host "     notepad 'C:\Program Files\PostgreSQL\18\data\pg_hba.conf'"
    Write-Host "  3. Ensure this line exists: host all all 0.0.0.0/0 scram-sha-256"
    Write-Host "  4. Reload PostgreSQL: Restart-Service postgresql-x64-18"
    Write-Host "  5. Set password: psql -U postgres -c \"ALTER USER $DB_USER WITH PASSWORD 'postgres';\""
    exit 1
}
Write-Host "[OK] psql connection successful"

# ============================================================
# SECTION 2 - Database
# ============================================================
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 2 - Database"
Write-Host "=========================================="

Write-Host "Checking database '$d'..."
$dbExists = & $psql -h $h -p $p -U $DB_USER -d postgres -t -c "SELECT 1 FROM pg_database WHERE datname='$d';" 2>&1

if ($dbExists.Trim() -eq "1") {
    Write-Host "[OK] Database '$d' already exists - skipping"
} else {
    Write-Host "Creating database '$d'..."
    & $psql -h $h -p $p -U $DB_USER -d postgres -c "CREATE DATABASE `"$d`";"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] Failed to create database '$d'"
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

Write-Host "Checking schema 'app'..."
$schemaExists = & $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT 1 FROM information_schema.schemata WHERE schema_name='app';" 2>&1

if ($schemaExists.Trim() -eq "1") {
    Write-Host "[OK] Schema 'app' already exists - skipping"
} else {
    Write-Host "Creating schema 'app'..."
    & $psql -h $h -p $p -U $DB_USER -d $d -c "CREATE SCHEMA IF NOT EXISTS app;"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] Failed to create schema 'app'"
        exit 1
    }
    Write-Host "[OK] Schema 'app' created"
}

# ============================================================
# SECTION 4 - Migration Tracker
# ============================================================
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 4 - Migration Tracker"
Write-Host "=========================================="

Write-Host "Checking app.migrations table..."
$tableExists = & $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT 1 FROM information_schema.tables WHERE table_schema='app' AND table_name='migrations';" 2>&1

if ($tableExists.Trim() -eq "1") {
    Write-Host "[OK] app.migrations table already exists - skipping"
    $count = & $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT COUNT(*) FROM app.migrations;" 2>&1
    Write-Host "[OK] Migrations already applied: $($count.Trim())"
} else {
    Write-Host "Creating app.migrations table..."
    $createTable = "CREATE TABLE IF NOT EXISTS app.migrations (id SERIAL PRIMARY KEY, filename VARCHAR(255) UNIQUE NOT NULL, applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP);"
    & $psql -h $h -p $p -U $DB_USER -d $d -c $createTable
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] Failed to create app.migrations table"
        exit 1
    }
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
    Write-Host "[INFO] No migrations/ folder found - skipping"
} else {
    $migrations = Get-ChildItem $migrationsPath -Filter "*.up.sql" -ErrorAction SilentlyContinue | Sort-Object Name

    if ($null -eq $migrations -or $migrations.Count -eq 0) {
        Write-Host "[INFO] No .up.sql files found in migrations/ - skipping"
    } else {
        Write-Host "Found $($migrations.Count) migration file(s):"
        $migrations | ForEach-Object { Write-Host "  - $($_.Name)" }
        Write-Host ""

        $applied = 0
        $skipped = 0
        $failed = 0

        foreach ($m in $migrations) {
            $name = $m.Name

            $alreadyApplied = & $psql -h $h -p $p -U $DB_USER -d $d -t -c "SELECT COUNT(*) FROM app.migrations WHERE filename='$name';" 2>&1
            $alreadyApplied = $alreadyApplied.Trim()

            if ($alreadyApplied -eq "1") {
                Write-Host "[SKIP] $name (already applied)"
                $skipped++
                continue
            }

            Write-Host "[RUN]  $name ..."
            
            # FIX: Quote the file path and redirect stderr to stdout so PowerShell doesn't throw
            $migrateResult = & $psql -h $h -p $p -U $DB_USER -d $d -f "`"$($m.FullName)`"" 2>&1
            $migrateExit = $LASTEXITCODE
            
            # Show output for debugging
            if ($migrateResult) {
                Write-Host "$migrateResult"
            }

            if ($migrateExit -eq 0) {
                & $psql -h $h -p $p -U $DB_USER -d $d -c "INSERT INTO app.migrations (filename) VALUES ('$name') ON CONFLICT DO NOTHING;" | Out-Null
                Write-Host "[OK]   $name applied and recorded"
                $applied++
            } else {
                Write-Host "[FAIL] $name failed - exit code: $migrateExit"
                $failed++
                break
            }
        }

        Write-Host ""
        Write-Host "Migration Summary:"
        Write-Host "  Applied : $applied"
        Write-Host "  Skipped : $skipped"
        Write-Host "  Failed  : $failed"

        if ($failed -gt 0) {
            Write-Host "[WARN] Some migrations failed - check logs above"
        } else {
            Write-Host "[OK] All migrations completed"
        }
    }
}

        Write-Host ""
        Write-Host "Migration Summary:"
        Write-Host "  Applied : $applied"
        Write-Host "  Skipped : $skipped"
        Write-Host "  Failed  : $failed"

        if ($failed -gt 0) {
            Write-Host "[WARN] Some migrations failed - check logs above"
        } else {
            Write-Host "[OK] All migrations completed"
        }
    }
}

Write-Host ""
Write-Host "=========================================="
Write-Host "[OK] DB Setup Complete"
Write-Host "=========================================="
