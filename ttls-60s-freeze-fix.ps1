<#
.SYNOPSIS
    Fixes the hardcoded 60-second stutter/freeze in TikTok LIVE Studio by
    increasing the ls_config.GetMonitorInfos polling interval from 60s to 6h.

.DESCRIPTION
    TikTok LIVE Studio schedules a hardcoded 60-second setInterval() inside
    main-bundle.js that invokes ls_config.GetMonitorInfos via MediaSDK_Server.exe.
    On Windows, that synchronous monitor enumeration stalls the graphics pipeline
    for ~50-80 ms every 60.00 seconds, causing severe freezes in low-latency games
    (such as osu! Stable) even on an empty scene.

    This script uses dynamic, update-proof unminified string anchors (never
    hardcoded minified symbol names) to locate that exact timer, requires
    exactly ONE unambiguous match before editing, creates a protected backup,
    and replaces the 60s interval with 216e5 (21,600,000 ms = 6 hours).

.PARAMETER Apply
    Apply the 60s -> 6h patch non-interactively.

.PARAMETER Revert
    Restore the original main-bundle.js from its .bak backup non-interactively.

.PARAMETER Check
    Read-only dry-run: detect target, run anchor resolution, and report status.

.PARAMETER BundlePath
    Optional explicit path to main-bundle.js or a TikTok LIVE Studio folder.

.EXAMPLE
    .\ttls-60s-freeze-fix.ps1
    Launches the interactive menu.

.EXAMPLE
    .\ttls-60s-freeze-fix.ps1 -Check
    Runs a read-only dry-run against the auto-detected installation.

.EXAMPLE
    .\ttls-60s-freeze-fix.ps1 -Apply -BundlePath "C:\Path\To\TikTok LIVE Studio"
    Applies the fix to a specific installation folder.
#>

[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Revert,
    [switch]$Check,
    [string]$BundlePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ==============================================================================
# Constants
# ==============================================================================
$SCRIPT_VERSION      = '1.1.0'
$PATCHED_INTERVAL    = '216e5'          # 21,600,000 ms = 6 hours (< 2^31-1 ms limit)
$MAX_BUNDLE_BYTES    = 50 * 1024 * 1024 # 50 MB safety cap (real main-bundle.js is ~7-10 MB)
$TTLS_PROCESS_NAMES  = @(
    'TikTok LIVE Studio',
    'TikTok LIVE Studio Launcher',
    'TikTok LIVE Studio Uninstaller',
    'MediaSDK_Server',
    'AISDK_Server',
    'dshow_server',
    'pc_sandbox_oracle_worker'
)

# ==============================================================================
# Console Helpers (Pure ASCII for universal Windows PowerShell 5.1 / 7+ safety)
# ==============================================================================
function Write-Banner {
    Write-Host ''
    Write-Host '========================================================================' -ForegroundColor Cyan
    Write-Host ("  TikTok LIVE Studio - 60s GetMonitorInfos Freeze Fix  (v{0})" -f $SCRIPT_VERSION) -ForegroundColor Cyan
    Write-Host '========================================================================' -ForegroundColor Cyan
}

function Write-Info    ([string]$Msg) { Write-Host "[INFO]  $Msg" -ForegroundColor Gray }
function Write-Ok      ([string]$Msg) { Write-Host "[OK]    $Msg" -ForegroundColor Green }
function Write-Warn    ([string]$Msg) { Write-Host "[WARN]  $Msg" -ForegroundColor Yellow }
function Write-Err     ([string]$Msg) { Write-Host "[ERROR] $Msg" -ForegroundColor Red }

# ==============================================================================
# Low-Level File, Encoding & Hash Helpers
# ==============================================================================
function Get-FileSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs  = [System.IO.File]::OpenRead($Path)
    try {
        $hashBytes = $sha.ComputeHash($fs)
        return ([System.BitConverter]::ToString($hashBytes) -replace '-', '').ToLowerInvariant()
    }
    finally {
        $fs.Dispose()
        $sha.Dispose()
    }
}

function Test-IsBinaryOrUtf8Exception {
    param($Exception)
    $cur = $Exception
    while ($null -ne $cur) {
        if ($cur -is [System.Text.DecoderFallbackException]) {
            return $true
        }
        $cur = $cur.InnerException
    }
    return $false
}

function Assert-BundleFileSize {
    param([Parameter(Mandatory = $true)][string]$Path)
    $item = Get-Item -LiteralPath $Path -ErrorAction Stop
    $len  = [long]$item.Length
    if ($len -le 0) {
        throw (New-Object System.IO.InvalidDataException('File is empty (0 bytes) - not a valid TikTok LIVE Studio main-bundle.js.'))
    }
    if ($len -gt $MAX_BUNDLE_BYTES) {
        $mb = [Math]::Round($len / 1MB, 1).ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
        $maxMb = [int]($MAX_BUNDLE_BYTES / 1MB)
        throw (New-Object System.IO.InvalidDataException("File is too large ($mb MB; max allowed is $maxMb MB) - refusing to load into memory."))
    }
}

function Assert-ValidJsBundleFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    Assert-BundleFileSize -Path $Path

    # Fast binary probe on first 8 KB (NUL byte = binary file, never valid JS text)
    $probeLen = 8192
    $buf = New-Object byte[] $probeLen
    $fs = [System.IO.File]::OpenRead($Path)
    try {
        $read = $fs.Read($buf, 0, $probeLen)
        for ($i = 0; $i -lt $read; $i++) {
            if ($buf[$i] -eq 0) {
                throw (New-Object System.IO.InvalidDataException('File is binary or not valid UTF-8 text - not a valid TikTok LIVE Studio main-bundle.js.'))
            }
        }
    }
    finally {
        $fs.Dispose()
    }

    # Verify full strict UTF-8 decodability before accepting file as target
    $bytes  = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $enc    = New-Object System.Text.UTF8Encoding($hasBom, $true)
    $start  = if ($hasBom) { 3 } else { 0 }
    try {
        [void]$enc.GetString($bytes, $start, $bytes.Length - $start)
    }
    catch {
        if (Test-IsBinaryOrUtf8Exception -Exception $_.Exception) {
            throw (New-Object System.IO.InvalidDataException('File is binary or not valid UTF-8 text - not a valid TikTok LIVE Studio main-bundle.js.'))
        }
        throw
    }
}

function Read-BundleExact {
    param([Parameter(Mandatory = $true)][string]$Path)
    Assert-BundleFileSize -Path $Path
    $bytes  = [System.IO.File]::ReadAllBytes($Path)
    $scanLen = [Math]::Min($bytes.Length, 8192)
    for ($i = 0; $i -lt $scanLen; $i++) {
        if ($bytes[$i] -eq 0) {
            throw (New-Object System.IO.InvalidDataException('File is binary or not valid UTF-8 text - not a valid TikTok LIVE Studio main-bundle.js.'))
        }
    }
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $enc    = New-Object System.Text.UTF8Encoding($hasBom, $true)
    $start  = if ($hasBom) { 3 } else { 0 }
    try {
        $text = $enc.GetString($bytes, $start, $bytes.Length - $start)
    }
    catch {
        if (Test-IsBinaryOrUtf8Exception -Exception $_.Exception) {
            throw (New-Object System.IO.InvalidDataException('File is binary or not valid UTF-8 text - not a valid TikTok LIVE Studio main-bundle.js.'))
        }
        throw
    }
    return [pscustomobject]@{
        Text       = $text
        ByteLength = $bytes.Length
        HasBom     = $hasBom
        Sha256     = Get-FileSha256 -Path $Path
    }
}

