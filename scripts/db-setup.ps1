# =============================================================
# db-setup.ps1
# Single script: Install tools + Ensure DB + Run Migrations
#
# Section 1 - Install psql if missing
# Section 2 - Validate connection
# Section 3 - Create DB if not exists
# Section 4 - Create app schema if not exists
# Section 5 - Create app.migrations table if not exists
# Section 6 - Run *.up.sql files, skip already applied
#
# Required env vars: DB_HOST, DB_PORT, DB_USERNAME, DB_NAME
# Optional env vars: DB_PASSWORD (default: postgres), PGSSLMODE (default: prefer)
# =============================================================

$ErrorActionPreference = "Continue"
$toolsDir       = "C:\tools"
$psql           = "$toolsDir\psql.exe"
$migrationsPath = "migrations"

# SECTION 1 - INSTALL psql IF MISSING
Write-Host "=========================================="
Write-Host "SECTION 1 - DB Tools"
Write-Host "=========================================="

New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null

if (Test-Path $psql) {
  Write-Host "[OK] psql already installed"
  & $psql --version
} else {
  Write-Host "psql not found - installing..."
  $zip = "$toolsDir\pgsql.zip"
  Invoke-WebRequest "https://get.enterprisedb.com/postgresql/postgresql-15.6-1-windows-x64-binaries.zip" -OutFile $zip -UseBasicParsing
  Expand-Archive $zip -DestinationPath $toolsDir -Force
  Remove-Item $zip -Force
  $found = Get-ChildItem $toolsDir -Recurse -Filter psql.exe | Select-Object -First 1
  if ($null -eq $found) {
    Write-Host "[FAIL] psql.exe not found after extraction"
    exit 1
  }
  Copy-Item $found.FullName $psql -Force
  Write-Host "[OK] psql installed at $psql"
  & $psql --version
}

if ($env:GITHUB_PATH) {
  echo $toolsDir | Out-File -FilePath $env:GITHUB_PATH -Encoding utf8 -Append
  Write-Host "[OK] $toolsDir added to GITHUB_PATH"
}

# SECTION 2 - VALIDATE CONNECTION
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 2 - Connection"
Write-Host "=========================================="

# Default password to 'postgres' if DB_PASSWORD not set
$env:PGPASSWORD = if ($env:DB_PASSWORD) { $env:DB_PASSWORD } else { "postgres" }

# Set SSL mode - use 'prefer' to try SSL first, fall back to non-SSL if needed
# If your server requires SSL, change this to 'require'
# If you need no SSL at all, change this to 'disable'
$sslMode = if ($env:PGSSLMODE) { $env:PGSSLMODE } else { "prefer" }
$env:PGSSLMODE = $sslMode

$h = $env:DB_HOST
$p = $env:DB_PORT
$U = $env:DB_USERNAME
$d = $env:DB_NAME

if (-not $h -or -not $p -or -not $U -or -not $d) {
  Write-Host "[FAIL] Missing required env vars - DB_HOST=$h DB_PORT=$p DB_USERNAME=$U DB_NAME=$d"
  exit 1
}

Write-Host "Host:     $h`:$p"
Write-Host "User:     $U"
Write-Host "Database: $d"
Write-Host "SSL Mode: $sslMode"
Write-Host ""

# Build connection string for logging (without password)
$connString = "postgresql://$U@$h`:$p/postgres?sslmode=$sslMode"
Write-Host "Connection string: $connString"
Write-Host ""

Write-Host "Testing TCP connection..."
$tcp = Test-NetConnection -ComputerName $h -Port ([int]$p) -WarningAction SilentlyContinue
if ($tcp.TcpTestSucceeded) {
  Write-Host "[OK] TCP connection to $h`:$p succeeded"
} else {
  Write-Host "[FAIL] Cannot reach $h`:$p - check DB_HOST/DB_PORT and firewall"
  exit 1
}

Write-Host "Testing psql connection..."
# Use -d postgres for the connection test (default admin DB)
$connTest = & $psql -h $h -p $p -U $U -d postgres -t -c "SELECT 1;" 2>&1
if ($LASTEXITCODE -ne 0) {
  Write-Host "[FAIL] psql cannot connect to $h`:$p"
  Write-Host "Error output:"
  Write-Host "$connTest"
  Write-Host ""
  Write-Host "Troubleshooting tips:"
  Write-Host "  - Check DB_PASSWORD is correct (default: postgres)"
  Write-Host "  - Check DB_USERNAME has permission to connect"
  Write-Host "  - If SSL error, try setting env PGSSLMODE=disable before running"
  Write-Host "  - Check pg_hba.conf on server allows connection from this IP"
  exit 1
}
Write-Host "[OK] psql connection successful"

