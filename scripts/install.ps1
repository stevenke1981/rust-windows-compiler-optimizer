<#
.SYNOPSIS
  Install this skill for Claude Code, Codex and Antigravity (agy).
.EXAMPLE
  pwsh -NoProfile -File scripts\install.ps1 -Agent all -DryRun
#>
[CmdletBinding()]
param(
    [string]$Agent = 'all',
    [string]$HomePath = $env:USERPROFILE,
    [switch]$DryRun
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$name = 'rust-windows-compiler-optimizer'
$source = Split-Path -Parent $PSScriptRoot
$items = 'SKILL.md', 'LICENSE', 'references', 'scripts', 'assets'
$targets = [ordered]@{
    claude = Join-Path $HomePath '.claude\skills'
    codex  = Join-Path $HomePath '.codex\skills'
    agy    = Join-Path $HomePath '.gemini\config\skills'
}
$wanted = if ($Agent -eq 'all') { @($targets.Keys) } else { @($Agent -split ',' | ForEach-Object { $_.Trim().ToLower() }) }
foreach ($w in $wanted) {
    if (-not $targets.Contains($w)) { Write-Output "ERROR: unknown agent '$w'. Use: $(@($targets.Keys) -join ', ') or all"; exit 2 }
}

function Get-Manifest($Root) {
    $full = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\')
    foreach ($i in $items) {
        Get-ChildItem -LiteralPath (Join-Path $full $i) -Recurse -File | ForEach-Object {
            '{0} {1}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash, $_.FullName.Substring($full.Length + 1)
        }
    }
}

$expected = @(Get-Manifest $source | Sort-Object)
foreach ($w in $wanted) {
    $dest = Join-Path $targets[$w] $name
    if ([System.IO.Path]::GetFullPath($dest).TrimEnd('\') -eq [System.IO.Path]::GetFullPath($source).TrimEnd('\')) {
        Write-Output "[$w] running from the installed copy; skipped"; continue
    }
    $exists = Test-Path -LiteralPath $dest
    if ($exists) {
        $item = Get-Item -LiteralPath $dest -Force
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { Write-Output "ERROR: [$w] $dest is a link; remove it yourself first"; exit 1 }
        # Replacing a git clone could hide commits, so leave that decision to the owner.
        if (Test-Path -LiteralPath (Join-Path $dest '.git')) { Write-Output "ERROR: [$w] $dest is a git clone; use git pull there"; exit 1 }
    }
    if ($DryRun) {
        $verb = if ($exists) { 'replace (with backup)' } else { 'create' }
        Write-Output "[$w] would $verb $dest"; continue
    }
    [void](New-Item -ItemType Directory -Force -Path $targets[$w])
    if ($exists) {
        # Backups live outside the skills directory so no agent loads them twice.
        $backup = Join-Path $HomePath ".agents\skill-backups\$name-$w-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')"
        [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backup))
        Move-Item -LiteralPath $dest -Destination $backup
        Write-Output "[$w] backup: $backup"
    }
    [void](New-Item -ItemType Directory -Path $dest)
    foreach ($i in $items) { Copy-Item -LiteralPath (Join-Path $source $i) -Destination $dest -Recurse }
    if (Compare-Object $expected @(Get-Manifest $dest | Sort-Object)) { Write-Output "ERROR: [$w] verification failed: $dest"; exit 1 }
    Write-Output "[$w] installed and verified ($($expected.Count) files): $dest"
}
exit 0
