# =============================================================
# db-setup.ps1 - DIAGNOSTIC VERSION
# Run this first to see exactly what's failing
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
Write-Host "DIAGNOSTIC: Environment Variables"
Write-Host "=========================================="
Write-Host "DB_HOST     = '$($env:DB_HOST)'"
Write-Host "DB_PORT     = '$($env:DB_PORT)'"
Write-Host "DB_USER     = '$DB_USER'"
Write-Host "DB_NAME     = '$($env:DB_NAME)'"
Write-Host "DB_PASSWORD = '$($env:DB_PASSWORD)'  (length: $($env:DB_PASSWORD.Length))"
Write-Host "PGPASSWORD  = '$(if ($env:PGPASSWORD) { 'SET' } else { 'NOT SET' })' (length: $($env:PGPASSWORD.Length))"
Write-Host "PGSSLMODE   = '$($env:PGSSLMODE)'"
Write-Host ""

# Check if psql exists
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: psql Location"
Write-Host "=========================================="
$psqlPath = (Get-Command psql.exe -ErrorAction SilentlyContinue).Source
if ($psqlPath) {
    Write-Host "psql found at: $psqlPath"
} else {
    Write-Host "psql NOT FOUND in PATH"
    Write-Host "PATH = $env:PATH"
    # Try explicit path
    if (Test-Path "C:\tools\psql.exe") {
        Write-Host "Found at C:\tools\psql.exe"
        $psqlPath = "C:\tools\psql.exe"
    }
}
Write-Host ""

# Test 1: TCP connection
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: TCP Connection Test"
Write-Host "=========================================="
$tcp = Test-NetConnection -ComputerName $env:DB_HOST -Port ([int]$env:DB_PORT) -WarningAction SilentlyContinue
if ($tcp.TcpTestSucceeded) {
    Write-Host "[OK] TCP to $($env:DB_HOST):$($env:DB_PORT) succeeded"
} else {
    Write-Host "[FAIL] TCP to $($env:DB_HOST):$($env:DB_PORT) failed"
}
Write-Host ""

# Test 2: Direct psql with explicit password
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: Direct psql Test (with PGPASSWORD)"
Write-Host "=========================================="
$test1 = & $psqlPath -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d postgres -c "SELECT 1 as test;" 2>&1
$exit1 = $LASTEXITCODE
Write-Host "Exit code: $exit1"
Write-Host "Output: $test1"
Write-Host ""

# Test 3: Direct psql with connection string
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: Direct psql Test (conninfo string)"
Write-Host "=========================================="
$test2 = & $psqlPath "host=$($env:DB_HOST) port=$($env:DB_PORT) user=$DB_USER dbname=postgres sslmode=$($env:PGSSLMODE)" -c "SELECT 1 as test2;" 2>&1
$exit2 = $LASTEXITCODE
Write-Host "Exit code: $exit2"
Write-Host "Output: $test2"
Write-Host ""

# Test 4: Direct psql with password prompt disabled
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: Direct psql Test (no password prompt)"
Write-Host "=========================================="
$test3 = & $psqlPath -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d postgres -w -c "SELECT 1 as test3;" 2>&1
$exit3 = $LASTEXITCODE
Write-Host "Exit code: $exit3"
Write-Host "Output: $test3"
Write-Host ""

# Test 5: Check if password file works
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: pgpass file test"
Write-Host "=========================================="
$pgpassDir = "$env:APPDATA\postgresql"
New-Item -ItemType Directory -Path $pgpassDir -Force | Out-Null
$pgpassFile = "$pgpassDir\pgpass.conf"
"$($env:DB_HOST):$($env:DB_PORT):postgres:$DB_USER:$($env:PGPASSWORD)" | Out-File -FilePath $pgpassFile -Encoding utf8 -Force
$env:PGPASSFILE = $pgpassFile
Write-Host "Created pgpass file at: $pgpassFile"
Write-Host "Contents: $(Get-Content $pgpassFile)"

$test4 = & $psqlPath -h $env:DB_HOST -p $env:DB_PORT -U $DB_USER -d postgres -c "SELECT 1 as test4;" 2>&1
$exit4 = $LASTEXITCODE
Write-Host "Exit code: $exit4"
Write-Host "Output: $test4"
Write-Host ""

# Test 6: Try with sslmode=disable
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: Direct psql Test (sslmode=disable)"
Write-Host "=========================================="
$test5 = & $psqlPath "host=$($env:DB_HOST) port=$($env:DB_PORT) user=$DB_USER dbname=postgres sslmode=disable" -c "SELECT 1 as test5;" 2>&1
$exit5 = $LASTEXITCODE
Write-Host "Exit code: $exit5"
Write-Host "Output: $test5"
Write-Host ""

# Test 7: Try with postgres user instead of DB_USERNAME
Write-Host "=========================================="
Write-Host "DIAGNOSTIC: Direct psql Test (user=postgres)"
Write-Host "=========================================="
$env:PGPASSWORD = "postgres"
$test6 = & $psqlPath -h $env:DB_HOST -p $env:DB_PORT -U postgres -d postgres -c "SELECT 1 as test6;" 2>&1
$exit6 = $LASTEXITCODE
Write-Host "Exit code: $exit6"
Write-Host "Output: $test6"
Write-Host ""

Write-Host "=========================================="
Write-Host "DIAGNOSTIC COMPLETE"
Write-Host "=========================================="
