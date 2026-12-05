<#
.SYNOPSIS
  Refreshes the Halifax Digital Twin Gold Kimball star schema using transform\dbt_gold\run-gold.ps1.

.DESCRIPTION
  Runs transform\dbt_gold\run-gold.ps1 under an exclusive lockfile so two refreshes cannot
  overlap, and writes timestamped output to <data>\logs\gold_refresh_<yyyy-MM-dd>.log
  (Halifax time).

  Database: halifax_twin on localhost:5433 (password via %APPDATA%\postgresql\pgpass.conf).
  Data folder: HALIFAX_TWIN_DATA_DIR (default C:\halifax-twin-data).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\gold-refresh.ps1
  powershell -ExecutionPolicy Bypass -File scripts\gold-refresh.ps1 -FullRefresh
  powershell -ExecutionPolicy Bypass -File scripts\gold-refresh.ps1 -Select fact_stop_arrival
#>
param(
    [switch]$FullRefresh,
    [string]$Select = "",
    [switch]$DocsGenerate
)

$ErrorActionPreference = "Stop"
$repo = Split-Path $PSScriptRoot -Parent
$goldRunner = Join-Path $repo "transform\dbt_gold\run-gold.ps1"
$dataDir = if ($env:HALIFAX_TWIN_DATA_DIR) { $env:HALIFAX_TWIN_DATA_DIR } else { "C:\halifax-twin-data" }
$logs = Join-Path $dataDir "logs"
New-Item -ItemType Directory -Force $logs | Out-Null

$halifaxZone = [System.TimeZoneInfo]::FindSystemTimeZoneById("Atlantic Standard Time")
function Get-HalifaxNow { [System.TimeZoneInfo]::ConvertTimeFromUtc([DateTime]::UtcNow, $halifaxZone) }
$log = Join-Path $logs ("gold_refresh_{0}.log" -f (Get-HalifaxNow).ToString("yyyy-MM-dd"))

function Write-Log([string]$Message) {
    $line = "{0} {1}" -f (Get-HalifaxNow).ToString("HH:mm:ss"), $Message
    Write-Host $line
    Add-Content -Path $log -Value $line -Encoding utf8
}

$lockPath = Join-Path $logs "gold_refresh.lock"
$lockStream = $null
try {
    $lockStream = [System.IO.File]::Open(
        $lockPath,
        [System.IO.FileMode]::OpenOrCreate,
        [System.IO.FileAccess]::ReadWrite,
        [System.IO.FileShare]::None
    )
} catch {
    Write-Log "Another gold refresh is running (lockfile held: $lockPath). Nothing to do."
    exit 0
}

$exitCode = 1
try {
    Write-Log "Gold refresh started from $repo"
    if (-not (Test-Path $goldRunner)) {
        throw "Runner script not found: $goldRunner"
    }

    $runnerArgs = @{}
    if ($FullRefresh) { $runnerArgs["FullRefresh"] = $true }
    if ($Select) { $runnerArgs["Select"] = $Select }
    if ($DocsGenerate) { $runnerArgs["DocsGenerate"] = $true }

    $ErrorActionPreference = "Continue"
    try {
        & $goldRunner @runnerArgs 2>&1 | ForEach-Object {
            $text = if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
            Write-Host $text
            Add-Content -Path $log -Value $text -Encoding utf8
        }
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = "Stop"
    }

    if ($exitCode -eq 0) {
        Write-Log "Gold refresh finished successfully"
    } else {
        Write-Log "Gold refresh finished with failures (exit code $exitCode); see lines above"
    }
} catch {
    Write-Log "Gold refresh could not run: $($_.Exception.Message)"
    $exitCode = 1
} finally {
    if ($null -ne $lockStream) {
        $lockStream.Dispose()
    }
}

exit $exitCode
