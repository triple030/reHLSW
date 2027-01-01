# Packs the Windows release (14 U49): dist/release/rehlsw-VERSION-win-x64.zip, the installer rehlsw-VERSION-setup.exe,
# a .sha256 beside each, and dist/release/reHLSW (program, README.txt, LICENSE.txt, TRADEMARKS.md, LICENSES/, data) to start here.
# All is made and checked in dist/release/.stage-PID first, a folder that never stays. dist/release/reHLSW is brought up
# to date last, and only while no rehlsw.exe runs: its profile (data/user) and the files of the user in data/ are never
# touched. The pdb lies beside the zip, never in it.
# No network: the build (only with -Build) runs flutter from PATH with --no-pub. Zips of other versions stay.
# Usage: tools/app/pack.ps1 [-Build] [-Installer] [-Release DIR] [-SignTool CMD]
#   -Build      flutter build windows --release --no-pub first (dependencies must be fetched already)
#   -Installer  fail when the installer (rehlsw-VERSION-setup.exe, Inno Setup) cannot be built; without it: built when ISCC is found
#   -Release    the Release folder to pack (default: app/build/windows/x64/runner/Release)
#   -SignTool   optional code-signing command template with $f placeholder (defaults to $env:REHLSW_SIGN_CMD).
#               When set, signs first-party rehlsw.exe before zipping and passes /Srehlsw= to Inno Setup
#               with SignedUninstaller=yes so unins000.exe and setup.exe are signed before .sha256 generation.
# Last line: "PACK PASS rehlsw-VERSION-win-x64.zip N MB" or "PACK FAIL: reason"; exit 0 or 1.
param(
    [switch]$Build,
    [switch]$Installer,
    [string]$Release = '',
    [string]$SignTool = '',
    [string]$FeedDefinesFile = ''
)
$ErrorActionPreference = 'Stop'

# Splits a code-signing command template into executable + arguments without invoking cmd.exe.
function Split-SignCommand([string]$cmdTemplate) {
    if ([string]::IsNullOrWhiteSpace($cmdTemplate)) {
        throw 'signing command template is empty'
    }
    if ($cmdTemplate -match '[&|;<>\r\n\0`]') {
        throw 'signing command template contains disallowed shell metacharacters'
    }
    $tokens = [System.Collections.Generic.List[string]]::new()
    $cur = [System.Text.StringBuilder]::new()
    $inQuotes = $false
    $hasToken = $false
    for ($i = 0; $i -lt $cmdTemplate.Length; $i++) {
        $ch = $cmdTemplate[$i]
        if ($ch -eq '"') {
            $inQuotes = -not $inQuotes
            $hasToken = $true
        } elseif (-not $inQuotes -and [char]::IsWhiteSpace($ch)) {
            if ($hasToken) {
                $tokens.Add($cur.ToString())
                $cur.Clear() | Out-Null
                $hasToken = $false
            }
        } else {
            $cur.Append($ch) | Out-Null
            $hasToken = $true
        }
    }
    if ($inQuotes) {
        throw 'signing command template has an unclosed quote'
    }
    if ($hasToken) {
        $tokens.Add($cur.ToString())
    }
    if ($tokens.Count -eq 0 -or [string]::IsNullOrWhiteSpace($tokens[0])) {
        throw 'signing command template has no executable'
    }
    return ,$tokens.ToArray()
}

