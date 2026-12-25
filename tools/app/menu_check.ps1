# Menu check (13 S89, S92): every menu of tools/app/menus.tsv in every skin and mode, captured with the app's own --shot
# (no input, fixture data, fake servers on 127.0.0.1 only); then tools/app/menu_sheet.py compares the entries across the
# skins, checks the place inside the window and writes one picture per menu (dist/menus/sheet-NAME.png).
# Usage: tools/app/menu_check.ps1 [-Exe PATH] [-Only NAME] [-Skins rehlsw,2003,retrodark,retrobright]
# The themes of reHLSW Retro (13 S100, S100e) have one mode: they run once, as "bright".
param(
  [string]$Exe = "$PSScriptRoot\..\..\app\build\windows\x64\runner\Release\rehlsw.exe",
  [string]$Only = '',
  [string]$Skins = 'rehlsw'
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$out = Join-Path $root 'dist\menus'
New-Item -ItemType Directory -Force $out | Out-Null
$env:REHLSW_RCON_PW = 'v' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
$fake = Start-Process -FilePath python -ArgumentList "-I `"$root\tools\app\fake_rcon.py`" 3600" -PassThru -WindowStyle Hidden
try {
  foreach ($line in Get-Content (Join-Path $PSScriptRoot 'menus.tsv')) {
    if ($line.StartsWith('#') -or $line.Trim() -eq '') { continue }
    $name, $args0, $keys, $secs = $line.Split("`t")[0..3]
    if ($Only -and $name -ne $Only) { continue }
    # column 6: the skins that have this menu (the menu bar of reHLSW Retro); none: every skin
    $own = @($line.Split("`t"))[5]
    foreach ($skin in $Skins.Split(',')) {
      if ($own -and ($own.Split(',') -notcontains $skin)) { continue }
      $win = @{ retrodark = 'reHLSW_Retro --theme=Retro_Dark'; retrobright = 'reHLSW_Retro --theme=Retro_Bright' }[$skin]
      $flag = if ($skin -eq 'rehlsw') { '' } elseif ($win) { ' --skin=' + $win } else { ' --skin=' + $skin.Substring(0, 1).ToUpper() + $skin.Substring(1) }
      # the 2003 Original look has one mode too: it runs once, as "dark"
      $old = $skin -match '^\d'
      foreach ($theme in $(if ($win) { @('bright') } elseif ($old) { @('dark') } else { @('dark', 'bright') })) {
        $data = Join-Path $out "data\$skin-$name-$theme"
        if (Test-Path $data) { Remove-Item -Recurse -Force $data }
        $fx = @('-I', "$root\tools\app\bands_fixture.py", $data, $theme)
        if ($keys -ne '-') { $fx += $keys.Split(' ') }
        & python @fx
        $shot = Join-Path $out "$skin\$name-$theme.png"
        New-Item -ItemType Directory -Force (Split-Path $shot) | Out-Null
        Remove-Item -Force -ErrorAction SilentlyContinue "$shot*", ($shot -replace '\.png$', '-*.png')
        $mode = if ($win -or $old) { '' } else { "--$theme" }
        & "$PSScriptRoot\capture.ps1" -Exe $Exe -AppArgs "$mode$flag $args0" -Out $shot -DataDir $data -After ([int]$secs) | Out-Null
        "{0,-20} {1,-9} {2,-6} {3}" -f $name, $skin, $theme, $(if (Test-Path "$shot.menus.txt") { 'menu' } else { 'NO MENU' })
      }
    }
  }
} finally {
  if ($fake -and -not $fake.HasExited) { Stop-Process -Id $fake.Id -ErrorAction SilentlyContinue }
  Remove-Item Env:REHLSW_RCON_PW -ErrorAction SilentlyContinue
}
& python -I "$PSScriptRoot\menu_sheet.py" $out (Join-Path $PSScriptRoot 'menus.tsv') "$root\design"
exit $LASTEXITCODE