function Write-BundleAtomic {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)][bool]$HasBom
    )
    $enc   = New-Object System.Text.UTF8Encoding($HasBom, $true)
    $bytes = $enc.GetBytes($Text)
    if ($HasBom) {
        $bom    = [byte[]]@(0xEF, 0xBB, 0xBF)
        $outBuf = New-Object byte[] ($bom.Length + $bytes.Length)
        [System.Buffer]::BlockCopy($bom, 0, $outBuf, 0, $bom.Length)
        [System.Buffer]::BlockCopy($bytes, 0, $outBuf, $bom.Length, $bytes.Length)
        $bytes = $outBuf
    }

    $tmpPath = "$Path.ttlsfix.$PID.tmp"
    try {
        [System.IO.File]::WriteAllBytes($tmpPath, $bytes)
        [System.IO.File]::Copy($tmpPath, $Path, $true)
    }
    finally {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Test-IsUnauthorizedException {
    param($Exception)
    $cur = $Exception
    while ($null -ne $cur) {
        if ($cur -is [System.UnauthorizedAccessException] -or $cur -is [System.Security.SecurityException]) {
            return $true
        }
        $cur = $cur.InnerException
    }
    return $false
}

function Write-ElevationHint {
    param([string]$TargetPath)
    Write-Err "Access denied while modifying: $TargetPath"
    Write-Warn 'TikTok LIVE Studio appears to be in a protected folder (e.g. Program Files).'
    Write-Warn 'Please right-click RUN_FIX.bat and select "Run as administrator", then try again.'
}

function Test-BundleWriteAccess {
    param([Parameter(Mandatory = $true)][string]$Path)
    $dir   = Split-Path -Path $Path -Parent
    $probe = Join-Path -Path $dir -ChildPath (".ttls_fix_perm_probe_{0}.tmp" -f $PID)
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($item.IsReadOnly) {
            return [pscustomobject]@{
                CanWrite      = $false
                Reason        = 'File is marked Read-Only.'
                IsAdminNeeded = $false
            }
        }
        [System.IO.File]::WriteAllBytes($probe, [byte[]]@(0x20))
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        # Also verify we can open target file for write without truncating
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $fs.Dispose()
        return [pscustomobject]@{ CanWrite = $true; Reason = ''; IsAdminNeeded = $false }
    }
    catch {
        if (Test-IsUnauthorizedException -Exception $_.Exception) {
            return [pscustomobject]@{
                CanWrite      = $false
                Reason        = 'Access denied.'
                IsAdminNeeded = $true
            }
        }
        $cur = $_.Exception
        while ($null -ne $cur) {
            if ($cur -is [System.IO.IOException]) {
                return [pscustomobject]@{
                    CanWrite      = $false
                    Reason        = "File appears to be locked by another process ($($cur.Message))"
                    IsAdminNeeded = $false
                }
            }
            $cur = $cur.InnerException
        }
        return [pscustomobject]@{
            CanWrite      = $false
            Reason        = $_.Exception.Message
            IsAdminNeeded = $false
        }
    }
    finally {
        if (Test-Path -LiteralPath $probe) {
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        }
    }
}

# ==============================================================================
# Process Guard (Known Names + Any Process Running From TTLS Install Directory)
# ==============================================================================
function Get-TTLSInstallRootFromBundlePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    try {
        $full = [System.IO.Path]::GetFullPath($Path)
    }
    catch {
        return $null
    }

    $root = $null
    if ($full -match '^(?<root>.+?)\\[^\\]+\\resources\\app\\electron\\main-bundle\.js$') {
        $root = $Matches['root']
    }
    elseif ($full -match '^(?<root>.+?)\\resources\\app\\electron\\main-bundle\.js$') {
        $root = $Matches['root']
    }
    else {
        $parent = Split-Path -Path $full -Parent
        if ($parent -and ($parent -match 'TikTok\s*LIVE\s*Studio')) {
            $root = $parent
        }
    }

    if ([string]::IsNullOrWhiteSpace($root)) { return $null }
    # Never treat a drive root (e.g. C:\) as an install folder
    $pathRoot = [System.IO.Path]::GetPathRoot($root)
    if ($root.TrimEnd('\') -ieq $pathRoot.TrimEnd('\')) { return $null }
    return $root.TrimEnd('\')
}

function Get-RunningTTLSProcesses {
    param([string]$TargetBundlePath = '')

    $byPid = @{}
    $installRoot = Get-TTLSInstallRootFromBundlePath -Path $TargetBundlePath
    $installPrefix = if ($installRoot) { "$installRoot\" } else { $null }

    # 1. Check known TikTok LIVE Studio & MediaSDK background/tray process names
    foreach ($name in $TTLS_PROCESS_NAMES) {
        $procs = Get-Process -Name $name -ErrorAction SilentlyContinue
        if ($procs) {
            foreach ($p in $procs) {
                if (-not $byPid.ContainsKey($p.Id)) {
                    $exePath = ''
                    try { if ($p.Path) { $exePath = $p.Path } } catch { }
                    $byPid[$p.Id] = [pscustomobject]@{
                        Name   = $p.ProcessName
                        Id     = $p.Id
                        Path   = $exePath
                        Reason = 'Known TTLS process'
                    }
                }
            }
        }
    }

    # 2. Check ANY running process launched from the TTLS installation folder
    #    (catches tray helpers, crashpad handlers, or newly added background daemons)
    $allProcs = Get-Process -ErrorAction SilentlyContinue
    foreach ($p in $allProcs) {
        if ($byPid.ContainsKey($p.Id)) { continue }
        $exePath = $null
        try {
            $exePath = $p.Path
        }
        catch {
            continue
        }
        if ([string]::IsNullOrWhiteSpace($exePath)) { continue }

        $matchedInstallDir = ($installPrefix -and $exePath.StartsWith($installPrefix, [System.StringComparison]::OrdinalIgnoreCase))
        $matchedTtlsFolder = ($exePath -match '(?i)\\TikTok\s*LIVE\s*Studio\\')
        if ($matchedInstallDir -or $matchedTtlsFolder) {
            $byPid[$p.Id] = [pscustomobject]@{
                Name   = $p.ProcessName
                Id     = $p.Id
                Path   = $exePath
                Reason = 'Running from TTLS folder'
            }
        }
    }

    return @($byPid.Values | Sort-Object Name, Id)
}

function Assert-TTLSNotRunning {
    param([string]$TargetBundlePath = '')

    $running = @(Get-RunningTTLSProcesses -TargetBundlePath $TargetBundlePath)
    if ($running.Count -gt 0) {
        Write-Err 'TikTok LIVE Studio (or a background/tray component) is currently running!'
        foreach ($p in $running) {
            if ($p.Path) {
                Write-Host ("        - {0}.exe (PID {1}) [{2}]" -f $p.Name, $p.Id, $p.Path) -ForegroundColor Red
            }
            else {
                Write-Host ("        - {0}.exe (PID {1})" -f $p.Name, $p.Id) -ForegroundColor Red
            }
        }
        Write-Host '        Please close TikTok LIVE Studio completely (right-click its system tray icon -> Quit),' -ForegroundColor Yellow
        Write-Host '        or end lingering MediaSDK_Server/AISDK_Server tasks in Task Manager, then try again.' -ForegroundColor Yellow
        return $false
    }
    return $true
}

# ==============================================================================
# Auto-Detection of main-bundle.js (Read-Only Registry + Standard Paths)
# ==============================================================================
function Parse-SemanticVersion {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return [version]'0.0.0.0' }
    $m = [regex]::Match($Text.Trim(), '^(?:v|app[-_]?)?(\d+)\.(\d+)(?:\.(\d+))?(?:\.(\d+))?', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return [version]'0.0.0.0' }
    $parts = @(0, 0, 0, 0)
    for ($i = 0; $i -lt 4; $i++) {
        $g = $m.Groups[$i + 1]
        if ($g.Success) {
            $parsed = 0
            if ([int]::TryParse($g.Value, [ref]$parsed) -and $parsed -ge 0) {
                $parts[$i] = $parsed
            }
        }
    }
    return (New-Object System.Version($parts[0], $parts[1], $parts[2], $parts[3]))
}

function Clean-UserInputPath {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    $s = $Raw.Trim()
    # Handle PowerShell drag-and-drop prefix like: & 'C:\Path\...' or & "C:\Path\..."
    if ($s -match '^&\s+([''"])(.+)\1$') {
        $s = $Matches[2].Trim()
    }
    elseif ($s -match '^([''"])(.+)\1$') {
        $s = $Matches[2].Trim()
    }
    else {
        $s = $s.Trim('"').Trim("'").Trim()
    }
    return $s
}

function Extract-DirFromRegistryValue {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    $clean = $Raw.Trim()
    # Strip trailing icon index like ",0"
    $clean = $clean -replace ',\s*-?\d+$', ''
    # Extract quoted executable path if present
    if ($clean -match '^"([^"]+)"') {
        $clean = $Matches[1]
    }
    else {
        # Unquoted path ending in .exe
        $mExe = [regex]::Match($clean, '^(.+?\.exe)\b', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($mExe.Success) { $clean = $mExe.Groups[1].Value }
    }
    $clean = $clean.Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($clean)) { return $null }
    if ($clean -match '\.exe$') {
        $dir = Split-Path -Path $clean -Parent
    }
    else {
        $dir = $clean
    }
    # Ignore generic Windows system folders (e.g. MsiExec.exe in System32)
    if ($dir -match '(?i)\\Windows\\(System32|SysWOW64)$') { return $null }
    return $dir
}

function Resolve-ShortcutTargetDirs {
    param([string]$LnkPath)
    $dirs = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $LnkPath -PathType Leaf -ErrorAction SilentlyContinue)) {
        return $dirs.ToArray()
    }
    $wsh = $null
    try {
        $wsh = New-Object -ComObject WScript.Shell
        $sc  = $wsh.CreateShortcut($LnkPath)
        foreach ($prop in @($sc.TargetPath, $sc.WorkingDirectory)) {
            if ([string]::IsNullOrWhiteSpace($prop)) { continue }
            $p = $prop.Trim().Trim('"')
            if ($p -match '\.exe$' -or (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue)) {
                $p = Split-Path -Path $p -Parent
            }
            if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p -PathType Container -ErrorAction SilentlyContinue)) {
                $dirs.Add($p)
                # If shortcut points inside a version folder (e.g. <root>\1.41.2), also inspect its parent root
                $parent = Split-Path -Path $p -Parent
                if ($parent -and (Test-Path -LiteralPath (Join-Path $parent 'launcher_config.json') -PathType Leaf -ErrorAction SilentlyContinue)) {
                    $dirs.Add($parent)
                }
            }
        }
    }
    catch {
        # Ignore unreadable/broken shortcut files
    }
    finally {
        if ($null -ne $wsh) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch { }
        }
    }
    return @($dirs | Select-Object -Unique)
}

