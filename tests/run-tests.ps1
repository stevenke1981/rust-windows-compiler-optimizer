# Works on PowerShell 5.1 and 7. Needs a stable Rust MSVC toolchain. Touches only a temp directory.
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$shell = (Get-Process -Id $PID).Path
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('rwco-test-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $tmp)
$script:bad = 0
function Check($Name, $Ok) { if ($Ok) { "PASS $Name" } else { $script:bad++; "FAIL $Name" } }
function Run($File, [string[]]$A) {
    # Bypass applies to this child process only; the machine policy is untouched.
    $o = & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root "scripts\$File") @A 2>&1 | ForEach-Object { "$_" }
    [pscustomobject]@{ code = $LASTEXITCODE; text = (@($o) -join "`n") }
}
function Read-Json($Text) { try { $Text | ConvertFrom-Json } catch { $null } }
$savedRustflags = $env:RUSTFLAGS
try {
    # --- skill format ---
    $md = [System.IO.File]::ReadAllText((Join-Path $root 'SKILL.md'))
    $fm = [regex]::Match($md, '\A---\r?\nname: (\S+)\r?\ndescription: (.+?)\r?\n[\s\S]*?\r?\n---')
    Check 'frontmatter name matches' ($fm.Groups[1].Value -eq 'rust-windows-compiler-optimizer')
    Check 'description <= 1024 chars' ($fm.Success -and $fm.Groups[2].Value.Length -le 1024)
    Check 'agents/openai.yaml exists' (Test-Path (Join-Path $root 'agents\openai.yaml'))
    $links = @([regex]::Matches($md, '\]\(((?:references|assets)/[^)]+)\)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    Check 'SKILL.md links resolve' ($links.Count -ge 5 -and -not ($links | Where-Object { -not (Test-Path (Join-Path $root $_)) }))
    foreach ($s in Get-ChildItem (Join-Path $root 'scripts\*.ps1')) {
        $err = $null; $tok = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($s.FullName, [ref]$tok, [ref]$err)
        Check "$($s.Name) parses" (@($err).Count -eq 0)
        Check "$($s.Name) is ASCII" (-not ([System.IO.File]::ReadAllBytes($s.FullName) | Where-Object { $_ -gt 127 }))
    }

    # --- fixture project using the shipped templates ---
    $p = Join-Path $tmp 'proj'
    [void](New-Item -ItemType Directory -Path "$p\src", "$p\.cargo")
    $toml = "[package]`nname = `"fixture`"`nversion = `"0.1.0`"`nedition = `"2021`"`n`n" + [System.IO.File]::ReadAllText("$root\assets\profiles.toml")
    [System.IO.File]::WriteAllText("$p\Cargo.toml", $toml)
    [System.IO.File]::WriteAllText("$p\src\main.rs", 'fn main() { println!("ok"); }')
    Copy-Item "$root\assets\cargo-config.toml" "$p\.cargo\config.toml"
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
    $tc = "stable-$arch-pc-windows-msvc"
    $env:RUSTFLAGS = $null
    Push-Location $p
    foreach ($prof in 'dev', 'release', 'release-max', 'profiling') {
        $o = @(& cargo "+$tc" build --profile $prof --target-dir "$tmp\t" 2>&1 | ForEach-Object { "$_" })
        Check "template profile $prof builds without warnings" ($LASTEXITCODE -eq 0 -and -not ($o -match 'warning'))
    }
    $o = (& cargo "+$tc" build -v --target-dir "$tmp\t2" 2>&1 | ForEach-Object { "$_" }) -join "`n"
    Check 'rust-lld reaches rustc' ($o -match 'linker=\S*rust-lld')
    Pop-Location

    # --- check-env ---
    $r = Run 'check-env.ps1' @('-ProjectPath', $p, '-Json', '-Smoke')
    $j = Read-Json $r.text
    Check 'check-env emits JSON' ($null -ne $j)
    if ($j) {
        Check 'check-env exit code agrees with ready' (($r.code -eq 0) -eq $j.ready)
        Check 'check-env smoke builds pass' (@($j.checks | Where-Object { $_.check -like 'smoke:*' -and $_.status -eq 'PASS' }).Count -eq 2)
        Check 'shipped template raises no config warning' (-not ($j.checks | Where-Object { $_.status -in 'WARN', 'FAIL' -and $_.check -eq 'cargo config' -and $_.detail.StartsWith($p) }))
    }
    $badp = Join-Path $tmp 'bad'
    [void](New-Item -ItemType Directory -Path "$badp\.cargo")
    [System.IO.File]::WriteAllText("$badp\.cargo\config.toml", "[build]`nrustc-wrapper = `"rwco-missing-tool`"`n[target.x86_64-pc-windows-msvc]`nrustflags = [`"-Clink-arg=-fuse-ld=lld`"]`n")
    $env:RUSTFLAGS = '-Cdebuginfo=0'
    $r = Run 'check-env.ps1' @('-ProjectPath', $badp)
    $env:RUSTFLAGS = $null
    Check 'missing rustc-wrapper fails' ($r.code -eq 1 -and $r.text -match '\[FAIL\] cargo config.*rwco-missing-tool')
    Check '-fuse-ld detected' ($r.text -match 'LNK4044')
    Check 'RUSTFLAGS detected' ($r.text -match '\[WARN\] RUSTFLAGS')
    $r = Run 'check-env.ps1' @('-ProjectPath', "$tmp\nope")
    Check 'missing project path fails cleanly' ($r.code -eq 1 -and $r.text -match '\[FAIL\] project path')

    # --- measure-build ---
    $before = (Get-Item "$p\src\main.rs").LastWriteTimeUtc
    $r = Run 'measure-build.ps1' @('-ProjectPath', $p, '-Package', 'fixture', '-Toolchain', $tc, '-TouchFile', 'src\main.rs', '-Runs', '2', '-Json')
    $j = Read-Json $r.text
    Check 'measure-build reports both medians' ($r.code -eq 0 -and $j -and $j.clean_median -gt 0 -and $j.incremental_median -gt 0)
    Check 'measure-build restores mtime' ((Get-Item "$p\src\main.rs").LastWriteTimeUtc -eq $before)
    Check 'measure-build leaves no target dir' (-not (Test-Path "$p\target"))
    [System.IO.File]::WriteAllText("$p\src\main.rs", 'fn main() { nope }')
    $r = Run 'measure-build.ps1' @('-ProjectPath', $p, '-Toolchain', $tc, '-Runs', '1')
    Check 'measure-build fails on broken code' ($r.code -eq 1 -and $r.text -match 'ERROR')

    # --- install ---
    $h = Join-Path $tmp 'home'
    $r = Run 'install.ps1' @('-HomePath', $h, '-DryRun')
    Check 'install dry run writes nothing' ($r.code -eq 0 -and -not (Test-Path $h))
    $r = Run 'install.ps1' @('-HomePath', $h)
    $four = '.claude\skills', '.codex\skills', '.gemini\config\skills', '.agents\skills'
    Check 'install to four agent directories' ($r.code -eq 0 -and -not ($four | Where-Object { -not (Test-Path "$h\$_\rust-windows-compiler-optimizer\SKILL.md") }))
    $r = Run 'install.ps1' @('-HomePath', $h, '-Agent', 'claude,codex')
    Check 'reinstall makes backups' ($r.code -eq 0 -and @(Get-ChildItem "$h\.agents\skill-backups").Count -eq 2)
    $r = Run 'install.ps1' @('-HomePath', $h, '-Agent', 'nope')
    Check 'unknown agent rejected' ($r.code -eq 2)
} finally {
    $env:RUSTFLAGS = $savedRustflags
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
"`nFailures: $script:bad"
if ($script:bad) { exit 1 } else { exit 0 }