# Runs a code-signing command template (containing $f for the file path) on one file.
function Invoke-SignFile([string]$cmdTemplate, [string]$filePath) {
    $parts = Split-SignCommand $cmdTemplate
    $exe = $parts[0]
    $signArgs = [System.Collections.Generic.List[string]]::new()
    $replaced = $false
    for ($i = 1; $i -lt $parts.Count; $i++) {
        $arg = $parts[$i]
        if ($arg -eq '$f') {
            $signArgs.Add($filePath)
            $replaced = $true
        } elseif ($arg.Contains('$f')) {
            $signArgs.Add($arg.Replace('$f', $filePath))
            $replaced = $true
        } else {
            $signArgs.Add($arg)
        }
    }
    if (-not $replaced) {
        $signArgs.Add($filePath)
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $exe @signArgs
        $signCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($signCode -ne 0) { throw "code signing failed for $filePath (exit $signCode)" }
}

# Validates feed signing defines without ever logging secret values.
function Assert-FeedDefines([string]$kid, [string]$hmac) {
    if ($kid -cnotmatch '^[a-z0-9_-]{1,16}$') {
        throw 'REHLSW_FEED_KID must match ^[a-z0-9_-]{1,16}$'
    }
    if (($hmac.Length % 4) -ne 0 -or $hmac -cnotmatch '^[A-Za-z0-9+/]+={0,2}$') {
        throw 'REHLSW_FEED_HMAC must be valid standard base64'
    }
    try {
        $raw = [Convert]::FromBase64String($hmac)
    } catch {
        throw 'REHLSW_FEED_HMAC must be valid standard base64'
    }
    if ([Convert]::ToBase64String($raw) -cne $hmac) {
        throw 'REHLSW_FEED_HMAC must be canonical standard base64'
    }
    if ($raw.Length -lt 32 -or $raw.Length -gt 64) {
        throw 'REHLSW_FEED_HMAC must decode to 32..64 bytes'
    }
}

# When the build in $dir was made, $null without one. A change of Dart code alone writes data\app.so and leaves
# rehlsw.exe as it was: the newer of both counts.
function Get-BuildTime([string]$dir) {
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'rehlsw.exe'))) { return $null }
    $files = @('rehlsw.exe', 'data\app.so') | ForEach-Object { Join-Path $dir $_ } | Where-Object { Test-Path -LiteralPath $_ }
    return ($files | ForEach-Object { (Get-Item -LiteralPath $_).LastWriteTimeUtc } | Sort-Object -Descending | Select-Object -First 1)
}

