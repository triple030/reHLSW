# CPU samples of the profile build in one measurement scenario (tools/perf/measure.ps1 has the scenarios): the app runs
# offscreen with the VM service on 127.0.0.1:$Port, tools/perf/cpu_profile takes the samples of the main isolate from
# $Start seconds for $Length seconds and prints the hottest functions. Build first: flutter build windows --profile (app/).
# -Heap: the heap of every isolate at $Start seconds instead (used, capacity, the classes with the most bytes).
# Usage: tools/perf/profile.ps1 -Scenario list -Start 25 -Length 10
param(
  [ValidateSet('idle', 'scan', 'lan', 'list')][string]$Scenario = 'list',
  [string]$Exe = "$PSScriptRoot\..\..\app\build\windows\x64\runner\Profile\rehlsw.exe",
  [string]$Game = 'Quake 3 Arena',
  [int]$Rows = 10000,
  [int]$Start = 20,
  [int]$Length = 10,
  [int]$Port = 18181,
  [int]$Top = 40,
  [switch]$Heap,
  [string]$Cache = ''
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$out = Join-Path $root "dist\perf\profile-$Scenario-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
$data = Join-Path $out 'data'
New-Item -ItemType Directory -Force $data | Out-Null
'{"Ini":{"links.register":"0","lib.found":"1"}}' | Set-Content -Encoding ascii (Join-Path $data 'settings.json')
if ($Cache) { Copy-Item (Resolve-Path $Cache).Path (Join-Path $data 'servers.cache.json') }
$env:REHLSW_DATA = $data
$env:FLUTTER_ENGINE_SWITCHES = '2'
$env:FLUTTER_ENGINE_SWITCH_1 = "vm-service-port=$Port"
$env:FLUTTER_ENGINE_SWITCH_2 = 'disable-service-auth-codes'
$quit = $Start + $Length + 20
$a = @('--offscreen', '--dark', "--perf=$Scenario", "--perf-log=`"$out\perf.log`"", "--perf-game=`"$Game`"", "--perf-rows=$Rows",
  "--perf-after=$($Start + $Length)", "--perf-quit=$quit")
# 16 X100: a check run stays on the loopback; the scenarios that measure the real network ask for it
if (@('scan', 'lan', 'options-scan') -contains $Scenario) { $a += '--live-net' }
$p = Start-Process -FilePath (Resolve-Path $Exe).Path -ArgumentList $a -PassThru
try {
  Push-Location (Join-Path $PSScriptRoot 'cpu_profile')
  if ($Heap) {
    & dart run bin/heap.dart $Port $Start $Top | Tee-Object -FilePath (Join-Path $out 'heap.txt')
  } else {
    & dart run bin/cpu_profile.dart $Port $Start $Length $Top | Tee-Object -FilePath (Join-Path $out 'profile.txt')
  }
  Pop-Location
} finally {
  $p.WaitForExit(($quit + 30) * 1000) | Out-Null
  if (-not $p.HasExited) { Stop-Process -Id $p.Id }
  Remove-Item Env:FLUTTER_ENGINE_SWITCHES, Env:FLUTTER_ENGINE_SWITCH_1, Env:FLUTTER_ENGINE_SWITCH_2
}
Select-String -Path (Join-Path $out 'perf.log') -Pattern "`tE`t" | ForEach-Object { $_.Line }
