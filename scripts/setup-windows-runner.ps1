# =========================================================
# Windows Runner Complete Setup
# Run ONCE as Administrator on new server
# =========================================================

$GITHUB_REPO   = 'https://github.com/kopnargorakh/Poc_importing'
$RUNNER_DIR    = 'C:\actions-runner'
$TOOLS_DIR     = 'C:\tools'
$SETUP_FLAG    = 'C:\actions-runner\.server-setup-complete'
$PERMS_FLAG    = 'C:\actions-runner\.ignition-permissions-set'

Write-Host '=========================================='
Write-Host 'Windows Runner Setup'
Write-Host "Machine: $env:COMPUTERNAME"
Write-Host '=========================================='

# Check Admin
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  Write-Host 'ERROR: Run PowerShell as Administrator'
  exit 1
}
Write-Host 'Running as Administrator'

# Helper — Add to system PATH
function Add-ToSystemPath([string]$p) {
  $sys = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine')
  if ($sys -notlike "*$p*") {
    [System.Environment]::SetEnvironmentVariable('PATH', "$sys;$p", 'Machine')
    $env:PATH = "$env:PATH;$p"
    Write-Host "PATH added: $p"
  }
}

# STEP 1 — Chocolatey
Write-Host ''
Write-Host '--- STEP 1: Chocolatey ---'
if (Get-Command choco -ErrorAction SilentlyContinue) {
  Write-Host 'Chocolatey: already installed'
} else {
  Write-Host 'Chocolatey: installing...'
  Set-ExecutionPolicy Bypass -Scope Process -Force
  [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
  Invoke-Expression ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))
  $env:PATH = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine')
  Write-Host 'Chocolatey: installed'
}

# STEP 2 — Git
Write-Host ''
Write-Host '--- STEP 2: Git ---'
if (Test-Path 'C:\Program Files\Git\cmd\git.exe') {
  Write-Host 'Git: already installed'
} else {
  choco install git -y --no-progress
  Write-Host 'Git: installed'
}
Add-ToSystemPath 'C:\Program Files\Git\cmd'
Add-ToSystemPath 'C:\Program Files\Git\bin'
Add-ToSystemPath 'C:\Program Files\Git\usr\bin'
Write-Host "Git: $(& 'C:\Program Files\Git\cmd\git.exe' --version 2>&1)"

# STEP 3 — Git LFS
Write-Host ''
Write-Host '--- STEP 3: Git LFS ---'
$lfs = & 'C:\Program Files\Git\cmd\git.exe' lfs version 2>&1
if ($lfs -like '*git-lfs*') {
  Write-Host "Git LFS: $lfs"
} else {
  choco install git-lfs -y --no-progress
  & 'C:\Program Files\Git\cmd\git.exe' lfs install --system 2>&1 | Out-Null
  Write-Host 'Git LFS: installed'
}

# STEP 4 — jq
Write-Host ''
Write-Host '--- STEP 4: jq ---'
New-Item -ItemType Directory -Path $TOOLS_DIR -Force | Out-Null
if (Test-Path "$TOOLS_DIR\jq.exe") {
  Write-Host "jq: already installed"
} else {
  Invoke-WebRequest -Uri 'https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-windows-amd64.exe' -OutFile "$TOOLS_DIR\jq.exe"
  Write-Host 'jq: installed'
}
Add-ToSystemPath $TOOLS_DIR
Write-Host "jq: $(& "$TOOLS_DIR\jq.exe" --version 2>&1)"

