# Starts the real app with its data, lets it run, and has it write its own window as a PNG (--shot, read-only,
# no input), then it ends. Screen copies are not used: a locked or covered desktop gives stale pixels.
# The PNG includes the shadow margins (40, 28, 40, 56).
param(
  [string]$Exe = "$PSScriptRoot\..\..\app\build\windows\x64\runner\Release\rehlsw.exe",
  [string]$AppArgs = '',
  [Parameter(Mandatory = $true)][string]$Out,
  [int]$After = 20,
  [string]$DataDir = ''
)
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
New-Item -ItemType Directory -Force (Split-Path $Out) | Out-Null
if ($DataDir) { $env:REHLSW_DATA = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DataDir) }
$sw = [Diagnostics.Stopwatch]::StartNew()
$p = Start-Process -FilePath $Exe -ArgumentList "$AppArgs --shot=`"$Out`" --shot-after=$After" -PassThru
$shown = $null
while ($sw.ElapsedMilliseconds -lt 15000) {
  $p.Refresh()
  if ($p.MainWindowHandle -ne 0) { $shown = $sw.ElapsedMilliseconds; break }
  Start-Sleep -Milliseconds 10
}
$mem = 0
while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt $After + 30) {
  $p.Refresh(); if (-not $p.HasExited) { $mem = [Math]::Max($mem, $p.WorkingSet64) }
  Start-Sleep -Milliseconds 250
}
if (-not $p.HasExited) { Stop-Process -Id $p.Id; "timeout: stopped pid $($p.Id)" }
"shown_ms=$shown peak_working_set_mb={0:N1} out=$Out" -f ($mem / 1MB)