function Find-TTLSInstallDirsFromShortcuts {
    param([string[]]$ShortcutRoots = @())

    if (-not $ShortcutRoots -or $ShortcutRoots.Count -eq 0) {
        $roots = New-Object System.Collections.Generic.List[string]
        foreach ($special in @('DesktopDirectory', 'CommonDesktopDirectory')) {
            try {
                $sp = [Environment]::GetFolderPath($special)
                if (-not [string]::IsNullOrWhiteSpace($sp)) { $roots.Add($sp) }
            }
            catch { }
        }
        if ($env:APPDATA) {
            $roots.Add((Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))
        }
        if ($env:ProgramData) {
            $roots.Add((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'))
        }
        $ShortcutRoots = @($roots | Select-Object -Unique)
    }

    $foundDirs = New-Object System.Collections.Generic.List[string]
    $wsh = $null
    try {
        $lnkFiles = New-Object System.Collections.Generic.List[string]
        foreach ($sr in $ShortcutRoots) {
            if ([string]::IsNullOrWhiteSpace($sr)) { continue }
            if (-not (Test-Path -LiteralPath $sr -PathType Container -ErrorAction SilentlyContinue)) { continue }
            $items = @(Get-ChildItem -LiteralPath $sr -Filter '*TikTok*.lnk' -File -Recurse -ErrorAction SilentlyContinue)
            foreach ($it in $items) { $lnkFiles.Add($it.FullName) }
        }
        if ($lnkFiles.Count -eq 0) { return @() }

        $wsh = New-Object -ComObject WScript.Shell
        foreach ($lf in $lnkFiles) {
            try {
                $sc = $wsh.CreateShortcut($lf)
                foreach ($prop in @($sc.TargetPath, $sc.WorkingDirectory)) {
                    if ([string]::IsNullOrWhiteSpace($prop)) { continue }
                    $p = $prop.Trim().Trim('"')
                    if ($p -match '\.exe$' -or (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue)) {
                        $p = Split-Path -Path $p -Parent
                    }
                    if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p -PathType Container -ErrorAction SilentlyContinue)) {
                        $foundDirs.Add($p)
                        $parent = Split-Path -Path $p -Parent
                        if ($parent -and (Test-Path -LiteralPath (Join-Path $parent 'launcher_config.json') -PathType Leaf -ErrorAction SilentlyContinue)) {
                            $foundDirs.Add($parent)
                        }
                    }
                }
            }
            catch {
                # Skip corrupt/unreadable shortcut
            }
        }
    }
    catch {
        # WScript.Shell unavailable -> skip shortcut scan gracefully
    }
    finally {
        if ($null -ne $wsh) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch { }
        }
    }
    return @($foundDirs | Select-Object -Unique)
}

function Resolve-BundlesInInstallDir {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [string]$HintVersion = '',
        [string]$Origin = 'Standard path'
    )
    $results = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $RootDir -PathType Container -ErrorAction SilentlyContinue)) {
        return $results.ToArray()
    }

    # 0. Direct electron folder fallback (user passed "...\resources\app\electron")
    $directBundle = Join-Path -Path $RootDir -ChildPath 'main-bundle.js'
    if (Test-Path -LiteralPath $directBundle -PathType Leaf -ErrorAction SilentlyContinue) {
        $fullDirect = [System.IO.Path]::GetFullPath($directBundle)
        $verDirect  = if ($HintVersion) { $HintVersion } else { 'unknown' }
        if ($fullDirect -match '\\([^\\]+)\\resources\\app\\electron\\main-bundle\.js$') {
            $verDirect = $Matches[1]
        }
        $results.Add([pscustomobject]@{
            Path     = $fullDirect
            Version  = $verDirect
            IsActive = $true
            Source   = "$Origin (direct)"
        })
        return $results.ToArray()
    }

    # 1. Check launcher_config.json for the exact active version folder (cur_path)
    #    Handles relative paths ("1.41.2", "./1.41.2"), absolute paths, or corrupted JSON cleanly.
    $activeVer  = $null
    $activeFull = $null
    $launcherCfg = Join-Path -Path $RootDir -ChildPath 'launcher_config.json'
    if (Test-Path -LiteralPath $launcherCfg -PathType Leaf -ErrorAction SilentlyContinue) {
        try {
            $cfg = (Get-Content -LiteralPath $launcherCfg -Raw -Encoding UTF8) | ConvertFrom-Json
            if ($cfg -and $cfg.PSObject.Properties['cur_path'] -and -not [string]::IsNullOrWhiteSpace([string]$cfg.cur_path)) {
                $rawCur = ([string]$cfg.cur_path).Trim().Replace('/', '\')
                if ($rawCur -match '\.exe$') {
                    $rawCur = Split-Path -Path $rawCur -Parent
                }
                $verBase = if ([System.IO.Path]::IsPathRooted($rawCur)) {
                    $rawCur
                }
                else {
                    Join-Path -Path $RootDir -ChildPath $rawCur
                }
                $cand = Join-Path -Path $verBase -ChildPath 'resources\app\electron\main-bundle.js'
                if (-not (Test-Path -LiteralPath $cand -PathType Leaf -ErrorAction SilentlyContinue)) {
                    $cand = Join-Path -Path $verBase -ChildPath 'main-bundle.js'
                }
                if (Test-Path -LiteralPath $cand -PathType Leaf -ErrorAction SilentlyContinue) {
                    $activeFull = [System.IO.Path]::GetFullPath($cand)
                    $activeVer  = Split-Path -Path $verBase -Leaf
                    $results.Add([pscustomobject]@{
                        Path     = $activeFull
                        Version  = $activeVer
                        IsActive = $true
                        Source   = "$Origin + launcher_config.json"
                    })
                }
            }
        }
        catch {
            # Malformed/corrupted launcher_config.json -> fall through safely to numeric version sort
        }
    }

    # 2. Check registry DisplayVersion hint if present
    if (-not [string]::IsNullOrWhiteSpace($HintVersion)) {
        $cand = Join-Path -Path $RootDir -ChildPath (Join-Path $HintVersion 'resources\app\electron\main-bundle.js')
        if (Test-Path -LiteralPath $cand -PathType Leaf -ErrorAction SilentlyContinue) {
            $fullCand = [System.IO.Path]::GetFullPath($cand)
            $results.Add([pscustomobject]@{
                Path     = $fullCand
                Version  = $HintVersion
                IsActive = ($activeFull -and ($fullCand -ieq $activeFull))
                Source   = "$Origin + Registry DisplayVersion"
            })
        }
    }

    # 3. Scan immediate version subfolders sorted NUMERICALLY as [version] descending
    #    (so 1.41.10 always beats 1.41.9 and 1.41.2 even if launcher_config.json is missing/corrupt)
    $subDirs = Get-ChildItem -LiteralPath $RootDir -Directory -ErrorAction SilentlyContinue |
        Sort-Object { Parse-SemanticVersion $_.Name } -Descending
    foreach ($sd in $subDirs) {
        $cand = Join-Path -Path $sd.FullName -ChildPath 'resources\app\electron\main-bundle.js'
        if (Test-Path -LiteralPath $cand -PathType Leaf -ErrorAction SilentlyContinue) {
            $fullCand = [System.IO.Path]::GetFullPath($cand)
            $results.Add([pscustomobject]@{
                Path     = $fullCand
                Version  = $sd.Name
                IsActive = ($activeFull -and ($fullCand -ieq $activeFull))
                Source   = $Origin
            })
        }
    }

    # 4. Flat install / version-folder fallback (<RootDir>\resources\app\electron\main-bundle.js)
    $flatCand = Join-Path -Path $RootDir -ChildPath 'resources\app\electron\main-bundle.js'
    if (Test-Path -LiteralPath $flatCand -PathType Leaf -ErrorAction SilentlyContinue) {
        $fullFlat = [System.IO.Path]::GetFullPath($flatCand)
        $verFlat  = Split-Path -Path $RootDir -Leaf
        if ((Parse-SemanticVersion $verFlat) -eq [version]'0.0.0.0') {
            $verFlat = if ($HintVersion) { $HintVersion } else { 'unknown' }
        }
        $results.Add([pscustomobject]@{
            Path     = $fullFlat
            Version  = $verFlat
            IsActive = $true
            Source   = "$Origin (version/flat folder)"
        })
    }

    return $results.ToArray()
}

