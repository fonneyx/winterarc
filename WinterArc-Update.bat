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
    if ($pack.format -ne 1) { throw 'This updater is too old. Ask for the new WinterArc-Update.bat.' }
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
    if (-not ($get.Count + $drop.Count + $set.Count)) { Say "You already have the newest version ($($pack.version)). Nothing to download." Green; exit 0 }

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
    Say "Updated to version $($pack.version): $($get.Count) downloaded, $($drop.Count) removed, $($set.Count) settings." Green
    if ($pack.note) { Say "What's new: $($pack.note)" Cyan }
    exit 0
} catch { Say $_.Exception.Message Red; Say 'If this keeps happening, send a screenshot of this window.' Yellow; exit 1 }
finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } }
