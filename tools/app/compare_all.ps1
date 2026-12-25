# Design compare of every window and extra the app shows (tools/app/visual.tsv): builds fixture data folders
# (tools/app/bands_fixture.py), runs the fake servers on 127.0.0.1 (tools/app/fake_rcon.py, never a real server),
# captures each shot with the app's own --shot (no input), compares it with the design PNG and fails when a shot is worse
# than its row in the table. -Record writes today's numbers plus a margin into the table.
# Usage: tools/app/compare_all.ps1 [-Exe PATH] [-Only NAME] [-Record] [-Margin 1.0]
param(
  [string]$Exe = "$PSScriptRoot\..\..\app\build\windows\x64\runner\Release\rehlsw.exe",
  [string]$Only = '',
  [switch]$Record,
  [double]$Margin = 1.0
)
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$table = Join-Path $PSScriptRoot 'visual.tsv'
$out = Join-Path $root 'dist\visual'
# where the window starts in the design PNGs (their shadow margins)
$designAt = @(24, 19)
New-Item -ItemType Directory -Force $out | Out-Null
$lines = Get-Content $table
# fake servers for the band shots, password random for this run only
$env:REHLSW_RCON_PW = 'v' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
$fake = Start-Process -FilePath python -ArgumentList "-I `"$root\tools\app\fake_rcon.py`" 1800" -PassThru -WindowStyle Hidden
$fail = 0
$newLines = @()
try {
  foreach ($line in $lines) {
    if ($line.StartsWith('#') -or $line.Trim() -eq '') { $newLines += $line; continue }
    $c = $line.Split("`t")
    $name, $design, $w, $h, $args0, $keys, $secs = $c[0..6]
    if ($Only -and $name -ne $Only) { $newLines += $line; continue }
    $row = @($c[0..6])
    foreach ($theme in 'dark', 'bright') {
      $data = Join-Path $out "$name-$theme"
      if (Test-Path $data) { Remove-Item -Recurse -Force $data }
      $fx = @("-I", "$root\tools\app\bands_fixture.py", $data, $theme)
      if ($keys -ne '-') { $fx += $keys.Split(' ') }
      & python @fx
      # --design-sample shows the design's sample counts; --overlay-dialogs captures legacy overlay shots
      $extraFlags = ' --design-sample' + $(if ($name -like 'dialog-*' -or $name -like 'game-options*') { ' --overlay-dialogs' } else { '' })
      $appArgs = "--$theme" + $extraFlags + $(if ($args0 -ne '-') { " $args0" } else { '' })
      $shot = Join-Path $out "$name-$theme.png"
      & "$PSScriptRoot\capture.ps1" -Exe $Exe -AppArgs $appArgs -Out $shot -DataDir $data -After ([int]$secs) | Out-Null
      $live = if ($name -eq 'games-native') { $shot -replace '\.png$', '-games.png' } elseif ($name -like 'info-*' -or $name -like 'server-info-*') { $shot -replace '\.png$', '-info.png' } elseif ($name -like 'game-options*') { $shot -replace '\.png$', '-options.png' } elseif ($name -like 'dialog-*') { $shot -replace '\.png$', '-dialog.png' } elseif ($name -like 'settings*') { $shot -replace '\.png$', '-settings.png' } else { $shot }
      if (-not (Test-Path $live)) { "${name} ${theme}: no shot ($live)"; $fail++; continue }
      $res = & python -I "$PSScriptRoot\side.py" "$root\design\rehlsw\png-$theme\$design.png" $designAt[0] $designAt[1] $w $h $live 40 28 ($shot -replace '\.png$', '-side.png')
      if ($res -notmatch 'mean ([\d.]+)\s+pixels off >24: ([\d.]+)%') { "${name} ${theme}: no compare ($res)"; $fail++; continue }
      $mean = [double]$Matches[1]; $off = [double]$Matches[2]
      $i = if ($theme -eq 'dark') { 7 } else { 9 }
      $maxMean = [double]$c[$i]; $maxOff = [double]$c[$i + 1]
      $ok = $mean -le $maxMean -and $off -le $maxOff
      "{0,-14} {1,-6} mean {2,6:N2} (max {3,5:N1})  off {4,5:N1}% (max {5,5:N1})  {6}" -f $name, $theme, $mean, $maxMean, $off, $maxOff, $(if ($ok) { 'ok' } else { 'WORSE' })
      if (-not $ok) { $fail++ }
      $row += ('{0:N1}' -f ($mean + $Margin)).Replace(',', '.'), ('{0:N1}' -f ($off + 1.5 * $Margin)).Replace(',', '.')
    }
    $newLines += ($row -join "`t")
  }
} finally {
  if (-not $fake.HasExited) { Stop-Process -Id $fake.Id }
  Remove-Item Env:REHLSW_RCON_PW
}
if ($Record) {
  [IO.File]::WriteAllLines($table, [string[]]$newLines)
  "recorded: $table"
  exit 0
}
if ($fail -gt 0) { "$fail shots worse than the table"; exit 1 }
"all shots within the table"