function Find-TTLSBundles {
    param(
        [string]$ExplicitPath,
        [string[]]$ShortcutRoots = @()
    )

    $candidates = New-Object System.Collections.Generic.List[object]

    # If user supplied -BundlePath (or manual / drag-and-drop input), resolve ONLY that path.
    # Accepts: main-bundle.js, TikTok LIVE Studio(.exe)/Launcher(.exe), .lnk shortcut,
    # version folder, electron folder, or TTLS root folder.
    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        $cleaned = Clean-UserInputPath -Raw $ExplicitPath
        if ([string]::IsNullOrWhiteSpace($cleaned)) { return @() }

        if (Test-Path -LiteralPath $cleaned -PathType Leaf -ErrorAction SilentlyContinue) {
            $full = [System.IO.Path]::GetFullPath($cleaned)
            $ext  = [System.IO.Path]::GetExtension($full).ToLowerInvariant()

            if ($ext -eq '.lnk') {
                foreach ($d in @(Resolve-ShortcutTargetDirs -LnkPath $full)) {
                    foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $d -Origin 'Shortcut')) {
                        $candidates.Add($f)
                    }
                }
            }
            elseif ($ext -eq '.exe') {
                $exeDir = Split-Path -Path $full -Parent
                foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $exeDir -Origin 'Explicit executable')) {
                    $candidates.Add($f)
                }
                # If user dragged <root>\<ver>\TikTok LIVE Studio.exe, also check parent root for launcher_config.json
                $parentDir = Split-Path -Path $exeDir -Parent
                if ($parentDir -and (Test-Path -LiteralPath (Join-Path $parentDir 'launcher_config.json') -PathType Leaf -ErrorAction SilentlyContinue)) {
                    foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $parentDir -Origin 'Explicit executable')) {
                        $candidates.Add($f)
                    }
                }
            }
            elseif ($ext -eq '.js') {
                # Strictly validate size (<= 50 MB, > 0 B) & valid UTF-8 text BEFORE accepting as target
                Assert-ValidJsBundleFile -Path $full
                $ver = 'custom'
                if ($full -match '\\([^\\]+)\\resources\\app\\electron\\main-bundle\.js$') {
                    $ver = $Matches[1]
                }
                $candidates.Add([pscustomobject]@{
                    Path     = $full
                    Version  = $ver
                    IsActive = $true
                    Source   = 'Explicit file'
                })
            }
            else {
                $extLabel = if ($ext) { $ext } else { '(no extension)' }
                throw (New-Object System.IO.InvalidDataException("Unsupported file type '$extLabel'. Please provide a TikTok LIVE Studio folder, .exe, .lnk shortcut, or main-bundle.js."))
            }
        }
        elseif (Test-Path -LiteralPath $cleaned -PathType Container -ErrorAction SilentlyContinue) {
            $found = @(Resolve-BundlesInInstallDir -RootDir $cleaned -Origin 'Explicit folder')
            foreach ($f in $found) { $candidates.Add($f) }
        }
        else {
            # Check whether the path exists on disk but read/traverse access was denied
            if ([System.IO.File]::Exists($cleaned) -or [System.IO.Directory]::Exists($cleaned)) {
                throw (New-Object System.UnauthorizedAccessException("Access denied to '$cleaned'."))
            }
            return @()
        }

        $seenE   = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $uniqueE = New-Object System.Collections.Generic.List[object]
        foreach ($c in $candidates) {
            if ($seenE.Add($c.Path)) { $uniqueE.Add($c) }
        }
        return @($uniqueE | Sort-Object @{ Expression = { -not $_.IsActive } }, @{ Expression = { Parse-SemanticVersion $_.Version }; Descending = $true })
    }

    # 1. Read-only Uninstall registry keys (HKCU, HKLM, WOW6432Node)
    $regRoots = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($rk in $regRoots) {
        $entries = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue | Where-Object {
            ($_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like '*TikTok LIVE Studio*') -or
            ($_.PSChildName -eq 'tiktoklivestudio')
        }
        foreach ($e in $entries) {
            $ver = if ($e.PSObject.Properties['DisplayVersion']) { [string]$e.DisplayVersion } else { '' }
            $dirs = New-Object System.Collections.Generic.List[string]
            if ($e.PSObject.Properties['InstallLocation'] -and -not [string]::IsNullOrWhiteSpace($e.InstallLocation)) {
                $dirs.Add(([string]$e.InstallLocation).Trim().Trim('"'))
            }
            if ($e.PSObject.Properties['DisplayIcon']) {
                $d = Extract-DirFromRegistryValue ([string]$e.DisplayIcon)
                if ($d) { $dirs.Add($d) }
            }
            if ($e.PSObject.Properties['UninstallString']) {
                $d = Extract-DirFromRegistryValue ([string]$e.UninstallString)
                if ($d) { $dirs.Add($d) }
            }
            foreach ($dir in ($dirs | Select-Object -Unique)) {
                foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $dir -HintVersion $ver -Origin 'Windows Registry')) {
                    $candidates.Add($f)
                }
            }
        }
    }

    # 2. Desktop (User + Public) and Start Menu (.lnk shortcuts via WScript.Shell -> <50 ms)
    foreach ($sDir in @(Find-TTLSInstallDirsFromShortcuts -ShortcutRoots $ShortcutRoots)) {
        foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $sDir -Origin 'Shortcut (.lnk)')) {
            $candidates.Add($f)
        }
    }

    # 3. Standard installation locations + root & 1st-level subfolders of all fixed local drives
    $stdDirs = New-Object System.Collections.Generic.List[string]
    if ($env:LOCALAPPDATA) {
        $stdDirs.Add((Join-Path $env:LOCALAPPDATA 'Programs\TikTok LIVE Studio'))
        $stdDirs.Add((Join-Path $env:LOCALAPPDATA 'TikTok LIVE Studio'))
    }
    if ($env:ProgramFiles) {
        $stdDirs.Add((Join-Path $env:ProgramFiles 'TikTok LIVE Studio'))
    }
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($pf86) {
        $stdDirs.Add((Join-Path $pf86 'TikTok LIVE Studio'))
    }
    # Fast depth-1 scan across all ready fixed local drives (never recurses deep!)
    try {
        foreach ($drv in [System.IO.DriveInfo]::GetDrives()) {
            if ($drv.DriveType -eq [System.IO.DriveType]::Fixed -and $drv.IsReady) {
                $drvRoot = $drv.RootDirectory.FullName
                $stdDirs.Add((Join-Path $drvRoot 'TikTok LIVE Studio'))
                $topDirs = Get-ChildItem -LiteralPath $drvRoot -Directory -ErrorAction SilentlyContinue
                foreach ($td in $topDirs) {
                    if ($td.Name -like '*TikTok*') {
                        $stdDirs.Add($td.FullName)
                    }
                    else {
                        $nested = Join-Path -Path $td.FullName -ChildPath 'TikTok LIVE Studio'
                        if (Test-Path -LiteralPath $nested -PathType Container -ErrorAction SilentlyContinue) {
                            $stdDirs.Add($nested)
                        }
                    }
                }
            }
        }
    }
    catch {
        # Non-fatal if drive enumeration fails on a restricted volume
    }

    foreach ($dir in ($stdDirs | Select-Object -Unique)) {
        foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $dir -Origin 'Standard path')) {
            $candidates.Add($f)
        }
    }

    # Deduplicate by canonical path, preserving priority order (Active first, then newest numeric [version])
    $seen   = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $unique = New-Object System.Collections.Generic.List[object]
    foreach ($c in $candidates) {
        if ($seen.Add($c.Path)) {
            $unique.Add($c)
        }
    }

    return @($unique | Sort-Object @{ Expression = { -not $_.IsActive } }, @{ Expression = { Parse-SemanticVersion $_.Version }; Descending = $true })
}

