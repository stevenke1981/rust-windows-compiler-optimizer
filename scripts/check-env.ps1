<#
.SYNOPSIS
  Read-only check of a Windows Rust build environment. Installs and changes nothing.
.NOTES
  ASCII only on purpose: Windows PowerShell 5.1 misreads BOM-less UTF-8.
  Exit code: 0 = all required checks pass, 1 = a required check failed.
#>
[CmdletBinding()]
param(
    [string]$ProjectPath = (Get-Location).Path,
    [switch]$Smoke,
    [switch]$Json
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'
# Never let a rust-toolchain.toml trigger a download from this read-only check.
$savedAuto = $env:RUSTUP_AUTO_INSTALL
$env:RUSTUP_AUTO_INSTALL = '0'

$results = New-Object System.Collections.ArrayList
function Add-Result($Status, $Name, $Detail, $Fix = '') {
    [void]$results.Add([pscustomobject]@{ status = $Status; check = $Name; detail = "$Detail"; fix = "$Fix" })
}
function Test-Tool($Name) { $null -ne (Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue) }
function Invoke-Tool($Exe, [string[]]$ToolArgs) {
    $out = & $Exe @ToolArgs 2>&1 | ForEach-Object { "$_" }
    [pscustomobject]@{ code = $LASTEXITCODE; text = (@($out) -join "`n").Trim() }
}

try {
    # PROCESSOR_ARCHITEW6432 is set when a 32-bit shell runs on 64-bit Windows.
    $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $cpu = if ($arch -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
    $triple = "$cpu-pc-windows-msvc"
    Add-Result INFO 'target' $triple

    $projectOk = Test-Path -LiteralPath $ProjectPath -PathType Container
    if ($projectOk) {
        $ProjectPath = (Resolve-Path -LiteralPath $ProjectPath).ProviderPath
    } else {
        Add-Result FAIL 'project path' "not found: $ProjectPath"
    }

    # --- Rust toolchains (required) ---
    foreach ($t in 'rustup', 'cargo', 'rustc') {
        if (Test-Tool $t) { Add-Result PASS $t (Get-Command $t -CommandType Application | Select-Object -First 1).Source }
        else { Add-Result FAIL $t 'not on PATH' 'Install rustup from https://rustup.rs' }
    }
    $msvcTc = $null; $sysroot = $null
    $installed = @()
    if ((Test-Tool 'rustup') -and (Test-Tool 'rustc')) {
        $installed = @((Invoke-Tool 'rustup' @('toolchain', 'list')).text -split "`n" | ForEach-Object { ($_ -split '\s+')[0] } | Where-Object { $_ })
        if ($projectOk) { Push-Location -LiteralPath $ProjectPath }
        try { $vv = Invoke-Tool 'rustc' @('-vV') } finally { if ($projectOk) { Pop-Location } }
        if ($vv.code -eq 0 -and $vv.text -match '(?m)^host:\s*(\S+)') {
            $hostTriple = $Matches[1]
            $rel = if ($vv.text -match '(?m)^release:\s*(\S+)') { $Matches[1] } else { '?' }
            if ($hostTriple -like '*-windows-msvc') { Add-Result PASS 'active host' "$hostTriple ($rel)" }
            else { Add-Result WARN 'active host' "$hostTriple ($rel): [target.$triple] settings are silently ignored" "Use: cargo +stable-$triple build" }
        } else { Add-Result FAIL 'active host' $vv.text 'Check rust-toolchain.toml or rustup default' }

        $candidates = @("stable-$triple") + @($installed | Where-Object { $_ -like "*-$triple" -and $_ -notlike 'nightly*' } | Sort-Object -Descending)
        $msvcTc = $candidates | Where-Object { $installed -contains $_ } | Select-Object -First 1
        if ($msvcTc) {
            Add-Result PASS 'msvc toolchain' "$msvcTc : $((Invoke-Tool 'rustc' @("+$msvcTc", '-V')).text)"
            $sysroot = (Invoke-Tool 'rustc' @("+$msvcTc", '--print', 'sysroot')).text
        } else { Add-Result FAIL 'msvc toolchain' "none installed for $triple" "rustup toolchain install stable-$triple" }
    }

    # --- MSVC tools and SDK (required) ---
    $pf86 = ${env:ProgramFiles(x86)}
    $vswhere = if ($pf86) { Join-Path $pf86 'Microsoft Visual Studio\Installer\vswhere.exe' } else { '' }
    $component = if ($cpu -eq 'aarch64') { 'Microsoft.VisualStudio.Component.VC.Tools.ARM64' } else { 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' }
    $vs = @()
    if ($vswhere -and (Test-Path -LiteralPath $vswhere)) {
        $vs = @((Invoke-Tool $vswhere @('-all', '-products', '*', '-requires', $component, '-property', 'installationPath')).text -split "`n" | Where-Object { $_ })
    }
    if ($vs.Count) { Add-Result PASS 'VC tools' ($vs -join '; ') }
    else { Add-Result FAIL 'VC tools' "$component not found" 'Install VS Build Tools: Desktop development with C++' }

    $sdkArch = if ($cpu -eq 'aarch64') { 'arm64' } else { 'x64' }
    $sdks = @()
    if ($pf86) {
        $sdks = @(Get-ChildItem -Path (Join-Path $pf86 "Windows Kits\10\Lib\*\um\$sdkArch\kernel32.lib") -ErrorAction SilentlyContinue | ForEach-Object { $_.Directory.Parent.Parent.Name })
    }
    if ($sdks.Count) { Add-Result PASS 'Windows SDK' ($sdks -join ', ') }
    else { Add-Result FAIL 'Windows SDK' 'kernel32.lib not found' 'Add a Windows SDK in Visual Studio Installer' }

    # --- Faster dev builds / release tools (optional) ---
    if ($sysroot) {
        $bin = Join-Path $sysroot "lib\rustlib\$triple\bin"
        if (Test-Path -LiteralPath (Join-Path $bin 'rust-lld.exe')) { Add-Result PASS 'rust-lld' 'bundled with the MSVC toolchain' }
        else { Add-Result WARN 'rust-lld' 'missing from sysroot' "rustup update stable-$triple" }
        if (Test-Path -LiteralPath (Join-Path $bin 'llvm-profdata.exe')) { Add-Result PASS 'llvm-tools' 'llvm-profdata present' }
        else { Add-Result INFO 'llvm-tools' 'not installed (needed for PGO only)' "rustup component add llvm-tools --toolchain $msvcTc" }
        if ($cpu -eq 'x86_64') {
            $cfg = Invoke-Tool 'rustc' @("+$msvcTc", '--print', 'cfg', '--target', $triple, '-Ctarget-cpu=native')
            $need = 'avx2', 'bmi1', 'bmi2', 'f16c', 'fma', 'lzcnt', 'movbe'
            $miss = @($need | Where-Object { $cfg.text -notmatch ('target_feature="' + $_ + '"') })
            if ($cfg.code -ne 0) { Add-Result INFO 'x86-64-v3' 'could not be determined' }
            elseif ($miss.Count) { Add-Result INFO 'x86-64-v3' "this CPU lacks: $($miss -join ', ')" }
            else { Add-Result INFO 'x86-64-v3' 'supported by this CPU (says nothing about end users)' }
        }
    }
    foreach ($pair in @(
            @('sccache', 'cross-project caching', 'cargo install sccache --locked'),
            @('cargo-pgo', 'PGO', 'cargo install cargo-pgo --locked'),
            @('cargo-asm', 'assembly inspection', 'cargo install cargo-show-asm --locked'))) {
        if (Test-Tool $pair[0]) { Add-Result PASS $pair[0] 'available' }
        else { Add-Result INFO $pair[0] "not installed (optional: $($pair[1]))" $pair[2] }
    }
    if ($cpu -eq 'x86_64') {
        $nightly = $installed | Where-Object { $_ -like "nightly*-$triple" } | Select-Object -First 1
        $clif = $false
        if ($nightly) { $clif = (Invoke-Tool 'rustup' @('component', 'list', '--installed', '--toolchain', $nightly)).text -match 'rustc-codegen-cranelift' }
        if ($clif) { Add-Result PASS 'cranelift' "available on $nightly" }
        else { Add-Result INFO 'cranelift' 'not installed (optional, nightly only)' "rustup component add rustc-codegen-cranelift-preview --toolchain nightly-$triple" }
    } else { Add-Result INFO 'cranelift' 'no rustup component for ARM64 Windows' }

    # --- Configuration traps ---
    foreach ($v in 'RUSTFLAGS', 'CARGO_ENCODED_RUSTFLAGS') {
        if ([Environment]::GetEnvironmentVariable($v)) { Add-Result WARN $v 'set: replaces rustflags from every config file' "Remove-Item Env:$v" }
    }
    if ($env:CARGO_TARGET_DIR) { Add-Result INFO 'CARGO_TARGET_DIR' $env:CARGO_TARGET_DIR }

    $configs = New-Object System.Collections.ArrayList
    $dirs = New-Object System.Collections.ArrayList
    if ($projectOk) {
        $d = New-Object System.IO.DirectoryInfo $ProjectPath
        while ($d) { [void]$dirs.Add((Join-Path $d.FullName '.cargo')); $d = $d.Parent }
    }
    $cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
    [void]$dirs.Add($cargoHome)
    foreach ($dir in $dirs) {
        # Cargo prefers the extension-less "config" when both exist.
        foreach ($f in 'config', 'config.toml') {
            $p = Join-Path $dir $f
            if (Test-Path -LiteralPath $p -PathType Leaf) {
                if ($configs -notcontains $p) { [void]$configs.Add($p) }
                break
            }
        }
    }
    foreach ($c in $configs) {
        $body = (@(Get-Content -LiteralPath $c) | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
        Add-Result INFO 'cargo config' $c
        if ($body -match 'fuse-ld') { Add-Result WARN 'cargo config' "${c}: -fuse-ld is ignored by MSVC link.exe (LNK4044)" 'Use linker = "rust-lld"' }
        if ($body -match 'target-cpu=native') { Add-Result WARN 'cargo config' "${c}: target-cpu=native is unsafe for public releases" }
        $wrap = [regex]::Match($body, '(?m)^\s*(?:build\.)?rustc-wrapper\s*=\s*["'']([^"'']+)["'']')
        if ($wrap.Success -and -not (Test-Tool $wrap.Groups[1].Value)) {
            Add-Result FAIL 'cargo config' "${c}: rustc-wrapper '$($wrap.Groups[1].Value)' not found; every cargo build will fail" 'Install it or remove the line'
        }
        if ($body -match 'linker\s*=\s*["'']lld-link(\.exe)?["'']' -and -not (Test-Tool 'lld-link')) {
            Add-Result WARN 'cargo config' "${c}: lld-link is not on PATH" 'Use linker = "rust-lld"'
        }
    }

    # --- Machine ---
    if ($projectOk) {
        try {
            $drive = New-Object System.IO.DriveInfo ([System.IO.Path]::GetPathRoot($ProjectPath))
            $free = [math]::Round($drive.AvailableFreeSpace / 1GB, 1)
            $st = if ($free -lt 10) { 'WARN' } else { 'INFO' }
            Add-Result $st 'disk' "$($drive.Name) $($drive.DriveFormat), $free GB free"
        } catch { Add-Result INFO 'disk' 'not a local drive' }
    }
    $long = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction SilentlyContinue
    $longOn = $long -and $long.LongPathsEnabled -eq 1
    Add-Result INFO 'long paths' $(if ($longOn) { 'enabled' } else { 'disabled; keep project paths short' })

    # --- Real compile ---
    if ($Smoke) {
        if (-not $msvcTc) { Add-Result FAIL 'smoke build' 'no MSVC toolchain' }
        else {
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('rwco-' + [guid]::NewGuid().ToString('N'))
            [void](New-Item -ItemType Directory -Path $tmp)
            try {
                $src = Join-Path $tmp 'smoke.rs'
                [System.IO.File]::WriteAllText($src, 'fn main() { println!("rwco-ok"); }')
                foreach ($mode in 'default linker', 'rust-lld') {
                    $exe = Join-Path $tmp (($mode -replace '\W', '-') + '.exe')
                    $a = @("+$msvcTc", '--edition', '2021', '--target', $triple, '-o', $exe)
                    if ($mode -eq 'rust-lld') { $a += '-Clinker=rust-lld' }
                    $b = Invoke-Tool 'rustc' ($a + $src)
                    $ran = if ($b.code -eq 0) { (Invoke-Tool $exe @()).text } else { '' }
                    if ($ran -eq 'rwco-ok') { Add-Result PASS "smoke: $mode" 'compiled and ran' }
                    else {
                        $sev = if ($mode -eq 'rust-lld') { 'WARN' } else { 'FAIL' }
                        Add-Result $sev "smoke: $mode" ($b.text -split "`n" | Select-Object -First 3 | Out-String).Trim()
                    }
                }
            } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
} finally {
    $env:RUSTUP_AUTO_INSTALL = $savedAuto
}

$failed = @($results | Where-Object { $_.status -eq 'FAIL' })
$warned = @($results | Where-Object { $_.status -eq 'WARN' })
if ($Json) {
    [pscustomobject]@{ ready = ($failed.Count -eq 0); failed = $failed.Count; warnings = $warned.Count; checks = $results.ToArray() } | ConvertTo-Json -Depth 4
} else {
    foreach ($r in $results) {
        Write-Output ('[{0,-4}] {1,-16} {2}' -f $r.status, $r.check, $r.detail)
        if ($r.fix -and $r.status -ne 'PASS') { Write-Output ('       fix: {0}' -f $r.fix) }
    }
    Write-Output ''
    Write-Output ('Ready: {0}  (failed {1}, warnings {2})' -f ($failed.Count -eq 0), $failed.Count, $warned.Count)
}
if ($failed.Count) { exit 1 } else { exit 0 }
