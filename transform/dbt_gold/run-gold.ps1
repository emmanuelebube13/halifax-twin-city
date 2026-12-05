<#
.SYNOPSIS
  Build and test the Halifax Digital Twin Silver-to-Gold Kimball star schema (dbt).

.DESCRIPTION
  Locates an existing dbt.exe virtual environment or creates C:\halifax-twin-data\venvs\dbt
  with Python 3.12 and requirements.txt. Copies profiles.example.yml to profiles.yml when
  missing, sets DBT_PROFILES_DIR, clears PGOPTIONS so writes to the gold schema succeed,
  and runs dbt run followed by dbt test.

.EXAMPLE
  .\run-gold.ps1
  .\run-gold.ps1 -FullRefresh
  .\run-gold.ps1 -Select fact_stop_arrival
  .\run-gold.ps1 -DocsGenerate
#>
param(
    [switch]$FullRefresh,
    [string]$Select = "",
    [switch]$DocsGenerate
)

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

function Resolve-DbtExecutable {
    $candidates = @(
        (Join-Path $PSScriptRoot ".venv\Scripts\dbt.exe"),
        "C:\halifax-twin-data\venvs\dbt\Scripts\dbt.exe",
        "C:\halifax-twin-data\worktrees\release\transform\dbt\.venv\Scripts\dbt.exe",
        "C:\halifax-twin-data\worktrees\deliverables\transform\dbt\.venv\Scripts\dbt.exe"
    )
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            return $candidate
        }
    }

    if (-not (Get-Command py -ErrorAction SilentlyContinue)) {
        throw "No dbt.exe found and the py launcher is missing. Install Python 3.12."
    }

    $venvDir = "C:\halifax-twin-data\venvs\dbt"
    $venvParent = Split-Path $venvDir -Parent
    New-Item -ItemType Directory -Force $venvParent | Out-Null
    Write-Host "Creating dbt virtual environment at $venvDir with Python 3.12"
    & py -3.12 -m venv $venvDir
    if ($LASTEXITCODE -ne 0) {
        throw "Could not create virtual environment at $venvDir."
    }

    $pyExe = Join-Path $venvDir "Scripts\python.exe"
    $reqPath = Join-Path $PSScriptRoot "requirements.txt"
    & $pyExe -m pip install --disable-pip-version-check -q --upgrade pip
    & $pyExe -m pip install --disable-pip-version-check -q -r $reqPath
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to install dbt requirements from $reqPath."
    }

    $dbtPath = Join-Path $venvDir "Scripts\dbt.exe"
    if (-not (Test-Path $dbtPath)) {
        throw "dbt.exe was not found after installing requirements."
    }
    return $dbtPath
}

$dbtExe = Resolve-DbtExecutable

if (-not $env:DBT_PROFILES_DIR) {
    $profilesPath = Join-Path $PSScriptRoot "profiles.yml"
    if (-not (Test-Path $profilesPath)) {
        Copy-Item (Join-Path $PSScriptRoot "profiles.example.yml") $profilesPath
    }
    $env:DBT_PROFILES_DIR = $PSScriptRoot
}

# Clear read-only session options inherited from the DQ runner.
Remove-Item Env:PGOPTIONS -ErrorAction SilentlyContinue

$runArgs = @("run")
if ($FullRefresh) { $runArgs += "--full-refresh" }
if ($Select) { $runArgs += @("--select", $Select) }

$testArgs = @("test")
if ($Select) { $testArgs += @("--select", $Select) }

$ErrorActionPreference = "Continue"
try {
    & $dbtExe @runArgs
    $runCode = $LASTEXITCODE
    if ($runCode -ne 0) {
        exit $runCode
    }

    & $dbtExe @testArgs
    $testCode = $LASTEXITCODE
    if ($testCode -ne 0) {
        exit $testCode
    }

    if ($DocsGenerate) {
        & $dbtExe docs generate
        $docsCode = $LASTEXITCODE
        if ($docsCode -ne 0) {
            exit $docsCode
        }
    }
} finally {
    $ErrorActionPreference = "Stop"
}

exit 0