# ==============================================================================
# Dynamic Update-Proof 4-Stage Anchor Analysis (Zero Hardcoded Minified Names!)
# ==============================================================================
function Find-AllLiteralOffsets {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)][string]$Needle
    )
    $offsets = New-Object System.Collections.Generic.List[int]
    $pos = 0
    while ($pos -lt $Text.Length) {
        $idx = $Text.IndexOf($Needle, $pos, [System.StringComparison]::Ordinal)
        if ($idx -lt 0) { break }
        $offsets.Add($idx)
        $pos = $idx + $Needle.Length
    }
    return $offsets.ToArray()
}

function Analyze-Bundle {
    param([Parameter(Mandatory = $true)][string]$Text)

    $idPat = '[A-Za-z_$][A-Za-z0-9_$]*'
    $sw    = [System.Diagnostics.Stopwatch]::StartNew()

    $report = [ordered]@{
        Status           = 'Unknown'   # Unpatched | AlreadyPatched | NotFound | Ambiguous
        Reason           = ''
        RpcFn            = $null
        MonitorFn        = $null
        TimerVar         = $null
        Strategy         = ''
        MatchCount       = 0
        MatchStart       = -1
        MatchLength      = 0
        MatchText        = ''
        IntervalStart    = -1
        IntervalLength   = 0
        IntervalValue    = ''
        ContextBefore    = ''
        ContextAfter     = ''
        ElapsedMs        = 0
    }

    # --------------------------------------------------------------------------
    # STAGE 1: Resolve RPC helper function from unminified "ls_config.GetMonitorInfos"
    #   Example: async function vZ(){return((await ye.call.ls_config.GetMonitorInfos({})).monitors||[])...}
    # --------------------------------------------------------------------------
    $rpcCandidates = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $rpcOffsets    = @(Find-AllLiteralOffsets -Text $Text -Needle 'ls_config.GetMonitorInfos')

    $reRpc = New-Object System.Text.RegularExpressions.Regex(
        "(?:async\s+function\s+(?<fn>$idPat)\s*\(\s*\)|(?<fn>$idPat)\s*=\s*async\s*\(\s*\)\s*=>)\s*\{[^\}]{0,260}ls_config\.GetMonitorInfos\s*\(",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )
    foreach ($off in $rpcOffsets) {
        $wStart = [Math]::Max(0, $off - 320)
        $wEnd   = [Math]::Min($Text.Length, $off + 80)
        $win    = $Text.Substring($wStart, $wEnd - $wStart)
        foreach ($m in $reRpc.Matches($win)) {
            [void]$rpcCandidates.Add($m.Groups['fn'].Value)
        }
    }

    # Fallback Stage 1B: module export "getMonitorInfo:()=><fn>"
    if ($rpcCandidates.Count -eq 0) {
        $expOffsets = @(Find-AllLiteralOffsets -Text $Text -Needle 'getMonitorInfo')
        $reExp = New-Object System.Text.RegularExpressions.Regex(
            "getMonitorInfo\s*:\s*\(\s*\)\s*=>\s*(?<fn>$idPat)",
            [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
        )
        foreach ($off in $expOffsets) {
            $wEnd = [Math]::Min($Text.Length, $off + 60)
            $win  = $Text.Substring($off, $wEnd - $off)
            foreach ($m in $reExp.Matches($win)) {
                [void]$rpcCandidates.Add($m.Groups['fn'].Value)
            }
        }
    }

    if ($rpcCandidates.Count -eq 1) {
        $report.RpcFn = @($rpcCandidates)[0]
    }
    elseif ($rpcCandidates.Count -gt 1) {
        $report.Status    = 'Ambiguous'
        $report.Reason    = "Stage 1 found multiple RPC functions wrapping ls_config.GetMonitorInfos: $(@($rpcCandidates) -join ', ')"
        $report.ElapsedMs = $sw.ElapsedMilliseconds
        return [pscustomobject]$report
    }

    # --------------------------------------------------------------------------
    # STAGE 2: Resolve monitor-polling wrapper function from "[getMonitorInfo] error:"
    #   Example: async function $Z(){...await vZ()...catch(r){I.error("[getMonitorInfo] error:",r)}}
    # --------------------------------------------------------------------------
    $monCandidates = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $errOffsets    = @(Find-AllLiteralOffsets -Text $Text -Needle '[getMonitorInfo] error:')
    if ($errOffsets.Count -eq 0) {
        $errOffsets = @(Find-AllLiteralOffsets -Text $Text -Needle '[getMonitorInfo]')
    }

    $reFnHeader = New-Object System.Text.RegularExpressions.Regex(
        "(?:async\s+function\s+(?<monFn>$idPat)\s*\([^)]*\)|(?<monFn>$idPat)\s*=\s*async\s*\([^)]*\)\s*=>)\s*\{",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )

    foreach ($off in $errOffsets) {
        $wStart = [Math]::Max(0, $off - 450)
        $prefix = $Text.Substring($wStart, $off - $wStart)
        $hdrMatches = $reFnHeader.Matches($prefix)
        if ($hdrMatches.Count -gt 0) {
            # Innermost enclosing async function right before "[getMonitorInfo] error:"
            $lastHdr = $hdrMatches[$hdrMatches.Count - 1]
            $body    = $prefix.Substring($lastHdr.Index)

            $callsRpc = $false
            if ($report.RpcFn) {
                $rpcEsc   = [regex]::Escape($report.RpcFn)
                $callsRpc = [regex]::IsMatch($body, "(?<![A-Za-z0-9_`$])$rpcEsc\s*\(\s*\)")
            }
            $callsDirect = ($body.IndexOf('ls_config.GetMonitorInfos', [System.StringComparison]::Ordinal) -ge 0)

            if ($callsRpc -or $callsDirect) {
                [void]$monCandidates.Add($lastHdr.Groups['monFn'].Value)
            }
        }
    }

    if ($monCandidates.Count -eq 0) {
        $report.Status    = 'NotFound'
        $report.Reason    = "Stage 2 could not resolve monitor-polling wrapper function via '[getMonitorInfo] error:' (Stage 1 rpcFn=$($report.RpcFn)). TikTok may have refactored or fixed this code."
        $report.ElapsedMs = $sw.ElapsedMilliseconds
        return [pscustomobject]$report
    }
    elseif ($monCandidates.Count -gt 1) {
        $report.Status    = 'Ambiguous'
        $report.Reason    = "Stage 2 found multiple monitor-polling wrapper functions: $(@($monCandidates) -join ', ')"
        $report.ElapsedMs = $sw.ElapsedMilliseconds
        return [pscustomobject]$report
    }
    $report.MonitorFn = @($monCandidates)[0]

    # --------------------------------------------------------------------------
    # STAGE 3 (Independent Cross-Check): Resolve timer handle variable from
    #   "stopCollectPowerAndMonitor" -> clearInterval(<timerVar>)
    #   Example: function uGn(){try{uvt&&clearInterval(uvt)}catch(r){I.info("stopCollectPowerAndMonitor error",r)}}
    # --------------------------------------------------------------------------
    $tvCandidates = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $stopOffsets  = @(Find-AllLiteralOffsets -Text $Text -Needle 'stopCollectPowerAndMonitor')
    $reClearInt   = New-Object System.Text.RegularExpressions.Regex(
        "clearInterval\s*\(\s*(?<tv>$idPat)\s*\)",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )

    foreach ($off in $stopOffsets) {
        $wStart = [Math]::Max(0, $off - 220)
        $prefix = $Text.Substring($wStart, $off - $wStart)
        $ciMatches = $reClearInt.Matches($prefix)
        if ($ciMatches.Count -gt 0) {
            [void]$tvCandidates.Add($ciMatches[$ciMatches.Count - 1].Groups['tv'].Value)
        }
    }

    if ($tvCandidates.Count -eq 1) {
        $report.TimerVar = @($tvCandidates)[0]
    }
    elseif ($tvCandidates.Count -gt 1) {
        $report.Status    = 'Ambiguous'
        $report.Reason    = "Stage 3 found multiple timer variables near 'stopCollectPowerAndMonitor': $(@($tvCandidates) -join ', ')"
        $report.ElapsedMs = $sw.ElapsedMilliseconds
        return [pscustomobject]$report
    }

    # --------------------------------------------------------------------------
    # STAGE 4: Locate the exact setInterval() calling MonitorFn on a 60s (or 216e5) timer
    #   Only scan small windows around literal "setInterval" calls -> ~20-60 ms total!
    # --------------------------------------------------------------------------
    $monEsc = [regex]::Escape($report.MonitorFn)

    # Support block arrow/function callbacks, concise arrow callbacks, and direct function refs
    $cbPat = "(?:(?:async\s*)?(?:\(\s*\)\s*=>|function\s*\(\s*\))\s*\{[^\}]{0,140}(?<![A-Za-z0-9_`$])$monEsc\s*\(\s*\)[^\}]{0,140}\}|(?:async\s*)?\(\s*\)\s*=>\s*(?:[^,{}()]{0,40})?(?<![A-Za-z0-9_`$])$monEsc\s*\(\s*\)(?:[^,{}()]{0,40})?|(?<![A-Za-z0-9_`$])$monEsc(?![A-Za-z0-9_`$]))"
    # Match common 60-second JS expressions OR our already-patched 216e5 (6 hours)
    $intPat = "(?<interval>1e3\s*\*\s*60|60\s*\*\s*1e3|1000\s*\*\s*60|60\s*\*\s*1000|6e4|60000|60_000|$PATCHED_INTERVAL)"

    if ($report.TimerVar) {
        $tvEsc = [regex]::Escape($report.TimerVar)
        $targetPat = "(?<![A-Za-z0-9_`$])$tvEsc\s*=\s*setInterval\s*\(\s*$cbPat\s*,\s*$intPat\s*\)"
        $report.Strategy = 'Cross-validated (ls_config.GetMonitorInfos + [getMonitorInfo] error: + stopCollectPowerAndMonitor)'
    }
    else {
        $targetPat = "(?<![A-Za-z0-9_`$])setInterval\s*\(\s*$cbPat\s*,\s*$intPat\s*\)"
        $report.Strategy = 'Monitor-wrapper anchored (ls_config.GetMonitorInfos + [getMonitorInfo] error:)'
    }

    $reTarget   = New-Object System.Text.RegularExpressions.Regex($targetPat, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
    $siOffsets  = @(Find-AllLiteralOffsets -Text $Text -Needle 'setInterval')
    $hitsByPos  = @{}

    foreach ($off in $siOffsets) {
        $wStart = [Math]::Max(0, $off - 60)
        $wEnd   = [Math]::Min($Text.Length, $off + 240)
        $win    = $Text.Substring($wStart, $wEnd - $wStart)
        foreach ($m in $reTarget.Matches($win)) {
            $gIntervalStart = $wStart + $m.Groups['interval'].Index
            if (-not $hitsByPos.ContainsKey($gIntervalStart)) {
                $hitsByPos[$gIntervalStart] = [pscustomobject]@{
                    MatchStart     = $wStart + $m.Index
                    MatchLength    = $m.Length
                    MatchText      = $m.Value
                    IntervalStart  = $gIntervalStart
                    IntervalLength = $m.Groups['interval'].Length
                    IntervalValue  = $m.Groups['interval'].Value
                }
            }
        }
    }

    $hits = @($hitsByPos.Values | Sort-Object MatchStart)
    $report.MatchCount = $hits.Count
    $report.ElapsedMs  = $sw.ElapsedMilliseconds

    if ($hits.Count -eq 0) {
        $report.Status = 'NotFound'
        $report.Reason = "Stage 4 found 0 matching 60s/216e5 setInterval() calls for monitorFn='$($report.MonitorFn)' (timerVar='$($report.TimerVar)'). TikTok may have changed or already fixed the 60s timer."
        return [pscustomobject]$report
    }

    if ($hits.Count -gt 1) {
        $posList = ($hits | ForEach-Object { "@$($_.MatchStart)" }) -join ', '
        $report.Status = 'Ambiguous'
        $report.Reason = "Stage 4 found $($hits.Count) matches ($posList). Refusing to guess - exact unique match (1) is required."
        return [pscustomobject]$report
    }

    # Exactly ONE unambiguous match!
    $hit = $hits[0]
    $report.MatchStart     = $hit.MatchStart
    $report.MatchLength    = $hit.MatchLength
    $report.MatchText      = $hit.MatchText
    $report.IntervalStart  = $hit.IntervalStart
    $report.IntervalLength = $hit.IntervalLength
    $report.IntervalValue  = $hit.IntervalValue

    # Capture compact readable context for before/after diff display (fits <= 80 cols)
    $ctxStart = [Math]::Max(0, $hit.MatchStart - 16)
    $ctxEnd   = [Math]::Min($Text.Length, $hit.MatchStart + $hit.MatchLength + 10)
    $rawCtx   = $Text.Substring($ctxStart, $ctxEnd - $ctxStart) -replace "[\r\n\t]+", ' '
    $report.ContextBefore = $rawCtx

    if ($hit.IntervalValue -eq $PATCHED_INTERVAL) {
        $report.Status       = 'AlreadyPatched'
        $report.Reason       = "Timer interval is already set to $PATCHED_INTERVAL (6 hours)."
        $report.ContextAfter = $rawCtx
    }
    else {
        $report.Status = 'Unpatched'
        $report.Reason = "Found active 60-second GetMonitorInfos timer ('$($hit.IntervalValue)')."
        $relIdx = $hit.IntervalStart - $ctxStart
        $ctxAfterRaw = $Text.Substring($ctxStart, $relIdx) + $PATCHED_INTERVAL + $Text.Substring($hit.IntervalStart + $hit.IntervalLength, $ctxEnd - ($hit.IntervalStart + $hit.IntervalLength))
        $report.ContextAfter = $ctxAfterRaw -replace "[\r\n\t]+", ' '
    }

    return [pscustomobject]$report
}

# ==============================================================================
# Core Actions: Check (Dry-Run), Apply, Revert
# ==============================================================================
function Show-AnalysisDetails {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Bundle,
        [Parameter(Mandatory = $true)]$Analysis
    )
    $bakPath = "$Path.bak"
    $bakInfo = if (Test-Path -LiteralPath $bakPath -PathType Leaf) {
        "Present ($bakPath)"
    }
    else {
        'None'
    }

    Write-Host ''
    Write-Host "  Target file  : $Path" -ForegroundColor White
    $sizeFmt = $Bundle.ByteLength.ToString('N0', [System.Globalization.CultureInfo]::InvariantCulture)
    Write-Host ("  File size    : {0} bytes (UTF-8{1})" -f $sizeFmt, $(if ($Bundle.HasBom) { ' + BOM' } else { ', no BOM' })) -ForegroundColor Gray
    Write-Host "  SHA-256      : $($Bundle.Sha256)" -ForegroundColor Gray
    Write-Host "  Backup (.bak): $bakInfo" -ForegroundColor Gray
    Write-Host "  Scan time    : $($Analysis.ElapsedMs) ms" -ForegroundColor DarkGray
    Write-Host ''
    Write-Host '  Anchor Resolution:' -ForegroundColor Cyan
    Write-Host ("    Stage 1 (ls_config.GetMonitorInfos RPC)  : {0}" -f $(if ($Analysis.RpcFn) { $Analysis.RpcFn } else { '<inlined/none>' })) -ForegroundColor Gray
    Write-Host ("    Stage 2 ([getMonitorInfo] error: wrapper): {0}" -f $(if ($Analysis.MonitorFn) { $Analysis.MonitorFn } else { '<not found>' })) -ForegroundColor Gray
    Write-Host ("    Stage 3 (stopCollectPowerAndMonitor var) : {0}" -f $(if ($Analysis.TimerVar) { $Analysis.TimerVar } else { '<not found>' })) -ForegroundColor Gray
    Write-Host ("    Stage 4 (setInterval matches)            : {0}" -f $Analysis.MatchCount) -ForegroundColor Gray
    if ($Analysis.Strategy) {
        Write-Host ("    Strategy                                 : {0}" -f $Analysis.Strategy) -ForegroundColor DarkGray
    }
    Write-Host ''
}

function Write-DiffBlock {
    param(
        [Parameter(Mandatory = $true)][string]$Heading,
        [Parameter(Mandatory = $true)][string]$Before,
        [Parameter(Mandatory = $true)][string]$After
    )
    Write-Host ''
    Write-Host "  $Heading" -ForegroundColor Cyan
    Write-Host ("    - ...{0}..." -f $Before) -ForegroundColor Red
    Write-Host ("    + ...{0}..." -f $After)  -ForegroundColor Green
}

function Invoke-CheckAction {
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        Write-Info 'Running read-only status check (Dry-Run)...'
        $running = @(Get-RunningTTLSProcesses -TargetBundlePath $Path)
        if ($running.Count -gt 0) {
            Write-Warn "TikTok LIVE Studio is currently running ($($running.Count) process(es)). Close it before applying or reverting."
        }

        $bundle   = Read-BundleExact -Path $Path
        $analysis = Analyze-Bundle -Text $bundle.Text
        Show-AnalysisDetails -Path $Path -Bundle $bundle -Analysis $analysis

        switch ($analysis.Status) {
            'Unpatched' {
                Write-Warn "STATUS: UNPATCHED - 60-second GetMonitorInfos timer detected (interval: $($analysis.IntervalValue))."
                Write-DiffBlock -Heading 'Planned single-site edit:' -Before $analysis.ContextBefore -After $analysis.ContextAfter
                return 0
            }
            'AlreadyPatched' {
                Write-Ok "STATUS: ALREADY PATCHED - Timer is set to $PATCHED_INTERVAL (6 hours). No action needed."
                Write-Host ("    = ...{0}..." -f $analysis.ContextBefore) -ForegroundColor Green
                return 0
            }
            'Ambiguous' {
                Write-Err "STATUS: AMBIGUOUS - $($analysis.Reason)"
                return 1
            }
            default {
                Write-Err "STATUS: NOT FOUND - $($analysis.Reason)"
                return 1
            }
        }
    }
    catch {
        if (Test-IsUnauthorizedException -Exception $_.Exception) {
            Write-ElevationHint -TargetPath $Path
        }
        else {
            Write-Err "Failed to inspect '$Path': $($_.Exception.Message)"
        }
        return 1
    }
}