# SECTION 3 - CREATE DATABASE IF NOT EXISTS
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 3 - Database"
Write-Host "=========================================="

Write-Host "Checking database '$d'..."
$dbExists = & $psql -h $h -p $p -U $U -d postgres -t -c "SELECT 1 FROM pg_database WHERE datname='$d';" 2>&1

if ($dbExists.Trim() -eq "1") {
  Write-Host "[OK] Database '$d' already exists - skipping"
} else {
  Write-Host "Creating database '$d'..."
  & $psql -h $h -p $p -U $U -d postgres -c "CREATE DATABASE $d;"
  if ($LASTEXITCODE -ne 0) {
    Write-Host "[FAIL] Failed to create database '$d'"
    exit 1
  }
  Write-Host "[OK] Database '$d' created"
}

# SECTION 4 - CREATE APP SCHEMA IF NOT EXISTS
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 4 - Schema"
Write-Host "=========================================="

Write-Host "Checking schema 'app'..."
$schemaExists = & $psql -h $h -p $p -U $U -d $d -t -c "SELECT 1 FROM information_schema.schemata WHERE schema_name='app';" 2>&1

if ($schemaExists.Trim() -eq "1") {
  Write-Host "[OK] Schema 'app' already exists - skipping"
} else {
  Write-Host "Creating schema 'app'..."
  & $psql -h $h -p $p -U $U -d $d -c "CREATE SCHEMA IF NOT EXISTS app;"
  if ($LASTEXITCODE -ne 0) {
    Write-Host "[FAIL] Failed to create schema 'app'"
    exit 1
  }
  Write-Host "[OK] Schema 'app' created"
}

# SECTION 5 - CREATE app.migrations TABLE IF NOT EXISTS
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 5 - Migration Tracker"
Write-Host "=========================================="

Write-Host "Checking app.migrations table..."
$tableExists = & $psql -h $h -p $p -U $U -d $d -t -c "SELECT 1 FROM information_schema.tables WHERE table_schema='app' AND table_name='migrations';" 2>&1

if ($tableExists.Trim() -eq "1") {
  Write-Host "[OK] app.migrations table already exists - skipping"
  $count = & $psql -h $h -p $p -U $U -d $d -t -c "SELECT COUNT(*) FROM app.migrations;" 2>&1
  Write-Host "[OK] Migrations already applied: $($count.Trim())"
} else {
  Write-Host "Creating app.migrations table..."
  $createTable = "CREATE TABLE IF NOT EXISTS app.migrations (id SERIAL PRIMARY KEY, filename VARCHAR(255) UNIQUE NOT NULL, applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP);"
  & $psql -h $h -p $p -U $U -d $d -c $createTable
  if ($LASTEXITCODE -ne 0) {
    Write-Host "[FAIL] Failed to create app.migrations table"
    exit 1
  }
  Write-Host "[OK] app.migrations table created"
}

# SECTION 6 - RUN MIGRATIONS
Write-Host ""
Write-Host "=========================================="
Write-Host "SECTION 6 - Migrations"
Write-Host "=========================================="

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
    $failed  = 0

    foreach ($m in $migrations) {
      $name = $m.Name

      $alreadyApplied = & $psql -h $h -p $p -U $U -d $d -t -c "SELECT COUNT(*) FROM app.migrations WHERE filename='$name';" 2>&1

      if ($alreadyApplied.Trim() -eq "1") {
        Write-Host "[SKIP] $name (already applied)"
        $skipped++
        continue
      }

      Write-Host "[RUN]  $name ..."
      & $psql -h $h -p $p -U $U -d $d -f $m.FullName 2>&1

      if ($LASTEXITCODE -eq 0) {
        & $psql -h $h -p $p -U $U -d $d -c "INSERT INTO app.migrations (filename) VALUES ('$name') ON CONFLICT DO NOTHING;" | Out-Null
        Write-Host "[OK]   $name applied and recorded"
        $applied++
      } else {
        Write-Host "[FAIL] $name failed - stopping to avoid bad state"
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
Write-Host "=========================================="
Write-Host "[OK] DB Setup Complete"
Write-Host "=========================================="
