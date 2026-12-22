@echo off
title WinterArc Updater
set "WA_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText($env:WA_SELF); $m='#PS'+'START#'; & ([scriptblock]::Create($t.Substring($t.IndexOf($m)+$m.Length)))"
set "WA_CODE=%errorlevel%"
if not defined WA_NOPAUSE pause
exit /b %WA_CODE%
#PSSTART#
# WinterArc updater: downloads only the pack files that changed.
# Mods come from Modrinth and every file is checked before it is used.
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$base = if ($env:WA_BASE) { $env:WA_BASE } else { 'https://raw.githubusercontent.com/fonneyx/winterarc/main' }
$mc = if ($env:WA_TARGET) { $env:WA_TARGET } else { Join-Path $env:APPDATA '.minecraft' }
function Say($t, $c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Get-Sha($p) { (Get-FileHash -LiteralPath $p -Algorithm SHA512).Hash.ToLower() }
function Get-Remote($rel, $out) {
    if ($base -like 'http*') { Invoke-WebRequest -UseBasicParsing -Uri "$base/$rel" -OutFile $out -Headers @{ 'Cache-Control' = 'no-cache' } }
    else { Copy-Item -LiteralPath (Join-Path $base $rel) -Destination $out }
}
$tmp = Join-Path $mc 'WinterArc\update-tmp'
try {
    Say 'WinterArc updater' Cyan
    if (-not (Test-Path -LiteralPath (Join-Path $mc 'versions\Fabric 26.3 WinterArc'))) { throw 'WinterArc is not installed yet. Run install.bat from WinterArc-friends.zip first.' }
    if (-not $env:WA_TEST -and (Get-Process javaw -ErrorAction SilentlyContinue)) { throw 'Minecraft is running. Close the game and run this again.' }
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    New-Item -ItemType Directory -Force $tmp | Out-Null
    Get-Remote 'pack.json' "$tmp\pack.json"
    $pack = [IO.File]::ReadAllText("$tmp\pack.json") | ConvertFrom-Json
    if ($pack.format -gt 2) { throw 'This updater is too old. Ask for the new WinterArc-Update.bat.' }
    $okFile = '^(mods|resourcepacks|shaderpacks)/[^/\\:*?"<>|]+\.(jar|zip)$'
    $okSet = '^(config|shaderpacks)/[A-Za-z0-9_.\-/]+\.(json|json5|jsonc|toml|properties|cfg|txt)$'

    # 1. what is different on this PC?
    Say 'Checking your files...'
    $get = @(foreach ($f in $pack.files) {
        if ($f.path -notmatch $okFile -or $f.url -notlike 'https://cdn.modrinth.com/*') { throw "Unexpected entry in the list: $($f.path)" }
        $p = Join-Path $mc $f.path
        if (-not (Test-Path -LiteralPath $p) -or (Get-Item -LiteralPath $p).Length -ne $f.size -or (Get-Sha $p) -ne $f.sha512) { $f }
    })
    $drop = @(foreach ($f in $pack.removed) {
        if ($f.path -notmatch $okFile) { throw "Unexpected entry in the list: $($f.path)" }
        $p = Join-Path $mc $f.path
        if ((Test-Path -LiteralPath $p) -and (Get-Sha $p) -eq $f.sha512) { $f }
    })
    # shared settings are applied once per change, so your own later edits stay
    $doneFile = Join-Path $mc 'WinterArc\updater-settings.txt'
    $done = @(if (Test-Path -LiteralPath $doneFile) { Get-Content -LiteralPath $doneFile })
    $set = @(foreach ($f in $pack.settings) {
        if ($f.path -notmatch $okSet -or $f.path -match '\.\.') { throw "Unexpected entry in the list: $($f.path)" }
        if ($done -notcontains "$($f.sha512) $($f.path)") { $f }
    })
    # far view (Voxy): one big file, applied once per version
    $fv = $pack.farview; $fvFile = Join-Path $mc 'WinterArc\updater-farview.txt'; $far = $null
    if ($fv -and -not ((Test-Path -LiteralPath $fvFile) -and (Get-Content -LiteralPath $fvFile) -contains $fv.sha512)) {
        if ($fv.url -notlike 'https://github.com/fonneyx/winterarc/releases/download/*' -or $fv.sha512 -notmatch '^[0-9a-f]{128}$' -or $fv.world -notmatch '^[0-9a-f]{32}$') { throw 'Unexpected far view entry in the list.' }
        # find this server's Voxy folder by its world id (links to it are skipped)
        $saves = Join-Path $mc '.voxy\saves'
        $mine = @(if (Test-Path -LiteralPath $saves) { Get-ChildItem -LiteralPath $saves -Directory | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-Path -LiteralPath (Join-Path $_.FullName $fv.world)) } })
        $far = $mine | Sort-Object { $_.Name -notmatch '_\d+$' } | Select-Object -First 1
        if (-not $far) { Say 'Far view skipped: join the server once, close the game, then run this again.' Yellow }
    }
    if (-not ($get.Count + $drop.Count + $set.Count) -and -not $far) { Say "You already have the newest version ($($pack.version)). Nothing to download." Green; exit 0 }

    # 2. download everything first, so a lost connection changes nothing
    $n = 0
    foreach ($f in $get) {
        $n++; Say ("[{0}/{1}] {2} ({3:N1} MB)" -f $n, $get.Count, (Split-Path $f.path -Leaf), ($f.size / 1MB))
        for ($try = 1; ; $try++) {
            try {
                Invoke-WebRequest -UseBasicParsing -Uri $f.url -OutFile "$tmp\$n.part"
                if ((Get-Sha "$tmp\$n.part") -ne $f.sha512) { throw 'the file arrived damaged' }
                break
            } catch { if ($try -ge 3) { throw "Could not download $($f.path): $($_.Exception.Message)" }; Start-Sleep 2 }
        }
    }
    $s = 0
    foreach ($f in $set) { $s++; Get-Remote "settings/$($f.path)" "$tmp\$s.set"; if ((Get-Sha "$tmp\$s.set") -ne $f.sha512) { throw "$($f.path) is still updating online. Try again in 5 minutes." } }

    if ($far) {
        if ((Get-Item -LiteralPath $mc).PSDrive.Free -lt 2.2 * $fv.size) { throw ('The far view needs {0:N1} GB of free disk space.' -f (2.2 * $fv.size / 1GB)) }
        Say ('Far view: {0:N0} MB, this can take a while. You can close this window and continue later.' -f ($fv.size / 1MB))
        # kept outside the temporary folder, so a stopped download continues where it was
        $zip = Join-Path $mc "WinterArc\farview-$($fv.sha512.Substring(0,12)).part"
        for ($try = 1; ; $try++) {
            $have = if (Test-Path -LiteralPath $zip) { (Get-Item -LiteralPath $zip).Length } else { 0 }
            if ($have -gt $fv.size) { Remove-Item -LiteralPath $zip; $have = 0 }
            if ($have -lt $fv.size) {
                if ($base -notlike 'http*') { Copy-Item -LiteralPath (Join-Path $base (Split-Path $fv.url -Leaf)) -Destination $zip -Force }
                elseif (Get-Command curl.exe -ErrorAction SilentlyContinue) { & curl.exe -L --fail -# -C - -o $zip $fv.url }
                else { (New-Object Net.WebClient).DownloadFile($fv.url, $zip) }
            }
            if ((Test-Path -LiteralPath $zip) -and (Get-Item -LiteralPath $zip).Length -eq $fv.size) {
                Say 'Checking the far view...'
                if ((Get-Sha $zip) -eq $fv.sha512) { break }
                Remove-Item -LiteralPath $zip
            }
            if ($try -ge 5) { throw 'Could not download the far view. Run this again to continue.' }
            Start-Sleep 3
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [IO.Compression.ZipFile]::OpenRead($zip)
        try { foreach ($e in $z.Entries) { if ($e.FullName -notmatch '^(config\.json|[0-9a-f]{32}/storage/(\d{6}\.(sst|log|blob)|CURRENT|IDENTITY|MANIFEST-\d{6}|OPTIONS-\d{6}))$') { throw "Unexpected file in the far view: $($e.FullName)" } } } finally { $z.Dispose() }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, "$tmp\farview")
    }

    # 3. swap; replaced files are kept in a backup folder
    $bak = Join-Path $mc ('WinterArc\before-update_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
    function Keep-Old($rel) {
        $p = Join-Path $mc $rel
        if (Test-Path -LiteralPath $p) { $b = Join-Path $bak $rel; New-Item -ItemType Directory -Force (Split-Path $b) | Out-Null; Move-Item -LiteralPath $p -Destination $b -Force }
    }
    function Put-New($from, $rel) { Keep-Old $rel; $p = Join-Path $mc $rel; New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null; Move-Item -LiteralPath $from -Destination $p -Force }
    foreach ($f in $drop) { Keep-Old $f.path; Say "Removed: $(Split-Path $f.path -Leaf)" }
    $n = 0; foreach ($f in $get) { $n++; Put-New "$tmp\$n.part" $f.path }
    $s = 0; foreach ($f in $set) { $s++; Put-New "$tmp\$s.set" $f.path; Say "Setting updated: $($f.path)" }
    if ($set.Count) { Set-Content -LiteralPath $doneFile -Value ($done + ($set | ForEach-Object { "$($_.sha512) $($_.path)" })) -Encoding UTF8 }
    if ($far) {
        $rel = ".voxy\saves\$($far.Name)"
        Put-New "$tmp\farview" $rel
        # the same server typed without its port number: point that folder to this one
        foreach ($d in $mine) { if ($d.Name -ne $far.Name -and $d.Name -eq ($far.Name -replace '_\d+$')) {
            Keep-Old ".voxy\saves\$($d.Name)"; New-Item -ItemType Junction -Path $d.FullName -Value $far.FullName | Out-Null } }
        Set-Content -LiteralPath $fvFile -Value $fv.sha512 -Encoding ASCII
        Remove-Item -LiteralPath $zip
        Say "Far view updated. Your old one is in: $bak"
    }
    Say "Updated to version $($pack.version): $($get.Count) downloaded, $($drop.Count) removed, $($set.Count) settings." Green
    if ($pack.note) { Say "What's new: $($pack.note)" Cyan }
    exit 0
} catch { Say $_.Exception.Message Red; Say 'If this keeps happening, send a screenshot of this window.' Yellow; exit 1 }
finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } }
