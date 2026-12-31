# Compiles and executes all Windows C++ runner unit tests (app/windows/runner/*_test.cpp) using MSVC cl.exe.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tools/qa/run_win_runner_tests.ps1 [-Optional]
# With -Optional: exits 0 (with a skip note) if MSVC cl.exe / Visual Studio Build Tools are not installed.
param(
    [switch]$Optional
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$runnerDir = Join-Path $root 'app\windows\runner'
$buildDir = Join-Path $root 'dist\check\win-runner-tests'
New-Item -ItemType Directory -Force $buildDir | Out-Null

$vcvars = $null
$cl = Get-Command cl.exe -ErrorAction SilentlyContinue
if (-not $cl) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
        if ($vs) {
            $cand = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
            if (Test-Path $cand) { $vcvars = $cand }
        }
    }
    if (-not $vcvars) {
        if ($Optional) {
            Write-Host 'SKIP: MSVC cl.exe not available'
            exit 0
        }
        Write-Error 'MSVC cl.exe not found (install Visual Studio C++ Build Tools)'
        exit 1
    }
}

$tests = Get-ChildItem -Path $runnerDir -Filter '*_test.cpp' | Sort-Object Name
if ($tests.Count -eq 0) {
    Write-Error "No *_test.cpp files found in $runnerDir"
    exit 1
}

$cmdLines = New-Object System.Collections.Generic.List[string]
$cmdLines.Add('@echo off')
if ($vcvars) {
    $cmdLines.Add("call `"$vcvars`" >nul")
    $cmdLines.Add('if errorlevel 1 exit /b 1')
}
foreach ($t in $tests) {
    $stem = [IO.Path]::GetFileNameWithoutExtension($t.Name)
    $exe = Join-Path $buildDir "$stem.exe"
    $obj = Join-Path $buildDir "$stem.obj"
    $libs = if ($stem -eq 'cloak_cap_test') { 'dwmapi.lib user32.lib' } elseif ($stem -eq 'tray_icon_test') { 'user32.lib shell32.lib' } else { '' }
    $cmdLines.Add("echo [BUILD] $($t.Name)")
    $cmdLines.Add("cl /nologo /EHsc /W4 /WX /std:c++17 /I`"$runnerDir`" /Fo`"$obj`" /Fe`"$exe`" `"$($t.FullName)`" $libs")
    $cmdLines.Add('if errorlevel 1 exit /b 1')
    $cmdLines.Add("echo [RUN] $stem.exe")
    $cmdLines.Add("`"$exe`"")
    $cmdLines.Add('if errorlevel 1 exit /b 1')
}

$bat = Join-Path $buildDir 'run_all.bat'
[IO.File]::WriteAllLines($bat, $cmdLines, [Text.ASCIIEncoding]::new())
& cmd.exe /c "`"$bat`""
$code = $LASTEXITCODE
if ($code -ne 0) {
    Write-Error "Windows C++ runner tests failed (exit $code)"
    exit $code
}
Write-Host "PASS: $($tests.Count) Windows C++ runner tests passed"
exit 0
