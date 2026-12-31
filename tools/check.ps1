# Pre-merge verification: analyze, language check, web compile, and test suites in one PASS/FAIL table.
# Usage: tools/check.ps1 [-Quick] [-Crawl]   (no network, no Docker; logs and json reports in dist/check)
# -Quick: full pre-push gate (ASCII, lang_check, analyze, web compile, core/platform/app tests) without ux-crawl (tag ux-crawl, about 20 minutes more).
# -Quick -Crawl: with the crawler. The full check runs everything plus the web release build.
param(
    [switch]$Quick,
    [switch]$Crawl
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$out = Join-Path $root 'dist\check'
New-Item -ItemType Directory -Force $out | Out-Null

$flutterBin = if ($env:FLUTTER_BIN) { $env:FLUTTER_BIN } else { Join-Path $env:USERPROFILE 'tools\flutter\bin' }
if (Test-Path $flutterBin) {
    $env:PATH = "$flutterBin;$env:PATH"
}

$table = New-Object System.Collections.Generic.List[object]
function Add-Row([string]$Step, [bool]$Ok, [string]$Detail) {
    $table.Add([pscustomobject]@{ Step = $Step; Result = $(if ($Ok) { 'PASS' } else { 'FAIL' }); Detail = $Detail })
}

# Runs a native command in a folder, output to a log; returns the exit code.
function Invoke-Logged([string]$Dir, [string]$Exe, [string[]]$CmdArgs, [string]$Log) {
    Push-Location $Dir
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        # UTF-8 logs (a plain *> writes UTF-16 in Windows PowerShell 5.1)
        & $Exe @CmdArgs *>&1 | ForEach-Object { "$_" } | Set-Content -Encoding utf8 $Log
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
        Pop-Location
    }
}

function Test-ChangedAscii {
    Push-Location $root
    try {
        $files = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $baseRef = $null
        try {
            foreach ($cand in @('main', 'master')) {
                & git rev-parse --verify $cand 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0) { $baseRef = $cand; break }
            }
            if ($baseRef) {
                foreach ($f in (& git diff --name-only "$baseRef...HEAD" 2>$null)) { if ($f) { [void]$files.Add($f) } }
            }
            foreach ($f in (& git diff --name-only HEAD 2>$null)) { if ($f) { [void]$files.Add($f) } }
            foreach ($f in (& git diff --name-only --cached 2>$null)) { if ($f) { [void]$files.Add($f) } }
            foreach ($f in (& git ls-files --others --exclude-standard 2>$null)) { if ($f) { [void]$files.Add($f) } }
        } finally {
            $ErrorActionPreference = $prevEap
        }
        $textExt = '\.(dart|ps1|py|md|ya?ml|txt|json|cpp|cc|c|h|hpp|cmake|tsv|sh|sql|toml)$'
        $bad = @()
        foreach ($rel in ($files | Sort-Object)) {
            $norm = $rel -replace '\\', '/'
            if ($norm -notmatch $textExt) { continue }
            if ($norm -match '^(tests/golden|data/lang)/') { continue }
            $full = Join-Path $root $rel
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
            $lines = [IO.File]::ReadAllLines($full)
            # only lines main does not have: a file this branch touches keeps main's own lines (codepage examples)
            $old = New-Object 'System.Collections.Generic.HashSet[string]'
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $tmp = $null
            try {
                if ($baseRef) {
                    $tmp = [IO.Path]::GetTempFileName()
                    & cmd /c "git show `"${baseRef}:$norm`" > `"$tmp`" 2>nul"
                    if ($LASTEXITCODE -eq 0) { foreach ($l in [IO.File]::ReadAllLines($tmp)) { [void]$old.Add($l) } }
                }
            } finally {
                if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -Force -ErrorAction SilentlyContinue $tmp }
                $ErrorActionPreference = $prevEap
            }
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($old.Contains($lines[$i])) { continue }
                foreach ($ch in $lines[$i].ToCharArray()) {
                    if ([int]$ch -gt 127) { $bad += "${norm}:$($i + 1)"; break }
                }
            }
        }
        foreach ($b in $bad) { [Console]::Error.WriteLine("non-ASCII: $b") }
        Add-Row 'ASCII (changed files)' ($bad.Count -eq 0) "$($files.Count) files, $($bad.Count) bad lines"
    } finally {
        Pop-Location
    }
}

# Pass/fail/skip counts of a json report: "name pass fail skip goldenPass goldenFail goldenSkip".
function Get-Counts([string]$Json) {
    Push-Location $root
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $line = & dart tools/qa/results.dart $Json 2>$null | Select-Object -First 1
    } finally {
        $ErrorActionPreference = $prev
        Pop-Location
    }
    $p = "$line".Split(' ')
    if ($p.Count -lt 7) { return $null }
    return [pscustomobject]@{ Pass = [int]$p[1]; Fail = [int]$p[2]; Skip = [int]$p[3]; GPass = [int]$p[4]; GFail = [int]$p[5]; GSkip = [int]$p[6] }
}