# =========================================================
# STEP 5 — psql
# FIX: Copy ALL DLLs from PostgreSQL bin folder
# =========================================================
Write-Host ''
Write-Host '--- STEP 5: PostgreSQL client (psql) ---'
if (Test-Path "$TOOLS_DIR\psql.exe") {
  Write-Host 'psql: already installed'
} else {
  Write-Host 'psql: installing via chocolatey...'
  choco install postgresql --params '/Password:postgres' -y --no-progress 2>&1 | Out-Null

  $pgDir = Get-ChildItem 'C:\Program Files\PostgreSQL' -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1

  if ($pgDir) {
    $bin = "$($pgDir.FullName)\bin"
    Write-Host "Found PostgreSQL at: $($pgDir.FullName)"
    
    # FIX: Copy ALL DLLs, not just selected ones
    Write-Host "Copying ALL DLLs from $bin..."
    Get-ChildItem $bin -Filter "*.dll" | ForEach-Object {
      Copy-Item $_.FullName "$TOOLS_DIR\" -Force
      Write-Host "  Copied: $($_.Name)"
    }
    
    # Copy psql.exe
    Copy-Item "$bin\psql.exe" "$TOOLS_DIR\" -Force
    Write-Host "  Copied: psql.exe"
    
    # Also copy other .exe files that might be needed
    Get-ChildItem $bin -Filter "*.exe" | ForEach-Object {
      if ($_.Name -ne "psql.exe") {
        Copy-Item $_.FullName "$TOOLS_DIR\" -Force -ErrorAction SilentlyContinue
      }
    }
    
    Write-Host "psql: installed with all dependencies"
  } else {
    Write-Host 'psql: chocolatey failed — trying direct download...'
    Invoke-WebRequest -Uri 'https://get.enterprisedb.com/postgresql/postgresql-15.6-1-windows-x64-binaries.zip' -OutFile 'C:\pg-client.zip'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory('C:\pg-client.zip', 'C:\pg-temp')
    $binDir = 'C:\pg-temp\pgsql\bin'
    Get-ChildItem $binDir -Filter "*.dll" | ForEach-Object { Copy-Item $_.FullName "$TOOLS_DIR\" -Force }
    Copy-Item "$binDir\psql.exe" "$TOOLS_DIR\" -Force
    Remove-Item 'C:\pg-client.zip','C:\pg-temp' -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host 'psql: installed via direct download'
  }
}
Write-Host "psql: $(& "$TOOLS_DIR\psql.exe" --version 2>&1)"

# STEP 6 — Folders
Write-Host ''
Write-Host '--- STEP 6: Folders ---'
$folders = @($RUNNER_DIR, "$RUNNER_DIR\_work", "$RUNNER_DIR\project-state\local", $TOOLS_DIR)
foreach ($f in $folders) {
  if (-not (Test-Path $f)) {
    New-Item -ItemType Directory -Path $f -Force | Out-Null
    Write-Host "Created: $f"
  } else {
    Write-Host "Exists:  $f"
  }
}

# STEP 7 — Ignition permissions
Write-Host ''
Write-Host '--- STEP 7: Ignition Permissions ---'
if (Test-Path $PERMS_FLAG) {
  Write-Host 'Permissions: already set - skipping'
} else {
  $ignPaths = @(
    'C:\Program Files\Inductive Automation\Ignition\data\projects',
    'C:\Program Files\Inductive Automation\Ignition\data\config',
    $RUNNER_DIR,
    $TOOLS_DIR
  )
  foreach ($path in $ignPaths) {
    if (Test-Path $path) {
      icacls $path /grant 'NETWORK SERVICE:(OI)(CI)F' /T 2>&1 | Out-Null
      icacls $path /grant 'BUILTIN\Users:(OI)(CI)F' /T 2>&1 | Out-Null
      Write-Host "Permission set: $path"
    } else {
      Write-Host "Not found yet: $path"
    }
  }
  New-Item -ItemType File -Path $PERMS_FLAG -Force | Out-Null
  Write-Host 'Permission flag created'
}

# STEP 8 — Download runner
Write-Host ''
Write-Host '--- STEP 8: GitHub Actions Runner ---'
if (Test-Path "$RUNNER_DIR\config.cmd") {
  Write-Host 'Runner: already downloaded'
} else {
  Invoke-WebRequest -Uri 'https://github.com/actions/runner/releases/download/v2.334.0/actions-runner-win-x64-2.334.0.zip' -OutFile "$RUNNER_DIR\runner.zip"
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [System.IO.Compression.ZipFile]::ExtractToDirectory("$RUNNER_DIR\runner.zip", $RUNNER_DIR)
  Remove-Item "$RUNNER_DIR\runner.zip" -Force
  Write-Host 'Runner: downloaded'
}

# STEP 9 — Configure runner
Write-Host ''
Write-Host '--- STEP 9: Runner Configuration ---'
$svc = Get-Service -Name 'actions.runner.*' -ErrorAction SilentlyContinue
if ($svc) {
  Write-Host "Runner service: $($svc.Status) - already configured"
  if ($svc.Status -ne 'Running') {
    Start-Service -Name 'actions.runner.*'
    Write-Host 'Runner service: started'
  }
} elseif (Test-Path "$RUNNER_DIR\.runner") {
  Write-Host 'Runner: already configured — starting service...'
  Set-Location $RUNNER_DIR
  & "$RUNNER_DIR\svc.cmd" start 2>&1 | Out-Null
} else {
  Write-Host ''
  Write-Host 'Runner needs token to configure.'
  Write-Host ''
  Write-Host 'Get token from:'
  Write-Host "  $GITHUB_REPO/settings/actions/runners/new?runnerOs=windows"
  Write-Host ''
  $token = Read-Host 'Enter Runner Token (or press Enter to skip)'

  if (-not [string]::IsNullOrEmpty($token)) {
    $name = Read-Host "Enter Runner Name (press Enter for $env:COMPUTERNAME)"
    if ([string]::IsNullOrEmpty($name)) { $name = $env:COMPUTERNAME }

    Set-Location $RUNNER_DIR
    & "$RUNNER_DIR\config.cmd" --url $GITHUB_REPO --token $token --name $name --labels 'windows' --runasservice --windowslogonaccount 'NT AUTHORITY\NETWORK SERVICE' --unattended
    Write-Host 'Runner: configured and service started'
  } else {
    Write-Host 'Skipped — configure manually later'
  }
}

# Create setup complete flag
New-Item -ItemType File -Path $SETUP_FLAG -Force | Out-Null

# VERIFY
Write-Host ''
Write-Host '=========================================='
Write-Host 'Verification'
Write-Host '=========================================='
Write-Host "Git:       $(Test-Path 'C:\Program Files\Git\cmd\git.exe')"
Write-Host "Git LFS:   $((& 'C:\Program Files\Git\cmd\git.exe' lfs version 2>&1) -like '*git-lfs*')"
Write-Host "jq:        $(Test-Path "$TOOLS_DIR\jq.exe")"
Write-Host "psql:      $(Test-Path "$TOOLS_DIR\psql.exe")"
Write-Host "Ignition:  $(Test-Path 'C:\Program Files\Inductive Automation\Ignition\data\projects')"
Write-Host "PermsFlag: $(Test-Path $PERMS_FLAG)"
Write-Host "SetupFlag: $(Test-Path $SETUP_FLAG)"
$svc = Get-Service -Name 'actions.runner.*' -ErrorAction SilentlyContinue
if ($svc) { Write-Host "Runner:    $($svc.Status)" } else { Write-Host 'Runner:    not configured' }
$syspath = [System.Environment]::GetEnvironmentVariable('PATH', 'Machine')
Write-Host "Git PATH:  $($syspath -like '*Git\cmd*')"
Write-Host "Tools PATH:$($syspath -like '*tools*')"
Write-Host ''
Write-Host '=========================================='
Write-Host 'Setup Complete'
Write-Host '=========================================='