function Invoke-ApplyAction {
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        if (-not (Assert-TTLSNotRunning -TargetBundlePath $Path)) { return 1 }

        $bundle   = Read-BundleExact -Path $Path
        $analysis = Analyze-Bundle -Text $bundle.Text
        Show-AnalysisDetails -Path $Path -Bundle $bundle -Analysis $analysis

        # Rule: If ALREADY PATCHED, NEVER touch main-bundle.js or .bak!
        if ($analysis.Status -eq 'AlreadyPatched') {
            Write-Ok "Already patched (interval = $PATCHED_INTERVAL). File and backup were NOT modified."
            return 0
        }

        if ($analysis.Status -ne 'Unpatched') {
            Write-Err "Refusing to patch: $($analysis.Reason)"
            Write-Info 'No files were modified.'
            return 1
        }

        # Pre-check write permissions before touching anything (clean message, no exception wall)
        $perm = Test-BundleWriteAccess -Path $Path
        if (-not $perm.CanWrite) {
            if ($perm.IsAdminNeeded) {
                Write-ElevationHint -TargetPath $Path
            }
            else {
                Write-Err "Cannot write to '$Path': $($perm.Reason)"
            }
            return 1
        }

        # Perform surgical single-interval replacement in memory
        $newText = $bundle.Text.Substring(0, $analysis.IntervalStart) +
                   $PATCHED_INTERVAL +
                   $bundle.Text.Substring($analysis.IntervalStart + $analysis.IntervalLength)

        # Self-verify patched buffer in memory BEFORE writing anything to disk
        $verifyMem = Analyze-Bundle -Text $newText
        if ($verifyMem.Status -ne 'AlreadyPatched' -or $verifyMem.MatchCount -ne 1) {
            Write-Err "Internal safety check failed after in-memory transform (status=$($verifyMem.Status), count=$($verifyMem.MatchCount)). Aborting without modifying disk!"
            return 1
        }

        # Protected Backup Logic:
        #   - We ALREADY proved above that current main-bundle.js is UNPATCHED (fresh original).
        #   - If .bak does not exist: create .bak from original.
        #   - If .bak exists with SAME SHA-256: keep as-is.
        #   - If .bak exists with DIFFERENT SHA-256 (in-place TTLS update in same folder):
        #     archive previous .bak with its short SHA-256 and update main-bundle.js.bak
        #     with the NEW unpatched original so Restore never reverts to an outdated version!
        $bakPath = "$Path.bak"
        if (-not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
            [System.IO.File]::Copy($Path, $bakPath, $false)
            $bakSha = Get-FileSha256 -Path $bakPath
            if ($bakSha -ne $bundle.Sha256) {
                Write-Err 'Backup SHA-256 verification failed! Aborting patch.'
                return 1
            }
            Write-Ok "Original backup created : $bakPath"
        }
        else {
            $existingBakSha = Get-FileSha256 -Path $bakPath
            if ($existingBakSha -eq $bundle.Sha256) {
                Write-Ok "Existing clean backup verified (SHA-256 matches original): $bakPath"
            }
            else {
                $oldShort    = $existingBakSha.Substring(0, 8)
                $archivePath = "$Path.$oldShort.old.bak"
                if (-not (Test-Path -LiteralPath $archivePath -PathType Leaf)) {
                    [System.IO.File]::Copy($bakPath, $archivePath, $false)
                }
                $tmpBak = "$bakPath.ttlsbak.$PID.tmp"
                try {
                    [System.IO.File]::Copy($Path, $tmpBak, $true)
                    [System.IO.File]::Copy($tmpBak, $bakPath, $true)
                }
                finally {
                    if (Test-Path -LiteralPath $tmpBak) {
                        Remove-Item -LiteralPath $tmpBak -Force -ErrorAction SilentlyContinue
                    }
                }
                $newBakSha = Get-FileSha256 -Path $bakPath
                if ($newBakSha -ne $bundle.Sha256) {
                    Write-Err 'Updated backup SHA-256 verification failed! Aborting patch.'
                    return 1
                }
                Write-Warn "In-place TTLS update detected: archived previous backup to $archivePath"
                Write-Ok   "Updated primary backup (.bak) with the new unpatched original: $bakPath"
            }
        }

        # Atomic write of patched main-bundle.js
        Write-BundleAtomic -Path $Path -Text $newText -HasBom $bundle.HasBom

        # Post-write disk verification
        $afterBundle = Read-BundleExact -Path $Path
        $afterCheck  = Analyze-Bundle -Text $afterBundle.Text
        if ($afterCheck.Status -ne 'AlreadyPatched') {
            Write-Err 'Post-write verification failed! Restoring original backup...'
            [System.IO.File]::Copy($bakPath, $Path, $true)
            return 1
        }

        Write-Host ''
        Write-Ok 'Patch applied and verified successfully!'
        Write-DiffBlock -Heading 'Diff:' -Before $analysis.ContextBefore -After $analysis.ContextAfter
        Write-Host ''
        Write-Host "  Original SHA-256 : $($bundle.Sha256)" -ForegroundColor Gray
        Write-Host "  Patched  SHA-256 : $($afterBundle.Sha256)" -ForegroundColor Green
        Write-Host "  Backup path      : $bakPath" -ForegroundColor Gray
        Write-Host ''
        Write-Info 'Tip: Minimize the main TikTok LIVE Studio window while gaming (floating chat on a 2nd monitor is fine).'
        return 0
    }
    catch {
        if (Test-IsUnauthorizedException -Exception $_.Exception) {
            Write-ElevationHint -TargetPath $Path
        }
        else {
            Write-Err "Unexpected error while applying patch: $($_.Exception.Message)"
        }
        return 1
    }
}