# FILE.sha256 as sha256sum writes it
function Write-Sum([string]$file) {
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$file.sha256", "$hash  $([IO.Path]::GetFileName($file))`n", [Text.UTF8Encoding]::new($false))
}

# .NET ZipArchive with explicit forward slash names (CreateFromDirectory writes '\' on .NET 4.x)
function Write-Zip([string]$folder, [string]$zip, [string]$prefix) {
    $full = (Resolve-Path -LiteralPath $folder).Path.TrimEnd('\', '/')
    $archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
    try {
        Get-ChildItem -LiteralPath $full -Recurse -File -Force | ForEach-Object {
            $entry = $prefix + ($_.FullName.Substring($full.Length + 1) -replace '\\', '/')
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $entry, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    } finally {
        $archive.Dispose()
    }
}

# Each item of $from but $except takes the place of the one with its name in $to. What else lies in $to stays.
function Copy-Items([string]$from, [string]$to, [string]$except) {
    New-Item -ItemType Directory -Force $to | Out-Null
    foreach ($item in @(Get-ChildItem -LiteralPath $from -Force | Where-Object { $_.Name -ne $except })) {
        $old = Join-Path $to $item.Name
        if (Test-Path -LiteralPath $old) { Remove-Item -Recurse -Force -LiteralPath $old }
        Copy-Item -Recurse -Force -LiteralPath $item.FullName $to
    }
}

# Brings the folder $live up to date from the clean $stage. In data\ the pack owns only the names it ships: user, games,
# usergames, games_user.yml and trusted-certs.txt belong to the program and its user.
function Update-Live([string]$stage, [string]$live) {
    foreach ($own in @('data\user', 'data\games', 'data\usergames')) {
        if (Test-Path -LiteralPath (Join-Path $stage $own)) { throw "$own in the pack: $live is left as it is" }
    }
    New-Item -ItemType Directory -Force $live | Out-Null
    # a file of an older pack that is no longer shipped goes, crash dumps stay
    $ships = @(Get-ChildItem -LiteralPath $stage -Force | ForEach-Object { $_.Name }) + @('data', 'crash')
    foreach ($item in @(Get-ChildItem -LiteralPath $live -Force | Where-Object { $ships -notcontains $_.Name })) {
        Remove-Item -Recurse -Force -LiteralPath $item.FullName
    }
    Copy-Items $stage $live 'data'
    Copy-Items (Join-Path $stage 'data') (Join-Path $live 'data') ''
}

$temp = $null
$feedTemp = $null
$code = 1
try {
    if (-not $SignTool -and $env:REHLSW_SIGN_CMD) {
        $SignTool = $env:REHLSW_SIGN_CMD
    }
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $versionDart = Get-Content -Raw (Join-Path $root 'app\lib\core\version.dart')
    if ($versionDart -notmatch "appVersion = '([0-9]+\.[0-9]+\.[0-9]+)'") { throw 'no appVersion in app/lib/core/version.dart' }
    $version = $Matches[1]
    $out = Join-Path $root 'dist\release'
    $live = Join-Path $out 'reHLSW'
    $name = "rehlsw-$version-win-x64"
    $setup = "rehlsw-$version-setup.exe"
    if (-not $Release) {
        $Release = Join-Path $root 'app\build\windows\x64\runner\Release'
    }
    $python = Get-Command python -ErrorAction SilentlyContinue
    if (-not $python) { throw 'python not on PATH (package_check.py needs it)' }

    $temp = Join-Path $out ".stage-$PID"
    # the zip and the check take the name of this folder as the root in the zip
    $stage = Join-Path $temp 'reHLSW'
    $symDir = Join-Path $temp 'symbols'
    if (Test-Path -LiteralPath $temp) { Remove-Item -Recurse -Force -LiteralPath $temp }
    New-Item -ItemType Directory -Force $stage | Out-Null
    New-Item -ItemType Directory -Force $symDir | Out-Null
    if ($Build) {
        if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'flutter not on PATH (add the Flutter bin folder)' }
        $buildDate = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
        $buildCommit = if ($env:GITHUB_SHA -and $env:GITHUB_SHA.Length -ge 7) { $env:GITHUB_SHA.Substring(0, 7) } else { '' }
        if (-not $buildCommit -and (Get-Command git -ErrorAction SilentlyContinue)) {
            $prevGitEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $gitOut = & git -C $root rev-parse --short=7 HEAD 2>$null
                if ($LASTEXITCODE -eq 0 -and $gitOut) { $buildCommit = "$gitOut".Trim() }
            } finally {
                $ErrorActionPreference = $prevGitEap
            }
        }
        $activeFeedDefines = ''
        $feedKid = ''
        $feedHmac = ''
        if ($FeedDefinesFile) {
            if (-not (Test-Path -LiteralPath $FeedDefinesFile -PathType Leaf)) {
                throw "feed defines file not found: $FeedDefinesFile"
            }
            $resolvedFeedFile = (Resolve-Path -LiteralPath $FeedDefinesFile).Path
            $releasePrefix = [IO.Path]::GetFullPath($Release).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
            if ([IO.Path]::GetFullPath($resolvedFeedFile).StartsWith($releasePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw 'feed defines file must not reside inside the Release directory'
            }
            try {
                $feedObj = Get-Content -Raw -LiteralPath $resolvedFeedFile | ConvertFrom-Json
            } catch {
                throw 'feed defines file must contain valid JSON'
            }
            if ($null -eq $feedObj -or $feedObj -is [System.Array] -or $feedObj -is [string] -or $feedObj -is [ValueType]) {
                throw 'feed defines file must contain a JSON object'
            }
            $kidProp = @($feedObj.PSObject.Properties | Where-Object { $_.Name -ceq 'REHLSW_FEED_KID' })
            $hmacProp = @($feedObj.PSObject.Properties | Where-Object { $_.Name -ceq 'REHLSW_FEED_HMAC' })
            if ($kidProp.Count -ne 1 -or $hmacProp.Count -ne 1) {
                throw 'feed defines file must contain exact-case string properties REHLSW_FEED_KID and REHLSW_FEED_HMAC'
            }
            if ($kidProp[0].Value -isnot [string] -or $hmacProp[0].Value -isnot [string]) {
                throw 'REHLSW_FEED_KID and REHLSW_FEED_HMAC must be strings'
            }
            $feedKid = $kidProp[0].Value.Trim()
            $feedHmac = $hmacProp[0].Value.Trim()
        } else {
            $hasFeedKid = -not [string]::IsNullOrWhiteSpace($env:REHLSW_FEED_KID)
            $hasFeedHmac = -not [string]::IsNullOrWhiteSpace($env:REHLSW_FEED_HMAC)
            if ($hasFeedKid -xor $hasFeedHmac) {
                throw 'both REHLSW_FEED_KID and REHLSW_FEED_HMAC must be set together'
            }
            if ($hasFeedKid -and $hasFeedHmac) {
                $feedKid = $env:REHLSW_FEED_KID.Trim()
                $feedHmac = $env:REHLSW_FEED_HMAC.Trim()
            }
        }
        if ($FeedDefinesFile -or $feedKid -or $feedHmac) {
            Assert-FeedDefines $feedKid $feedHmac
            $feedTemp = Join-Path $env:TEMP ("rehlsw-feed-$PID-" + [Guid]::NewGuid().ToString('N') + '.json')
            $feedPayload = @{
                REHLSW_FEED_KID  = $feedKid
                REHLSW_FEED_HMAC = $feedHmac
            } | ConvertTo-Json -Compress
            [IO.File]::WriteAllText($feedTemp, $feedPayload, [Text.UTF8Encoding]::new($false))
            $activeFeedDefines = $feedTemp
        }
        Push-Location (Join-Path $root 'app')
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $buildArgs = @(
                'build', 'windows', '--release', '--no-pub',
                '--dart-define-from-file=release.json',
                "--dart-define=REHLSW_BUILD_DATE=$buildDate",
                '--dart-define=REHLSW_BUILD_ARCH=x64',
                "--split-debug-info=$symDir"
            )
            if ($activeFeedDefines) {
                $buildArgs += "--dart-define-from-file=$activeFeedDefines"
            }
            if ($buildCommit) {
                $buildArgs += "--dart-define=REHLSW_BUILD_COMMIT=$buildCommit"
            }
            & flutter @buildArgs
            $buildCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
            Pop-Location
            if ($feedTemp -and (Test-Path -LiteralPath $feedTemp)) { Remove-Item -Force -LiteralPath $feedTemp }
        }
        if ($buildCode -ne 0) { throw "flutter build failed (exit $buildCode)" }
    }
    $built = Get-BuildTime $Release
    if (-not $built) { throw "no rehlsw.exe in $Release (build first, or -Build)" }
    Write-Host ("packing {0}, built {1:yyyy-MM-dd HH:mm} UTC" -f $Release, $built)

    # the program folder without pdb, crash dumps, logs, and root files that ship in LICENSES
    $leaveOut = @('*.pdb', 'crash', '*.dmp', '*.log', 'LICENSE', 'LICENSE.txt', 'TRADEMARKS.md', 'THIRD-PARTY-NOTICES.md', 'LICENSES', 'native_assets.json')
    foreach ($item in @(Get-ChildItem -LiteralPath $Release -Force)) {
        if (-not ($leaveOut | Where-Object { $item.Name -like $_ })) { Copy-Item -Recurse -Force -LiteralPath $item.FullName $stage }
    }
    # a build that was started here has a profile and copies made at run time
    foreach ($runtimeDir in @('data\user', 'data\games', 'data\usergames')) {
        $p = Join-Path $stage $runtimeDir
        if (Test-Path -LiteralPath $p) { Remove-Item -Recurse -Force -LiteralPath $p }
    }
    $readme = (Get-Content -Raw (Join-Path $PSScriptRoot 'release-README.txt')).Replace('VERSION', $version)
    [IO.File]::WriteAllText((Join-Path $stage 'README.txt'), $readme.Replace("`r`n", "`n").Replace("`n", "`r`n"))
    Copy-Item -Force (Join-Path $root 'LICENSE.txt') (Join-Path $stage 'LICENSE.txt')
    Copy-Item -Force (Join-Path $root 'TRADEMARKS.md') (Join-Path $stage 'TRADEMARKS.md')
    if (Test-Path (Join-Path $root 'LICENSES')) {
        Copy-Item -Recurse -Force (Join-Path $root 'LICENSES') (Join-Path $stage 'LICENSES')
    }

    # Sign first-party rehlsw.exe before creating the portable zip and before building the installer.
    if ($SignTool) {
        $toSign = @(Get-Item -LiteralPath (Join-Path $stage 'rehlsw.exe'))
        foreach ($bin in $toSign) {
            Write-Host "signing $($bin.Name)"
            Invoke-SignFile $SignTool $bin.FullName
        }
    }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Write-Zip $stage (Join-Path $temp "$name.zip") 'reHLSW/'
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $python.Source -I (Join-Path $PSScriptRoot 'package_check.py') $stage --repo $root --pack --zip "$name.zip"
        $checkCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($checkCode -ne 0) { throw 'package_check.py found problems (lines above)' }

    # checked: this version's files are replaced, those of other versions stay
    foreach ($old in @("$name.zip.sha256", "$setup.sha256", "$name.pdb", "$name-symbols.zip")) {
        $p = Join-Path $out $old
        if (Test-Path -LiteralPath $p) { Remove-Item -Force -LiteralPath $p }
    }
    $zipPath = Join-Path $out "$name.zip"
    Move-Item -Force -LiteralPath (Join-Path $temp "$name.zip") $zipPath
    Write-Sum $zipPath
    $pdb = Join-Path $Release 'rehlsw.pdb'
    if (Test-Path -LiteralPath $pdb) { Copy-Item -Force -LiteralPath $pdb (Join-Path $out "$name.pdb") }
    if (@(Get-ChildItem -LiteralPath $symDir -Recurse -File -Force).Count -gt 0) {
        Write-Zip $symDir (Join-Path $out "$name-symbols.zip") ''
    }

    # the installer (14 U50): only when Inno Setup is there; -Installer makes its absence a failure
    $iscc = Get-Command iscc -ErrorAction SilentlyContinue
    $isccPath = if ($iscc) { $iscc.Source } else {
        @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    }
    $setupPath = Join-Path $out $setup
    if ($isccPath) {
        if (Test-Path -LiteralPath $setupPath) { Remove-Item -Force -LiteralPath $setupPath }
        $icon = Join-Path $root 'app\windows\runner\resources\app_icon.ico'
        $isccArgs = @('/Qp', "/DVersion=$version", "/DSource=$stage", "/DOut=$out", "/DIcon=$icon")
        if ($SignTool) {
            $isccArgs += "/Srehlsw=$SignTool"
            $isccArgs += '/DSignTool=rehlsw'
        }
        $isccArgs += (Join-Path $PSScriptRoot 'installer.iss')
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & $isccPath @isccArgs
            $isccCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($isccCode -ne 0 -or -not (Test-Path -LiteralPath $setupPath)) { throw "the installer was not built (ISCC exit $isccCode)" }
        Write-Sum $setupPath
        Write-Host ("installer: {0} {1:N1} MB" -f $setup, ((Get-Item -LiteralPath $setupPath).Length / 1MB))
    } elseif ($Installer) {
        throw 'Inno Setup (ISCC.exe) not found: no installer'
    } else {
        Write-Host 'note: Inno Setup (ISCC.exe) not found: no installer built'
    }

    if (Get-Process -Name rehlsw -ErrorAction SilentlyContinue) {
        Write-Host 'WARNING: rehlsw.exe is running: dist/release/reHLSW is left as it is. Zip, installer and checksums are new.'
    } else {
        Update-Live $stage $live
        Write-Host 'dist/release/reHLSW is up to date, its data/user untouched'
    }
    Write-Host ("PACK PASS {0} {1:N1} MB" -f "$name.zip", ((Get-Item -LiteralPath $zipPath).Length / 1MB))
    $code = 0
} catch {
    Write-Host "PACK FAIL: $($_.Exception.Message)"
} finally {
    if ($feedTemp -and (Test-Path -LiteralPath $feedTemp)) { Remove-Item -Force -LiteralPath $feedTemp }
    if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -Recurse -Force -LiteralPath $temp }
}
exit $code