function Invoke-Suite([string]$Name, [string]$Dir, [string]$Exe, [string[]]$CmdArgs) {
    $json = Join-Path $out "$Name.json"
    if (Test-Path $json) { Remove-Item $json }
    $code = Invoke-Logged $Dir $Exe ($CmdArgs + @('--file-reporter', "json:$json")) (Join-Path $out "$Name.log")
    $c = Get-Counts $json
    if ($null -eq $c) {
        Add-Row "tests $Name" $false "no report (exit $code), see dist/check/$Name.log"
        return
    }
    # a suite that ran no test is never a pass (an empty folder, a wrong filter)
    Add-Row "tests $Name" ($code -eq 0 -and $c.Fail -eq 0 -and $c.Pass -gt 0) "$($c.Pass) passed, $($c.Fail) failed, $($c.Skip) skipped"
    $script:goldenPass += $c.GPass; $script:goldenFail += $c.GFail; $script:goldenSkip += $c.GSkip
    $script:reports += $json
}

function Find-ChromeExecutable {
    if ($env:CHROME_EXECUTABLE -and (Test-Path -LiteralPath $env:CHROME_EXECUTABLE -PathType Leaf)) {
        return $env:CHROME_EXECUTABLE
    }
    $candidates = @(
        'C:\Program Files\Google\Chrome\Application\chrome.exe',
        'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    $cmd = Get-Command chrome -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$goldenPass = 0; $goldenFail = 0; $goldenSkip = 0
$reports = @()

Test-ChangedAscii

$langCode = Invoke-Logged $root 'python' @('-I', 'tools/qa/lang_check.py', '.') (Join-Path $out 'lang-check.log')
Add-Row 'lang check' ($langCode -eq 0) "exit $langCode"

$code = Invoke-Logged (Join-Path $root 'app') 'flutter' @('analyze', '--no-fatal-infos') (Join-Path $out 'analyze-app.log')
$issues = (Select-String -Path (Join-Path $out 'analyze-app.log') -Pattern '^\s*(error|warning) ' | Measure-Object).Count
Add-Row 'analyze app' ($code -eq 0 -and $issues -eq 0) "$issues errors or warnings"

$packages = Get-ChildItem -Directory (Join-Path $root 'packages') -Filter 'rehlsw_*' | Sort-Object Name
foreach ($pkg in $packages) {
    $name = $pkg.Name -replace '^rehlsw_', ''
    $code = Invoke-Logged $pkg.FullName 'dart' @('analyze') (Join-Path $out "analyze-$name.log")
    Add-Row "analyze $name" ($code -eq 0) "exit $code"
}

$webBuildArgs = if ($Quick) {
    @('build', 'web', '--no-pub', '--no-wasm-dry-run', '-O0', '--target', 'lib/main_web.dart')
} else {
    @('build', 'web', '--no-web-resources-cdn', '--release', '--no-pub', '--target', 'lib/main_web.dart')
}
$webCode = Invoke-Logged (Join-Path $root 'app') 'flutter' $webBuildArgs (Join-Path $out 'web-compile.log')
Add-Row $(if ($Quick) { 'web compile (-O0)' } else { 'web release build' }) ($webCode -eq 0) "exit $webCode"

$chromeExe = Find-ChromeExecutable
if ($chromeExe) {
    Invoke-Suite 'web-chrome' (Join-Path $root 'app') 'flutter' @('test', '--no-pub', '--platform', 'chrome', '-r', 'failures-only', 'test/web_browser_test.dart')
} else {
    Add-Row 'tests web-chrome' $true 'skipped (Chrome not installed)'
}

foreach ($pkg in $packages) {
    $name = $pkg.Name -replace '^rehlsw_', ''
    Invoke-Suite $name $pkg.FullName 'dart' @('test', '-r', 'failures-only')
}

$appArgs = @('test', '-j', '2', '-r', 'failures-only')
if ($Quick -and -not $Crawl) { $appArgs += @('--exclude-tags', 'ux-crawl,bench') }
Invoke-Suite 'app' (Join-Path $root 'app') 'flutter' $appArgs

$winRunnerLog = Join-Path $out 'win-runner-tests.log'
$winRunnerCode = Invoke-Logged $root 'powershell' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root 'tools\qa\run_win_runner_tests.ps1'), '-Optional') $winRunnerLog
$winRunnerLast = (Get-Content $winRunnerLog -ErrorAction SilentlyContinue | Select-Object -Last 1)
Add-Row 'win runner C++ tests' ($winRunnerCode -eq 0) $(if ($winRunnerLast) { $winRunnerLast } else { "exit $winRunnerCode" })

if (-not $Quick) {
    Add-Row 'goldens (all packages)' ($goldenFail -eq 0 -and $goldenPass -gt 0) "$goldenPass passed, $goldenFail failed, $goldenSkip skipped"
}

Write-Host ''
$table | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
$failed = @($table | Where-Object { $_.Result -eq 'FAIL' }).Count
if ($failed -gt 0) {
    Write-Host "FAIL: $failed step(s)"
    exit 1
}
Write-Host 'PASS: all checks'
exit 0
