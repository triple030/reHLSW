# Measures RAM and CPU of the release app in one scenario; the app drives itself (--perf=..., core/perf_probe.dart),
# offscreen, no input, own data folder. Results: dist/perf/<label>-<scenario>-<stamp>/ (perf.log, samples.tsv, summary.txt).
# Scenarios: idle (start, then idle), scan (an Internet scan of -Game), lan (the LAN search), list (-Rows made-up rows
# streamed by PerfNet, then sort, filter, scroll). CPU is in percent of one core. Stops only the process it started.
# Usage: tools/perf/measure.ps1 -Scenario scan -Game "Quake 3 Arena" [-Exe PATH] [-Label base] [-Seconds 60]
#        tools/perf/measure.ps1 -Scenario scan -From dist/perf/RUN   (summary of a finished run again)
#        tools/perf/measure.ps1 -Scenario list -Skin 2003    (frames of a kit skin)
#        tools/perf/measure.ps1 -Scenario hue -Skin 2003     (the Hue slider dragged, 13 S83)
#        tools/perf/measure.ps1 -Scenario resize -Skin 2003  (the window dragged bigger and smaller)
#        tools/perf/measure.ps1 -Scenario options -Skin 2003 -Game "Quake Live" -Library dist/profile/library.json  (Game Options opened once)
#        tools/perf/measure.ps1 -Scenario idle -Cache dist/perf/fixtures/cache-16x4000.json   (start with many kept lists)
param(
  [ValidateSet('idle', 'scan', 'lan', 'list', 'hue', 'resize', 'options', 'options-games')][string]$Scenario = 'idle',
  [string]$Exe = "$PSScriptRoot\..\..\app\build\windows\x64\runner\Release\rehlsw.exe",
  [string]$Game = 'Quake 3 Arena',
  [int]$Seconds = 60,
  [int]$Rows = 10000,
  [string]$Label = 'run',
  [int]$Quit = 900,
  [string]$From = '',
  [string]$Cache = '',
  [string]$Skin = '',
  [string]$Library = ''
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
if ($From) {
  $out = (Resolve-Path $From).Path
  $log = Join-Path $out 'perf.log'
  $samples = Get-Content (Join-Path $out 'samples.tsv')
  $meta = (Get-Content (Join-Path $out 'meta.txt')) -split "`t"
  $startMs = [long]$meta[0]; $exitCode = $meta[1]; if ($meta.Count -gt 2) { $Game = $meta[2] }
} else {
  $Exe = (Resolve-Path $Exe).Path
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $out = Join-Path $root "dist\perf\$Label-$Scenario-$stamp"
  $data = Join-Path $out 'data'
  New-Item -ItemType Directory -Force $data | Out-Null
  # fresh profile: no deep link registration, no disk search for games
  $ini = [ordered]@{ 'links.register' = '0'; 'lib.found' = '1' }
  (@{ Ini = $ini } | ConvertTo-Json) | Set-Content -Encoding ascii (Join-Path $data 'settings.json')
  # a kept servers.cache.json (tools/perf/cache_fixture.py): start and save with many lists
  if ($Cache) { Copy-Item (Resolve-Path $Cache).Path (Join-Path $data 'servers.cache.json') }
  # a library.json (my games) for -Scenario options
  if ($Library) { Copy-Item (Resolve-Path $Library).Path (Join-Path $data 'library.json') }
  $log = Join-Path $out 'perf.log'
  $env:REHLSW_DATA = $data
  $env:REHLSW_CRASHDIR = Join-Path $out 'crash'
  $quitAt = if ($Scenario -eq 'idle') { $Seconds + 5 } else { $Quit }
  $a = @('--offscreen', '--dark', "--perf=$Scenario", "--perf-log=`"$log`"", "--perf-game=`"$Game`"", "--perf-after=$Seconds",
    "--perf-rows=$Rows", "--perf-quit=$quitAt")
  if ($Skin) { $a += "--skin=$Skin" }
  # 16 X100: a check run stays on the loopback; the scenarios that measure the real network ask for it
  if (@('scan', 'lan', 'options-scan') -contains $Scenario) { $a += '--live-net' }
  $p = Start-Process -FilePath $Exe -ArgumentList $a -PassThru
  $startMs = [DateTimeOffset]::new($p.StartTime).ToUnixTimeMilliseconds()
  $samples = New-Object System.Collections.Generic.List[string]
  $samples.Add("epoch_ms`tws`tprivate`tcpu_ms`tthreads`thandles`tudp`ttcp")
  $udp = 0; $tcp = 0; $n = 0
  while (-not $p.HasExited) {
    try {
      $p.Refresh()
      if ($n % 4 -eq 0) {
        $udp = @(Get-NetUDPEndpoint -OwningProcess $p.Id -ErrorAction SilentlyContinue).Count
        $tcp = @(Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue).Count
      }
      $samples.Add(('{0}`t{1}`t{2}`t{3}`t{4}`t{5}`t{6}`t{7}' -f [DateTimeOffset]::Now.ToUnixTimeMilliseconds(), $p.WorkingSet64, $p.PrivateMemorySize64,
          [long]$p.TotalProcessorTime.TotalMilliseconds, $p.Threads.Count, $p.HandleCount, $udp, $tcp).Replace('`t', "`t"))
    } catch { }
    $n++
    if (([DateTimeOffset]::Now.ToUnixTimeMilliseconds() - $startMs) -gt ($quitAt + 60) * 1000) { Stop-Process -Id $p.Id; break }
    Start-Sleep -Milliseconds 250
  }
  $p.WaitForExit()
  $exitCode = $p.ExitCode
  $samples | Set-Content -Encoding ascii (Join-Path $out 'samples.tsv')
  "$startMs`t$exitCode`t$Game" | Set-Content -Encoding ascii (Join-Path $out 'meta.txt')
}

# ---- summary
$S = @($samples | Select-Object -Skip 1 | ForEach-Object { $f = $_ -split "`t"; [pscustomobject]@{ t = [long]$f[0]; ws = [long]$f[1]; pv = [long]$f[2]; cpu = [long]$f[3]; th = [int]$f[4]; h = [int]$f[5]; udp = [int]$f[6]; tcp = [int]$f[7] } })
$lines = if (Test-Path $log) { Get-Content $log } else { @() }
$ev = @{}
$fin = ''; $s0ms = 0
$steps = New-Object System.Collections.Generic.List[string]
$T = New-Object System.Collections.Generic.List[object]
foreach ($l in $lines) {
  $f = $l -split "`t"
  if ($f[2] -eq 'E' -and $f[3].StartsWith('finish')) { $fin = $l }
  if ($f[2] -eq 'E' -and $f[3] -eq 'phase scan') { $s0ms = [long]$f[1] }
  if ($f[2] -eq 'E' -and $f[3].StartsWith('step ')) { $steps.Add("$($f[3].Substring(5)) $($f[1])") }
  if ($f[2] -eq 'E') { $name = $f[3]; $key = ($name -split ' ')[0..1] -join ' '; if (-not $ev.ContainsKey($name)) { $ev[$name] = [long]$f[0] }; if (-not $ev.ContainsKey($key)) { $ev[$key] = [long]$f[0] } }
  if ($f[2] -eq 'T') { $T.Add([pscustomobject]@{ t = [long]$f[0]; rss = [long]$f[3]; rows = [int]$f[4]; view = [int]$f[5]; scanning = [int]$f[6]; pin = [long]$f[10]; pout = [long]$f[11] }) }
}
function MB($b) { '{0:N1}' -f ($b / 1MB) }
function Cpu($from, $to) {
  $w = @($S | Where-Object { $_.t -ge $from -and $_.t -le $to })
  if ($w.Count -lt 2) { return '-' }
  '{0:N2}' -f (100.0 * ($w[-1].cpu - $w[0].cpu) / [Math]::Max(1, $w[-1].t - $w[0].t))
}
function Peak($from, $to, $prop) { $w = @($S | Where-Object { $_.t -ge $from -and $_.t -le $to }); if ($w.Count -eq 0) { 0 } else { ($w | Measure-Object $prop -Maximum).Maximum } }
function At($t, $prop) { $w = @($S | Where-Object { $_.t -le $t }); if ($w.Count -eq 0) { 0 } else { $w[-1].$prop } }
$endT = if ($S.Count) { $S[-1].t } else { $startMs }
# the last samples fall into the exit: values "at the end" are read 3 s before it
$lastT = $endT - 3000
$r = New-Object System.Collections.Generic.List[string]
$r.Add("scenario $Scenario  game $Game  out $out")
$r.Add("exit code $exitCode")
$ff = $ev['first-frame']
if ($ff) { $r.Add("first frame: $($ff - $startMs) ms after process start") }
if ($steps.Count) { $r.Add("start steps (ms after main): $($steps -join ', ')") }
$r.Add("start peak ws $(MB (Peak $startMs ($startMs + 10000) 'ws')) MB")
switch ($Scenario) {
  'idle' {
    $from = $startMs + 15000
    $r.Add("idle from 15 s to end: cpu $(Cpu $from $lastT) %  ws $(MB (At $lastT 'ws')) MB  private $(MB (At $lastT 'pv')) MB  threads $(At $lastT 'th')  handles $(At $lastT 'h')  udp $(At $lastT 'udp')")
    $r.Add("ws at 15 s $(MB (At $from 'ws')) MB, max $(MB (Peak $startMs $lastT 'ws')) MB")
  }
  default {
    $s0 = $ev['phase scan']; $se = ($ev.Keys | Where-Object { $_ -like 'scan-end*' } | ForEach-Object { $ev[$_] } | Sort-Object | Select-Object -First 1)
    if (-not $se) { $se = $endT }
    $fr = $ev['first-row']
    $m = [regex]::Match([string]$fin, 'last-row (-?\d+)')
    $lastRowMs = if ($m.Success) { [long]$m.Groups[1].Value } else { -1 }
    $scanMs = if ($fin) { [long](($fin -split "`t")[1]) } else { 0 }
    $r.Add("scan: first row $(if ($fr) { $fr - $s0 } else { '-' }) ms, last row change $(if ($lastRowMs -ge 0) { $lastRowMs - $s0ms } else { '-' }) ms, scan end $($se - $s0) ms")
    $endLine = $ev.Keys | Where-Object { $_ -like 'scan-end rows*' } | Sort-Object Length -Descending | Select-Object -First 1
    $r.Add("result: $endLine")
    $r.Add("during scan: cpu $(Cpu $s0 $se) %  peak ws $(MB (Peak $s0 $se 'ws')) MB  peak private $(MB (Peak $s0 $se 'pv')) MB  peak udp $(Peak $s0 $se 'udp')  peak tcp $(Peak $s0 $se 'tcp')  peak threads $(Peak $s0 $se 'th')")
    $r.Add("after scan (5 s on): cpu $(Cpu ($se + 5000) $lastT) %  ws $(MB (At $lastT 'ws')) MB  private $(MB (At $lastT 'pv')) MB")
    $tin = @($T | Where-Object { $_.t -le $se });
    if ($tin.Count) {
      $pin = $tin[-1].pin; $pout = $tin[-1].pout; $sec = [Math]::Max(1, ($se - $s0) / 1000.0)
      $r.Add(("packets in {0} out {1}  ({2:N0} in/s, {3:N0} out/s over the scan)" -f $pin, $pout, ($pin / $sec), ($pout / $sec)))
    }
  }
}
foreach ($l in @($lines | Where-Object { ($_ -split "`t")[2] -eq 'F' })) {
  $f = $l -split "`t"
  $r.Add("frames $($f[3]): n $($f[4]) over16ms $($f[5])  build p50 $($f[6]) p95 $($f[7]) max $($f[8]) ms  raster p50 $($f[9]) p95 $($f[10]) max $($f[11]) ms")
}
foreach ($l in @($lines | Where-Object { ($_ -split "`t")[2] -eq 'A' })) {
  $f = $l -split "`t"
  $r.Add(("model {0}: {1:N1} ms ({2} rows)" -f $f[3], ([double]$f[4] / 1000), $f[5]))
}
$r | Set-Content -Encoding ascii (Join-Path $out 'summary.txt')
$r
"out $out"
