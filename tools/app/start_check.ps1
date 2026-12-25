# Start check without a real game (07 J10b, J1h): a recorder program built from tools/app/start_recorder.dart stands
# in for Quake 3 Arena in a fixture library. The real build then, offscreen and without input (--show=start-check),
# does Launch as the game menu does and joins a server on 127.0.0.1 as Connect does; its check launcher records every
# start, opens no link and starts no program outside the check folder. start_check.py compares what the recorder got
# with what the program planned and with the example Game Options drew. A second run does the same for a Steam game
# (links only, never opened). Shots: OUT\NAME.png, NAME-options.png.
param(
  [string]$Exe = "$PSScriptRoot\..\..\app\build\windows\x64\runner\Release\rehlsw.exe",
  [string]$Out = "$PSScriptRoot\..\..\dist\start-check",
  [string]$Skin = 'reHLSW',
  [string]$Theme = '',
  [int]$After = 12
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Exe = (Resolve-Path $Exe).Path
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$recorder = Join-Path $Out 'games\quake3\quake3.exe'
if (-not (Test-Path $recorder)) {
  New-Item -ItemType Directory -Force (Split-Path $recorder) | Out-Null
  cmd /c "dart compile exe `"$root\tools\app\start_recorder.dart`" -o `"$recorder`" 2>&1" | Out-Null
  if (-not (Test-Path $recorder)) { throw 'the recorder was not built' }
}
$data = Join-Path $Out 'data'
$tag = ($Skin + $(if ($Theme) { '-' + $Theme } else { '' })).Replace(' ', '_')
$failed = 0
try {
  foreach ($run in @(@('program', 'Quake_3_Arena'), @('steam', 'Counter-Strike_2'))) {
    $kind = $run[0]
    $name = "$tag-$kind"
    if (Test-Path $data) { Remove-Item -Recurse -Force $data }
    & python -I "$root\tools\app\bands_fixture.py" $data dark "srv.game.0=$($run[1])" history=none | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "bands_fixture.py failed for $name (exit $LASTEXITCODE)" }
    & python -I "$root\tools\app\start_check.py" fixture $data $recorder
    if ($LASTEXITCODE -ne 0) { throw "start_check.py fixture failed for $name (exit $LASTEXITCODE)" }
    foreach ($f in @("$name.starts.jsonl", "$name.record.jsonl", "$name.png", "$name-options.png")) {
      if (Test-Path (Join-Path $Out $f)) { Remove-Item -Force (Join-Path $Out $f) }
    }
    $env:REHLSW_DATA = $data
    $env:REHLSW_START_RECORD = Join-Path $Out "$name.record.jsonl"
    $look = "--skin=$($Skin.Replace(' ', '_'))" + $(if ($Theme) { " --theme=$($Theme.Replace(' ', '_'))" } else { '' })
    $appArgs = "--show=start-check $look --start-log=`"$Out\$name.starts.jsonl`" --shot=`"$Out\$name.png`" --shot-after=$After"
    $p = Start-Process -FilePath $Exe -ArgumentList $appArgs -PassThru
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt $After + 40) { Start-Sleep -Milliseconds 250; $p.Refresh() }
    if (-not $p.HasExited) { Stop-Process -Id $p.Id; "timeout: stopped pid $($p.Id)" }
    "== $name"
    & python -I "$root\tools\app\start_check.py" compare $Out $name $kind
    if ($LASTEXITCODE -ne 0) { $failed++ }
  }
  # 16 X100: Connect in a check run without --start-log (the real join flow, the recorder as the game of the library):
  # the recorder must not run; the planned start is in OUT.png.starts.jsonl
  $name = "$tag-guard"
  if (Test-Path $data) { Remove-Item -Recurse -Force $data }
  & python -I "$root\tools\app\bands_fixture.py" $data dark history=none | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "bands_fixture.py failed for $name (exit $LASTEXITCODE)" }
  & python -I "$root\tools\app\start_check.py" fixture $data $recorder
  if ($LASTEXITCODE -ne 0) { throw "start_check.py fixture failed for $name (exit $LASTEXITCODE)" }
  foreach ($f in @("$name.png.starts.jsonl", "$name.record.jsonl", "$name.png")) {
    if (Test-Path (Join-Path $Out $f)) { Remove-Item -Force (Join-Path $Out $f) }
  }
  $env:REHLSW_DATA = $data
  $env:REHLSW_START_RECORD = Join-Path $Out "$name.record.jsonl"
  $look = "--skin=$($Skin.Replace(' ', '_'))" + $(if ($Theme) { " --theme=$($Theme.Replace(' ', '_'))" } else { '' })
  $p = Start-Process -FilePath $Exe -ArgumentList "--show=connect $look --shot=`"$Out\$name.png`" --shot-after=$After" -PassThru
  $sw = [Diagnostics.Stopwatch]::StartNew()
  while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt $After + 40) { Start-Sleep -Milliseconds 250; $p.Refresh() }
  if (-not $p.HasExited) { Stop-Process -Id $p.Id; "timeout: stopped pid $($p.Id)" }
  "== $name"
  & python -I "$root\tools\app\start_check.py" compare $Out $name guard
  if ($LASTEXITCODE -ne 0) { $failed++ }
} finally {
  Remove-Item Env:\REHLSW_START_RECORD -ErrorAction SilentlyContinue
  Remove-Item Env:\REHLSW_DATA -ErrorAction SilentlyContinue
}
if ($failed) { "FAIL: $failed run(s)"; exit 1 }
'PASS'