function Invoke-RevertAction {
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        if (-not (Assert-TTLSNotRunning -TargetBundlePath $Path)) { return 1 }

        $bakPath = "$Path.bak"
        if (-not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
            $dir     = Split-Path -Path $Path -Parent
            $fname   = Split-Path -Path $Path -Leaf
            $altBaks = @(Get-ChildItem -LiteralPath $dir -Filter "$fname.*.bak" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
            if ($altBaks.Count -gt 0) {
                $bakPath = $altBaks[0].FullName
                Write-Info "Primary .bak not found; using newest archived backup: $bakPath"
            }
            else {
                Write-Err "No backup file found at: $Path.bak"
                Write-Info 'Nothing was modified.'
                return 1
            }
        }

        # Verify backup file before restoring
        $bakBundle   = Read-BundleExact -Path $bakPath
        $bakAnalysis = Analyze-Bundle -Text $bakBundle.Text
        if ($bakAnalysis.Status -eq 'AlreadyPatched') {
            Write-Err "Refusing to restore: '$bakPath' is itself ALREADY PATCHED, not an unpatched original!"
            return 1
        }

        $perm = Test-BundleWriteAccess -Path $Path
        if (-not $perm.CanWrite) {
            if ($perm.IsAdminNeeded) {
                Write-ElevationHint -TargetPath $Path
            }
            else {
                Write-Err "Cannot write to '$Path': $($perm.Reason)"
            }
            return 1
        }

        $beforeSha = Get-FileSha256 -Path $Path
        $tmpPath   = "$Path.ttlsrevert.$PID.tmp"
        try {
            [System.IO.File]::Copy($bakPath, $tmpPath, $true)
            [System.IO.File]::Copy($tmpPath, $Path, $true)
        }
        finally {
            if (Test-Path -LiteralPath $tmpPath) {
                Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
            }
        }

        $restoredSha = Get-FileSha256 -Path $Path
        if ($restoredSha -ne $bakBundle.Sha256) {
            Write-Err "SHA-256 mismatch after restore! Expected $($bakBundle.Sha256), got $restoredSha."
            return 1
        }

        Write-Host ''
        Write-Ok 'Original main-bundle.js restored and SHA-256 verified!'
        Write-Host "  Restored from    : $bakPath" -ForegroundColor Gray
        Write-Host "  Previous SHA-256 : $beforeSha" -ForegroundColor Gray
        Write-Host "  Restored SHA-256 : $restoredSha" -ForegroundColor Green
        Write-Host "  Status           : $($bakAnalysis.Status)" -ForegroundColor Gray
        return 0
    }
    catch {
        if (Test-IsUnauthorizedException -Exception $_.Exception) {
            Write-ElevationHint -TargetPath $Path
        }
        else {
            Write-Err "Unexpected error while restoring backup: $($_.Exception.Message)"
        }
        return 1
    }
}

