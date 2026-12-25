# Leak check of the further windows: the release app opens and closes Settings, Games and a Server info
# window in turn (--show=view-stress-all, offscreen, fixture data, no input), $Rounds rounds; the app logs its resident
# memory after each round, this script samples working set and private bytes. Memory must level off, not climb.
# Results: dist/perf/<label>-leak-<stamp>/ (stress.log, samples.tsv, summary.txt).
# Usage: tools/perf/leak.ps1 [-Exe PATH] [-Rounds 60] [-Label after]
param(
  [string]$Exe = "$PSScriptRoot\..\..\app\build\windows\x64\runner\Release\rehlsw.exe",
  [int]$Rounds = 60,
  [string]$Label = 'run'
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$out = Join-Path $root "dist\perf\$Label-leak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
$data = Join-Path $out 'data'
New-Item -ItemType Directory -Force $data | Out-Null
& python -I "$root\tools\app\bands_fixture.py" $data dark | Out-Null
$env:REHLSW_DATA = $data
$env:REHLSW_CRASHDIR = Join-Path $out 'crash'
$env:REHLSW_STRESS_LOG = Join-Path $out 'stress.log'
$env:REHLSW_STRESS_CYCLES = "$Rounds"
$after = [Math]::Min(600, $Rounds * 3 + 20)
$p = Start-Process -FilePath (Resolve-Path $Exe).Path -ArgumentList "--dark --show=view-stress-all --shot=`"$out\shot.png`" --shot-after=$after" -PassThru
$samples = New-Object System.Collections.Generic.List[string]
$samples.Add("epoch_ms`tws`tprivate`tcycles")
while (-not $p.HasExited) {
  try {
    $p.Refresh()
    $c = if (Test-Path $env:REHLSW_STRESS_LOG) { @(Get-Content $env:REHLSW_STRESS_LOG | Where-Object { $_ -like 'cycle *' }).Count } else { 0 }
    $samples.Add("$([DateTimeOffset]::Now.ToUnixTimeMilliseconds())`t$($p.WorkingSet64)`t$($p.PrivateMemorySize64)`t$c")
  } catch { }
  Start-Sleep -Milliseconds 1000
}
$samples | Set-Content -Encoding ascii (Join-Path $out 'samples.tsv')
$cyc = @(Get-Content $env:REHLSW_STRESS_LOG | Where-Object { $_ -like 'cycle *' } | ForEach-Object { $f = $_ -split ' '; [pscustomobject]@{ n = [int]$f[1]; rss = [long]$f[3] } })
$S = @($samples | Select-Object -Skip 1 | ForEach-Object { $f = $_ -split "`t"; [pscustomobject]@{ ws = [long]$f[1]; pv = [long]$f[2]; c = [int]$f[3] } })
function MB($b) { '{0:N1}' -f ($b / 1MB) }
function PvAt($c) { $w = @($S | Where-Object { $_.c -ge $c }); if ($w.Count) { $w[0].pv } else { 0 } }
$r = New-Object System.Collections.Generic.List[string]
$r.Add("leak check: $($cyc.Count) of $Rounds rounds (Settings, Games, Server info), exit code 0x$('{0:X8}' -f $p.ExitCode)")
if ($cyc.Count -ge 12) {
  $a = $cyc[9]; $b = $cyc[-1]
  $r.Add("rss after round 1 $(MB $cyc[0].rss) MB, round 10 $(MB $a.rss) MB, round $($b.n + 1) $(MB $b.rss) MB")
  $r.Add(("rss growth from round 10: {0:N2} MB per 10 rounds" -f ((($b.rss - $a.rss) / 1MB) * 10 / [Math]::Max(1, $b.n - $a.n))))
  $pa = PvAt 10; $pb = PvAt $cyc.Count
  $r.Add(("private bytes at round 10 {0} MB, at the end {1} MB ({2:N2} MB per 10 rounds)" -f (MB $pa), (MB $pb), ((($pb - $pa) / 1MB) * 10 / [Math]::Max(1, $cyc.Count - 10))))
}
$r | Set-Content -Encoding ascii (Join-Path $out 'summary.txt')
$r
"out $out"
