<#
.SYNOPSIS
  Time clean and incremental cargo builds in a throw-away target directory.
.EXAMPLE
  pwsh -NoProfile -File measure-build.ps1 -ProjectPath . -TouchFile src\lib.rs -Runs 3
  pwsh -NoProfile -File measure-build.ps1 -ProjectPath . -Package my-crate -TouchFile crates\my-crate\src\lib.rs -Runs 3
#>
[CmdletBinding()]
param(
    [string]$ProjectPath = (Get-Location).Path,
    [string]$Package = '',
    [string]$CargoProfile = 'dev',
    [string]$Toolchain = '',
    [string]$TouchFile = '',
    [ValidateRange(1, 20)][int]$Runs = 3,
    [string]$CargoConfig = '',
    [switch]$Json
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'

if (-not (Test-Path -LiteralPath (Join-Path $ProjectPath 'Cargo.toml'))) { Write-Output "ERROR: no Cargo.toml in $ProjectPath"; exit 2 }
$root = (Resolve-Path -LiteralPath $ProjectPath).ProviderPath
$touch = $null
if ($TouchFile) {
    $touch = if ([System.IO.Path]::IsPathRooted($TouchFile)) { $TouchFile } else { Join-Path $root $TouchFile }
    if (-not (Test-Path -LiteralPath $touch -PathType Leaf)) { Write-Output "ERROR: not found: $touch"; exit 2 }
}
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('rwco-measure-' + [guid]::NewGuid().ToString('N'))
$base = @()
if ($Toolchain) { $base += "+$Toolchain" }
$base += @('build', '--profile', $CargoProfile, '--target-dir', $tmp)
if ($Package) { $base += @('-p', $Package) }
if ($CargoConfig) { $base += @('--config', $CargoConfig) }

function Invoke-Build {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $out = & cargo @base 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $sw.Stop()
    if ($code -ne 0) { throw "cargo failed ($code):`n$(@($out | Select-Object -Last 15) -join "`n")" }
    [math]::Round($sw.Elapsed.TotalSeconds, 2)
}
function Get-Median($Values) {
    $s = @($Values | Sort-Object)
    $n = $s.Count
    $mid = [int][math]::Floor($n / 2)
    if ($n % 2) { $s[$mid] } else { [math]::Round(($s[$mid - 1] + $s[$mid]) / 2, 2) }
}

$stamp = $null
$failure = $null
$clean = @(); $incr = @()
Push-Location -LiteralPath $root
try {
    for ($i = 0; $i -lt $Runs; $i++) {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        $clean += Invoke-Build
    }
    if ($touch) {
        $stamp = (Get-Item -LiteralPath $touch).LastWriteTimeUtc
        for ($i = 0; $i -lt $Runs; $i++) {
            $nextTime = [DateTime]::UtcNow.AddSeconds(($i + 1) * 2)
            if ($nextTime -le $stamp) { $nextTime = $stamp.AddSeconds(($i + 1) * 2) }
            (Get-Item -LiteralPath $touch).LastWriteTimeUtc = $nextTime
            $incr += Invoke-Build
        }
    }
} catch {
    $failure = $_.Exception.Message
} finally {
    if ($null -ne $stamp -and $touch -and (Test-Path -LiteralPath $touch)) {
        (Get-Item -LiteralPath $touch).LastWriteTimeUtc = $stamp
    }
    Pop-Location
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failure) { Write-Output "ERROR: $failure"; exit 1 }

$report = [ordered]@{
    profile = $CargoProfile; package = $Package; toolchain = $Toolchain; config = $CargoConfig; runs = $Runs
    clean_seconds = $clean; clean_median = (Get-Median $clean)
}
if ($incr.Count) {
    $report['incremental_seconds'] = $incr
    $report['incremental_median'] = (Get-Median $incr)
}
if ($Json) { [pscustomobject]$report | ConvertTo-Json }
else {
    Write-Output "clean       median $($report['clean_median'])s  runs: $($clean -join ', ')"
    if ($incr.Count) { Write-Output "incremental median $($report['incremental_median'])s  runs: $($incr -join ', ')" }
}
exit 0