# ==============================================================================
# Interactive Target Selection & Menu
# ==============================================================================
function Select-TargetBundleInteractive {
    param(
        [string]$InitialPath,
        [switch]$AlwaysPrompt
    )

    $found = @(Find-TTLSBundles -ExplicitPath $InitialPath)

    # Auto-select on initial startup when exactly 1 installation is found;
    # when user explicitly invokes [4] Change Target (-AlwaysPrompt), ALWAYS show the picker!
    if ((-not $AlwaysPrompt) -and ($found.Count -eq 1)) {
        return $found[0].Path
    }

    if ($found.Count -ge 1) {
        Write-Host ''
        Write-Info "Detected $($found.Count) TikTok LIVE Studio installation(s):"
        for ($i = 0; $i -lt $found.Count; $i++) {
            $tag = if ($found[$i].IsActive) { '[ACTIVE]' } else { '        ' }
            Write-Host ("  [{0}] {1} v{2} - {3} ({4})" -f ($i + 1), $tag, $found[$i].Version, $found[$i].Path, $found[$i].Source) -ForegroundColor White
        }
        Write-Host '  [M] Enter or drag-and-drop a custom path manually' -ForegroundColor Cyan
        if ($AlwaysPrompt) {
            Write-Host '  [C] Cancel (keep current target)' -ForegroundColor Gray
        }
        else {
            Write-Host '  [Q] Quit' -ForegroundColor Gray
        }
        Write-Host ''

        $promptText = if ($AlwaysPrompt) {
            if ($found.Count -eq 1) { 'Select [1], [M] Manual, or [C] Cancel' } else { "Select [1-$($found.Count)], [M] Manual, or [C] Cancel" }
        }
        else {
            "Select [1-$($found.Count)] (Enter for [1]), [M] Manual, or [Q] Quit"
        }

        while ($true) {
            $choice = (Read-Host $promptText).Trim()
            if ([string]::IsNullOrEmpty($choice)) {
                if ($AlwaysPrompt) { return $null }
                return $found[0].Path
            }
            if ($AlwaysPrompt -and $choice -match '^[CcQq]$') { return $null }
            if ((-not $AlwaysPrompt) -and $choice -match '^[Qq]$') { return $null }
            if ($choice -match '^[Mm]$') { break }
            $num = 0
            if ([int]::TryParse($choice, [ref]$num) -and $num -ge 1 -and $num -le $found.Count) {
                return $found[$num - 1].Path
            }
            Write-Warn 'Invalid selection.'
        }
    }
    else {
        Write-Warn 'Could not auto-detect TikTok LIVE Studio main-bundle.js.'
    }

    # Manual entry / drag-and-drop fallback
    $exitHint = if ($AlwaysPrompt) { 'C to cancel' } else { 'Q to quit' }
    while ($true) {
        Write-Host ''
        Write-Info 'You can paste or drag-and-drop a TikTok LIVE Studio folder, .exe, .lnk shortcut, or main-bundle.js.'
        $manual = Read-Host "Enter path (or $exitHint)"
        if ([string]::IsNullOrWhiteSpace($manual)) {
            if ($AlwaysPrompt) { return $null }
            continue
        }
        if ($AlwaysPrompt -and $manual.Trim() -match '^[CcQq]$') { return $null }
        if ((-not $AlwaysPrompt) -and $manual.Trim() -match '^[Qq]$') { return $null }
        try {
            $resolved = @(Find-TTLSBundles -ExplicitPath $manual)
        }
        catch {
            if (Test-IsUnauthorizedException -Exception $_.Exception) {
                Write-ElevationHint -TargetPath $manual
            }
            else {
                Write-Err $_.Exception.Message
            }
            continue
        }
        if ($resolved.Count -ge 1) {
            return $resolved[0].Path
        }
        Write-Err "Could not find main-bundle.js at: $manual"
    }
}

# ==============================================================================
# Main Entry Point
# ==============================================================================
try {
    Write-Banner

    $modeCount = ([int]$Apply.IsPresent) + ([int]$Revert.IsPresent) + ([int]$Check.IsPresent)
    if ($modeCount -gt 1) {
        Write-Err 'Specify only one of -Apply, -Revert, or -Check.'
        exit 1
    }

    # Non-interactive CLI mode
    if ($modeCount -eq 1) {
        try {
            $candidates = @(Find-TTLSBundles -ExplicitPath $BundlePath)
        }
        catch {
            if (Test-IsUnauthorizedException -Exception $_.Exception) {
                Write-ElevationHint -TargetPath $BundlePath
            }
            else {
                Write-Err $_.Exception.Message
            }
            exit 1
        }

        if ($candidates.Count -eq 0) {
            if ($BundlePath) {
                Write-Err "Could not find main-bundle.js at: $BundlePath"
            }
            else {
                Write-Err 'Could not auto-detect TikTok LIVE Studio. Pass -BundlePath "<path to main-bundle.js or install folder>".'
            }
            exit 1
        }

        $target = $candidates[0].Path
        if ($candidates.Count -gt 1 -and -not $candidates[0].IsActive) {
            Write-Warn "Multiple installations detected and none marked active via launcher_config.json:"
            foreach ($c in $candidates) { Write-Host "  - $($c.Path) ($($c.Source))" -ForegroundColor Yellow }
            Write-Err 'Pass -BundlePath explicitly to choose the exact target.'
            exit 1
        }

        if ($Check)  { exit (Invoke-CheckAction  -Path $target) }
        if ($Apply)  { exit (Invoke-ApplyAction  -Path $target) }
        if ($Revert) { exit (Invoke-RevertAction -Path $target) }
    }

    # Interactive Menu Mode
    try {
        $targetPath = Select-TargetBundleInteractive -InitialPath $BundlePath
    }
    catch {
        if (Test-IsUnauthorizedException -Exception $_.Exception) {
            Write-ElevationHint -TargetPath $BundlePath
        }
        else {
            Write-Err $_.Exception.Message
        }
        exit 1
    }

    if (-not $targetPath) {
        Write-Info 'Exiting.'
        exit 0
    }

    while ($true) {
        Write-Host ''
        Write-Host '------------------------------------------------------------------------' -ForegroundColor DarkCyan
        Write-Host "  Target: $targetPath" -ForegroundColor White
        Write-Host '------------------------------------------------------------------------' -ForegroundColor DarkCyan
        Write-Host '  [1] Apply Fix       (change 60s GetMonitorInfos timer -> 6 hours)' -ForegroundColor Green
        Write-Host '  [2] Restore Backup  (revert main-bundle.js from .bak)' -ForegroundColor Yellow
        Write-Host '  [3] Check Status    (read-only dry-run & anchor verification)' -ForegroundColor Cyan
        Write-Host '  [4] Change Target   (pick another path / installation)' -ForegroundColor Gray
        Write-Host '  [Q] Quit' -ForegroundColor Gray
        Write-Host ''

        $sel = (Read-Host 'Choose an option [1/2/3/4/Q]').Trim()
        switch -Regex ($sel) {
            '^1$' { [void](Invoke-ApplyAction  -Path $targetPath) }
            '^2$' { [void](Invoke-RevertAction -Path $targetPath) }
            '^3$' { [void](Invoke-CheckAction  -Path $targetPath) }
            '^4$' {
                $newTarget = Select-TargetBundleInteractive -InitialPath '' -AlwaysPrompt
                if ($newTarget) {
                    $targetPath = $newTarget
                    Write-Ok "Target updated to: $targetPath"
                }
                else {
                    Write-Info 'Target unchanged.'
                }
            }
            '^[Qq]$' {
                Write-Host ''
                Write-Info 'Goodbye!'
                exit 0
            }
            default { Write-Warn 'Please choose 1, 2, 3, 4, or Q.' }
        }
    }
}
catch {
    if (Test-IsUnauthorizedException -Exception $_.Exception) {
        Write-ElevationHint -TargetPath $BundlePath
    }
    else {
        Write-Err "Unexpected error: $($_.Exception.Message)"
    }
    exit 1
}
