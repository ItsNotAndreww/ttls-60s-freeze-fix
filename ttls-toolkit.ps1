<#
.SYNOPSIS
    Modular patcher & diagnostics toolkit (v2.0.1) for TikTok LIVE Studio.
    Core fix eliminates the recurring 60-second ls_config.GetMonitorInfos freeze;
    optional modules disable AISDK_Server.exe GPU/respawn and block silent background
    auto-updates, plus safe Windows 11 .json MIME and TTStore config diagnostics/repair.

.DESCRIPTION
    All JavaScript patch modules target ONLY main-bundle.js using dynamic, update-proof
    unminified string anchors (never hardcoded minified identifiers), enforcing a strict
    unique-match gate (count == 1), atomic all-or-nothing writes, and a single untouched
    stock main-bundle.js.bak backup with SHA-256 verification.

    Modules:
      1. Freeze60s (Core)         - Changes hardcoded 60s GetMonitorInfos setInterval -> 216e5 (6h).
      2. DisableAISDK (Opt-in)    - Routes AISDK native loader to built-in no-op stub so
                                    AISDK_Server.exe / ggml-vulkan.dll never spawns or respawns.
      3. BlockSilentUpdate (Opt-in) - Blocks background polling & --back-update silent overwrites
                                    while preserving manual updates (--front-update).
      4. Diagnostics & Repair     - External read-only checks + repair for Win11 .json MIME
                                    registry blank-UI bug and TTStore config backup/restore
                                    (strictly allowlisted to services.json & localStore.json;
                                    never touches login.json).

.PARAMETER Apply
    Apply patch changes non-interactively. With no opt-in switches, ensures Freeze60s is ON.

.PARAMETER All
    1-flag CLI shorthand equivalent to: -Apply -DisableAISDK -BlockSilentUpdate.
    Can be combined sequentially with diagnostics/config flags (e.g. -All -BackupConfig).

.PARAMETER Revert
    Restore the full untouched stock main-bundle.js from .bak non-interactively.

.PARAMETER Check
    Read-only dry-run: inspect all 3 JS modules + quick Win11 .json MIME & TTStore summary.

.PARAMETER BundlePath
    Optional explicit path to main-bundle.js, TikTok LIVE Studio folder, .exe, or .lnk shortcut.

.PARAMETER DisableAISDK
    Opt-in switch: enable the AISDK_Server.exe kill-switch module.

.PARAMETER EnableAISDK
    Toggle OFF the AISDK_Server.exe kill-switch module (restore stock AISDK loader bytes).

.PARAMETER BlockSilentUpdate
    Opt-in switch: enable the Block Silent Background Auto-Updates module.

.PARAMETER AllowSilentUpdate
    Toggle OFF the Block Silent Background Auto-Updates module.

.PARAMETER DisableFreeze60s
    Toggle OFF the 60s freeze fix module individually (restores original timer interval).

.PARAMETER Diagnostics
    Run read-only external diagnostics (Win11 .json MIME + TTStore config health).

.PARAMETER FixJsonMime
    Backup and repair the Windows .json Content Type MIME registry entry to application/json.

.PARAMETER BackupConfig
    Create a timestamped backup of TTStore allowlisted configs (services.json & localStore.json only).

.PARAMETER RestoreConfig
    Restore the newest verified TTStore config backup (requires TTLS to be closed).

.PARAMETER ConfigDir
    Optional explicit TTStore directory override (defaults to %AppData%\TikTok LIVE Studio\TTStore).

.EXAMPLE
    .\ttls-toolkit.ps1
    Launches the interactive v2.0.1 menu.

.EXAMPLE
    .\ttls-toolkit.ps1 -Check
    Runs a read-only dry-run against the auto-detected installation.

.EXAMPLE
    .\ttls-toolkit.ps1 -All
    Applies all 3 JS patch modules atomically (shorthand for -Apply -DisableAISDK -BlockSilentUpdate).
#>

[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$All,
    [switch]$Revert,
    [switch]$Check,
    [string]$BundlePath,

    [switch]$DisableAISDK,
    [switch]$EnableAISDK,
    [switch]$BlockSilentUpdate,
    [switch]$AllowSilentUpdate,
    [switch]$DisableFreeze60s,

    [switch]$Diagnostics,
    [switch]$FixJsonMime,
    [switch]$BackupConfig,
    [switch]$RestoreConfig,
    [string]$ConfigDir
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ==============================================================================
# Constants
# ==============================================================================
$SCRIPT_VERSION      = '2.0.1'
$PATCHED_INTERVAL    = '216e5'          # 21,600,000 ms = 6 hours (< 2^31-1 ms limit)
$TAG_AISDK_OFF       = '/*TTLS_FIX_AISDK_OFF*/'
$TAG_NO_SILENT_UPD   = '/*TTLS_FIX_NO_SILENT_UPDATE*/'
$MAX_BUNDLE_BYTES    = 50 * 1024 * 1024 # 50 MB safety cap (real main-bundle.js is ~7-10 MB)
$TTSTORE_ALLOWLIST   = @('services.json', 'localStore.json')
$TTSTORE_BACKUP_DIR  = '_ttls_fix_backups'
$STALE_CRASH_FLAGS   = @(
    'TikTok LIVE Studio.exe.flag',
    'install_check_file_failed.flag'
)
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
    Write-Host ("  TikTok LIVE Studio - Freeze Fix & Toolkit  (v{0})" -f $SCRIPT_VERSION) -ForegroundColor Cyan
    Write-Host '========================================================================' -ForegroundColor Cyan
}

function Write-Info    ([string]$Msg) { Write-Host "[INFO]  $Msg" -ForegroundColor Gray }
function Write-Ok      ([string]$Msg) { Write-Host "[OK]    $Msg" -ForegroundColor Green }
function Write-Warn    ([string]$Msg) { Write-Host "[WARN]  $Msg" -ForegroundColor Yellow }
function Write-Err     ([string]$Msg) { Write-Host "[ERROR] $Msg" -ForegroundColor Red }

function Format-StatusBadge {
    param([string]$Status)
    switch ($Status) {
        'Patched'   { return '[PATCHED]        ' }
        'Unpatched' { return '[UNPATCHED]      ' }
        'Partial'   { return '[PARTIAL]        ' }
        'Ambiguous' { return '[ANCHOR MISMATCH]' }
        'NotFound'  { return '[ANCHOR MISMATCH]' }
        default     { return '[UNKNOWN]        ' }
    }
}

function Get-StatusColor {
    param([string]$Status)
    switch ($Status) {
        'Patched'   { return 'Green' }
        'Unpatched' { return 'Yellow' }
        'Partial'   { return 'DarkYellow' }
        default     { return 'Red' }
    }
}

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
        $mb    = [Math]::Round($len / 1MB, 1).ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
        $maxMb = [int]($MAX_BUNDLE_BYTES / 1MB)
        throw (New-Object System.IO.InvalidDataException("File is too large ($mb MB; max allowed is $maxMb MB) - refusing to load into memory."))
    }
}

function Assert-ValidJsBundleFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    Assert-BundleFileSize -Path $Path

    $probeLen = 8192
    $buf      = New-Object byte[] $probeLen
    $fs       = [System.IO.File]::OpenRead($Path)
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
    $bytes   = [System.IO.File]::ReadAllBytes($Path)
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
    # Preserve exact BOM presence (default UTF-8 without BOM for main-bundle.js)
    $enc   = New-Object System.Text.UTF8Encoding($false, $true)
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
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            try {
                [System.IO.File]::Replace($tmpPath, $Path, $null, $true)
            }
            catch {
                # Fallback if Replace is blocked on cross-filesystem / special ACL
                [System.IO.File]::Copy($tmpPath, $Path, $true)
            }
        }
        else {
            [System.IO.File]::Move($tmpPath, $Path)
        }
    }
    finally {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Write-Utf8NoBomText {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content
    )
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $enc)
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
    param(
        [string]$TargetPath,
        [switch]$Quiet
    )
    if ($Quiet) {
        Write-Host ''
        Write-Err 'Administrator permission is required to modify this location.'
        Write-Info 'Right-click RUN_TOOLKIT.bat -> "Run as administrator" and try again.'
        return
    }
    Write-Err "Access denied while modifying: $TargetPath"
    Write-Warn 'This location requires Administrator privileges (e.g. Program Files or HKLM registry).'
    Write-Warn 'Please right-click RUN_TOOLKIT.bat and select "Run as administrator", then try again.'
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
    $pathRoot = [System.IO.Path]::GetPathRoot($root)
    if ($root.TrimEnd('\') -ieq $pathRoot.TrimEnd('\')) { return $null }
    return $root.TrimEnd('\')
}

function Get-RunningTTLSProcesses {
    param([string]$TargetBundlePath = '')

    $byPid         = @{}
    $installRoot   = Get-TTLSInstallRootFromBundlePath -Path $TargetBundlePath
    $installPrefix = if ($installRoot) { "$installRoot\" } else { $null }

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
    param(
        [string]$TargetBundlePath = '',
        [switch]$Quiet
    )

    $running = @(Get-RunningTTLSProcesses -TargetBundlePath $TargetBundlePath)
    if ($running.Count -gt 0) {
        if ($Quiet) {
            Write-Host ''
            Write-Err ("TikTok LIVE Studio is currently running ({0} process{1})." -f $running.Count, $(if ($running.Count -eq 1) { '' } else { 'es' }))
            Write-Info 'Close it from the Windows system tray (right-click -> Quit) and try again.'
            return $false
        }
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
# Auto-Detection of main-bundle.js (Read-Only Registry + Shortcuts + Drives)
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

function Get-VersionFromBundlePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return 'unknown' }
    if ($Path -match '\\([^\\]+)\\resources\\app\\electron\\main-bundle\.js$') {
        return $Matches[1]
    }
    return 'custom'
}

function Clean-UserInputPath {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    $s = $Raw.Trim()
    if ($s -match '^&\s+([''"])(.+)\1$') {
        $q = $Matches[1]
        $s = $Matches[2].Trim()
        if ($q -eq "'") { $s = $s.Replace("''", "'") }
    }
    elseif ($s -match '^([''"])(.+)\1$') {
        $q = $Matches[1]
        $s = $Matches[2].Trim()
        if ($q -eq "'") { $s = $s.Replace("''", "'") }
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
    $clean = $clean -replace ',\s*-?\d+$', ''
    if ($clean -match '^"([^"]+)"') {
        $clean = $Matches[1]
    }
    else {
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

    # 0. Direct electron folder fallback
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
    $activeVer   = $null
    $activeFull  = $null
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

    # 2. Check registry DisplayVersion hint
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

    # 4. Flat install / version-folder fallback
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
                $parentDir = Split-Path -Path $exeDir -Parent
                if ($parentDir -and (Test-Path -LiteralPath (Join-Path $parentDir 'launcher_config.json') -PathType Leaf -ErrorAction SilentlyContinue)) {
                    foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $parentDir -Origin 'Explicit executable')) {
                        $candidates.Add($f)
                    }
                }
            }
            elseif ($ext -eq '.js') {
                Assert-ValidJsBundleFile -Path $full
                $ver = Get-VersionFromBundlePath -Path $full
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
            $ver  = if ($e.PSObject.Properties['DisplayVersion']) { [string]$e.DisplayVersion } else { '' }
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

    # 2. Desktop (User + Public) and Start Menu (.lnk shortcuts)
    foreach ($sDir in @(Find-TTLSInstallDirsFromShortcuts -ShortcutRoots $ShortcutRoots)) {
        foreach ($f in @(Resolve-BundlesInInstallDir -RootDir $sDir -Origin 'Shortcut (.lnk)')) {
            $candidates.Add($f)
        }
    }

    # 3. Standard paths + depth-1 scan across ready fixed local drives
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
# Shared String & Brace Scanning Helpers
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

function Format-CompactContext {
    param(
        [string]$Text,
        [int]$Start,
        [int]$End
    )
    $s = [Math]::Max(0, $Start)
    $e = [Math]::Min($Text.Length, $End)
    return ($Text.Substring($s, $e - $s) -replace "[\r\n\t]+", ' ')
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

# ==============================================================================
# MODULE 1: Freeze60s - 60-Second GetMonitorInfos Timer Fix (Core / Default)
#   Zero hardcoded minified identifiers; 4-stage anchor cross-validation.
# ==============================================================================
function Analyze-ModuleFreeze60s {
    param([Parameter(Mandatory = $true)][string]$Text)

    $idPat = '[A-Za-z_$][A-Za-z0-9_$]*'
    $sw    = [System.Diagnostics.Stopwatch]::StartNew()

    $report = [ordered]@{
        Module         = 'Freeze60s'
        DisplayName    = '60s Monitor-Poll Freeze Fix (Core)'
        Status         = 'Unknown'   # Unpatched | Patched | NotFound | Ambiguous
        Reason         = ''
        RpcFn          = $null
        MonitorFn      = $null
        TimerVar       = $null
        Strategy       = ''
        MatchCount     = 0
        MatchStart     = -1
        MatchLength    = 0
        IntervalStart  = -1
        IntervalLength = 0
        IntervalValue  = ''
        ContextBefore  = ''
        ContextAfter   = ''
        ElapsedMs      = 0
    }

    # Stage 1: Resolve RPC helper from "ls_config.GetMonitorInfos"
    $rpcCandidates = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $rpcOffsets    = @(Find-AllLiteralOffsets -Text $Text -Needle 'ls_config.GetMonitorInfos')
    $reRpc         = New-Object System.Text.RegularExpressions.Regex(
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

    if ($rpcCandidates.Count -eq 0) {
        $expOffsets = @(Find-AllLiteralOffsets -Text $Text -Needle 'getMonitorInfo')
        $reExp      = New-Object System.Text.RegularExpressions.Regex(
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

    # Stage 2: Resolve monitor-polling wrapper from "[getMonitorInfo] error:"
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
        $wStart     = [Math]::Max(0, $off - 450)
        $prefix     = $Text.Substring($wStart, $off - $wStart)
        $hdrMatches = $reFnHeader.Matches($prefix)
        if ($hdrMatches.Count -gt 0) {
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
        $report.Reason    = "Stage 2 could not resolve monitor-polling wrapper via '[getMonitorInfo] error:'."
        $report.ElapsedMs = $sw.ElapsedMilliseconds
        return [pscustomobject]$report
    }
    elseif ($monCandidates.Count -gt 1) {
        $report.Status    = 'Ambiguous'
        $report.Reason    = "Stage 2 found multiple monitor-polling wrappers: $(@($monCandidates) -join ', ')"
        $report.ElapsedMs = $sw.ElapsedMilliseconds
        return [pscustomobject]$report
    }
    $report.MonitorFn = @($monCandidates)[0]

    # Stage 3: Cross-validate timer variable from "stopCollectPowerAndMonitor" -> clearInterval(<tv>)
    $tvCandidates = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $stopOffsets  = @(Find-AllLiteralOffsets -Text $Text -Needle 'stopCollectPowerAndMonitor')
    $reClearInt   = New-Object System.Text.RegularExpressions.Regex(
        "clearInterval\s*\(\s*(?<tv>$idPat)\s*\)",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )
    foreach ($off in $stopOffsets) {
        $wStart    = [Math]::Max(0, $off - 220)
        $prefix    = $Text.Substring($wStart, $off - $wStart)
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

    # Stage 4: Match the exact setInterval() calling MonitorFn on 60s or 216e5
    $monEsc = [regex]::Escape($report.MonitorFn)
    $cbPat  = "(?:(?:async\s*)?(?:\(\s*\)\s*=>|function\s*\(\s*\))\s*\{[^\}]{0,140}(?<![A-Za-z0-9_`$])$monEsc\s*\(\s*\)[^\}]{0,140}\}|(?:async\s*)?\(\s*\)\s*=>\s*(?:[^,{}()]{0,40})?(?<![A-Za-z0-9_`$])$monEsc\s*\(\s*\)(?:[^,{}()]{0,40})?|(?<![A-Za-z0-9_`$])$monEsc(?![A-Za-z0-9_`$]))"
    $intPat = "(?<interval>1e3\s*\*\s*60|60\s*\*\s*1e3|1000\s*\*\s*60|60\s*\*\s*1000|6e4|60000|60_000|$PATCHED_INTERVAL)"

    if ($report.TimerVar) {
        $tvEsc           = [regex]::Escape($report.TimerVar)
        $targetPat       = "(?<![A-Za-z0-9_`$])$tvEsc\s*=\s*setInterval\s*\(\s*$cbPat\s*,\s*$intPat\s*\)"
        $report.Strategy = 'Cross-validated (ls_config.GetMonitorInfos + [getMonitorInfo] error: + stopCollectPowerAndMonitor)'
    }
    else {
        $targetPat       = "(?<![A-Za-z0-9_`$])setInterval\s*\(\s*$cbPat\s*,\s*$intPat\s*\)"
        $report.Strategy = 'Monitor-wrapper anchored (ls_config.GetMonitorInfos + [getMonitorInfo] error:)'
    }

    $reTarget  = New-Object System.Text.RegularExpressions.Regex($targetPat, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
    $siOffsets = @(Find-AllLiteralOffsets -Text $Text -Needle 'setInterval')
    $hitsByPos = @{}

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
                    IntervalStart  = $gIntervalStart
                    IntervalLength = $m.Groups['interval'].Length
                    IntervalValue  = $m.Groups['interval'].Value
                }
            }
        }
    }

    $hits              = @($hitsByPos.Values | Sort-Object MatchStart)
    $report.MatchCount = $hits.Count
    $report.ElapsedMs  = $sw.ElapsedMilliseconds

    if ($hits.Count -eq 0) {
        $report.Status = 'NotFound'
        $report.Reason = "Stage 4 found 0 matching 60s/$PATCHED_INTERVAL setInterval() calls for monitorFn='$($report.MonitorFn)'."
        return [pscustomobject]$report
    }
    if ($hits.Count -gt 1) {
        $posList       = ($hits | ForEach-Object { "@$($_.MatchStart)" }) -join ', '
        $report.Status = 'Ambiguous'
        $report.Reason = "Stage 4 found $($hits.Count) matches ($posList). Strict unique match (1) required."
        return [pscustomobject]$report
    }

    $hit                   = $hits[0]
    $report.MatchStart     = $hit.MatchStart
    $report.MatchLength    = $hit.MatchLength
    $report.IntervalStart  = $hit.IntervalStart
    $report.IntervalLength = $hit.IntervalLength
    $report.IntervalValue  = $hit.IntervalValue

    $ctxStart             = [Math]::Max(0, $hit.MatchStart - 16)
    $ctxEnd               = [Math]::Min($Text.Length, $hit.MatchStart + $hit.MatchLength + 10)
    $report.ContextBefore = Format-CompactContext -Text $Text -Start $ctxStart -End $ctxEnd

    if ($hit.IntervalValue -eq $PATCHED_INTERVAL) {
        $report.Status       = 'Patched'
        $report.Reason       = "Timer interval is set to $PATCHED_INTERVAL (6 hours)."
        $report.ContextAfter = $report.ContextBefore
    }
    else {
        $report.Status       = 'Unpatched'
        $report.Reason       = "Active 60-second GetMonitorInfos timer detected ('$($hit.IntervalValue)')."
        $relIdx              = $hit.IntervalStart - $ctxStart
        $ctxAfterRaw         = $Text.Substring($ctxStart, $relIdx) + $PATCHED_INTERVAL + $Text.Substring($hit.IntervalStart + $hit.IntervalLength, $ctxEnd - ($hit.IntervalStart + $hit.IntervalLength))
        $report.ContextAfter = $ctxAfterRaw -replace "[\r\n\t]+", ' '
    }

    return [pscustomobject]$report
}

# ==============================================================================
# MODULE 2: DisableAISDK - AISDK_Server.exe Kill-Switch (Opt-in GPU/Respawn Fix)
#   Zero hardcoded minified identifiers; resolves built-in macOS no-op stub
#   via AI_API_IsServerAlive / AI_API_Initialize and cross-validates loader.
# ==============================================================================
function Analyze-ModuleDisableAISDK {
    param([Parameter(Mandatory = $true)][string]$Text)

    $idPat = '[A-Za-z_$][A-Za-z0-9_$]*'
    $sw    = [System.Diagnostics.Stopwatch]::StartNew()

    $report = [ordered]@{
        Module           = 'DisableAISDK'
        DisplayName      = 'AISDK_Server.exe Kill-Switch (Opt-in GPU/Respawn Fix)'
        Status           = 'Unknown'   # Unpatched | Patched | NotFound | Ambiguous
        Reason           = ''
        StubIds          = @()
        MatchedStubId    = $null
        MatchCount       = 0
        RetExprStart     = -1
        RetExprLength    = 0
        RetExprValue     = ''
        OrigExprValue    = ''
        PatchedExprValue = ''
        ContextBefore    = ''
        ContextAfter     = ''
        ElapsedMs        = 0
    }

    # Stage 1: Locate built-in no-op stub object via unminified method anchors
    #   AI_API_IsServerAlive(){return!1} + AI_API_Initialize(){return!1}
    $stubCandidates = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $aliveOffsets   = @(Find-AllLiteralOffsets -Text $Text -Needle 'AI_API_IsServerAlive')

    foreach ($off in $aliveOffsets) {
        # Scan backward from AI_API_IsServerAlive to find enclosing object literal '{'
        $openBrace = -1
        $depth     = 0
        $minScan   = [Math]::Max(0, $off - 300)
        for ($i = $off - 1; $i -ge $minScan; $i--) {
            $ch = $Text[$i]
            if ($ch -eq '}') {
                $depth++
            }
            elseif ($ch -eq '{') {
                if ($depth -eq 0) {
                    $openBrace = $i
                    break
                }
                $depth--
            }
        }
        if ($openBrace -lt 0) { continue }

        # Scan forward from openBrace to find matching closing '}'
        $closeBrace = -1
        $depth      = 0
        $maxScan    = [Math]::Min($Text.Length - 1, $openBrace + 1000)
        for ($i = $openBrace; $i -le $maxScan; $i++) {
            $ch = $Text[$i]
            if ($ch -eq '{') {
                $depth++
            }
            elseif ($ch -eq '}') {
                $depth--
                if ($depth -eq 0) {
                    $closeBrace = $i
                    break
                }
            }
        }
        if ($closeBrace -lt 0) { continue }

        $objBody = $Text.Substring($openBrace, ($closeBrace - $openBrace) + 1)
        $hasAlive = [regex]::IsMatch($objBody, 'AI_API_IsServerAlive\s*\(\s*\)\s*\{\s*return\s*!1\s*\}')
        $hasInit  = [regex]::IsMatch($objBody, 'AI_API_Initialize\s*\(\s*\)\s*\{\s*return\s*!1\s*\}')
        if (-not ($hasAlive -and $hasInit)) { continue }

        # Extract assigned object variable before '{' (e.g. "ues={...}")
        $preStart = [Math]::Max(0, $openBrace - 40)
        $preSlice = $Text.Substring($preStart, $openBrace - $preStart)
        $mObjVar  = [regex]::Match($preSlice, "(?<objVar>$idPat)\s*=\s*$")
        if ($mObjVar.Success) {
            $objVar = $mObjVar.Groups['objVar'].Value
            [void]$stubCandidates.Add($objVar)

            # Check for immediate alias assignment after '}' (e.g. ",Cqt=ues")
            $postLen   = [Math]::Min(60, $Text.Length - ($closeBrace + 1))
            $postSlice = $Text.Substring($closeBrace + 1, $postLen)
            $objEsc    = [regex]::Escape($objVar)
            $mAlias    = [regex]::Match($postSlice, "^\s*,\s*(?<aliasVar>$idPat)\s*=\s*$objEsc(?![A-Za-z0-9_`$])")
            if ($mAlias.Success) {
                [void]$stubCandidates.Add($mAlias.Groups['aliasVar'].Value)
            }
        }
    }

    $report.StubIds = @($stubCandidates)
    if ($stubCandidates.Count -eq 0) {
        $report.Status    = 'NotFound'
        $report.Reason    = 'Stage 1 could not resolve built-in AISDK no-op stub via AI_API_IsServerAlive/AI_API_Initialize.'
        $report.ElapsedMs = $sw.ElapsedMilliseconds
        return [pscustomobject]$report
    }

    # Stage 2: Locate AISDK native addon loader via process.getSystemVersion() + libAISDK_Client.node + AISDK_Client.node
    $loaderOffsets = @(Find-AllLiteralOffsets -Text $Text -Needle 'AISDK_Client.node')
    $reLoader      = New-Object System.Text.RegularExpressions.Regex(
        "process\.getSystemVersion\s*\(\s*\)[^\}]{0,200}return\s+(?<macStub>$idPat)\s*;?\s*\}[\s;]*return\s+(?<retExpr>[^;\}]{1,320}require\s*\(\s*[`"']\.\/aisdk\/AISDK_Client\.node[`"']\s*\)[^;\}]*)",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )

    $hitsByPos = @{}
    foreach ($off in $loaderOffsets) {
        $wStart = [Math]::Max(0, $off - 420)
        $wEnd   = [Math]::Min($Text.Length, $off + 80)
        $win    = $Text.Substring($wStart, $wEnd - $wStart)
        if ($win.IndexOf('process.getSystemVersion', [System.StringComparison]::Ordinal) -lt 0) { continue }
        if ($win.IndexOf('libAISDK_Client.node', [System.StringComparison]::Ordinal) -lt 0) { continue }

        foreach ($m in $reLoader.Matches($win)) {
            $macStub = $m.Groups['macStub'].Value
            # Cross-validate: macOS guard must return one of the Stage 1 resolved stub identifiers
            if (-not $stubCandidates.Contains($macStub)) { continue }

            $gRetStart = $wStart + $m.Groups['retExpr'].Index
            if (-not $hitsByPos.ContainsKey($gRetStart)) {
                $hitsByPos[$gRetStart] = [pscustomobject]@{
                    MatchStart    = $wStart + $m.Index
                    MatchLength   = $m.Length
                    MacStub       = $macStub
                    RetExprStart  = $gRetStart
                    RetExprLength = $m.Groups['retExpr'].Length
                    RetExprValue  = $m.Groups['retExpr'].Value
                }
            }
        }
    }

    $hits              = @($hitsByPos.Values | Sort-Object RetExprStart)
    $report.MatchCount = $hits.Count
    $report.ElapsedMs  = $sw.ElapsedMilliseconds

    if ($hits.Count -eq 0) {
        $report.Status = 'NotFound'
        $report.Reason = "Stage 2 found 0 cross-validated AISDK loader matches (Stage 1 stub candidates: $($report.StubIds -join ', '))."
        return [pscustomobject]$report
    }
    if ($hits.Count -gt 1) {
        $posList       = ($hits | ForEach-Object { "@$($_.RetExprStart)" }) -join ', '
        $report.Status = 'Ambiguous'
        $report.Reason = "Stage 2 found $($hits.Count) AISDK loader matches ($posList). Strict unique match (1) required."
        return [pscustomobject]$report
    }

    $hit                  = $hits[0]
    $stubId               = $hit.MacStub
    $report.MatchedStubId = $stubId
    $report.RetExprStart  = $hit.RetExprStart
    $report.RetExprLength = $hit.RetExprLength
    $report.RetExprValue  = $hit.RetExprValue

    $tagEsc     = [regex]::Escape($TAG_AISDK_OFF)
    $stubEsc    = [regex]::Escape($stubId)
    $mPatched   = [regex]::Match($hit.RetExprValue, "^$tagEsc$stubEsc\|\|\((?<orig>.+)\)$")

    $ctxStart             = [Math]::Max(0, $hit.RetExprStart - 22)
    $ctxEnd               = [Math]::Min($Text.Length, $hit.RetExprStart + $hit.RetExprLength + 6)
    $report.ContextBefore = Format-CompactContext -Text $Text -Start $ctxStart -End $ctxEnd

    if ($mPatched.Success) {
        $report.Status           = 'Patched'
        $report.OrigExprValue    = $mPatched.Groups['orig'].Value
        $report.PatchedExprValue = $hit.RetExprValue
        $report.Reason           = "AISDK loader short-circuits to built-in no-op stub '$stubId'."
        $report.ContextAfter     = $report.ContextBefore
    }
    else {
        $report.Status           = 'Unpatched'
        $report.OrigExprValue    = $hit.RetExprValue
        $report.PatchedExprValue = "${TAG_AISDK_OFF}${stubId}||($($hit.RetExprValue))"
        $report.Reason           = "AISDK loader loads native AISDK_Client.node (stub '$stubId' validated)."
        $relIdx                  = $hit.RetExprStart - $ctxStart
        $ctxAfterRaw             = $Text.Substring($ctxStart, $relIdx) + $report.PatchedExprValue + $Text.Substring($hit.RetExprStart + $hit.RetExprLength, $ctxEnd - ($hit.RetExprStart + $hit.RetExprLength))
        $report.ContextAfter     = $ctxAfterRaw -replace "[\r\n\t]+", ' '
    }

    return [pscustomobject]$report
}

# ==============================================================================
# MODULE 3: BlockSilentUpdate - Block Silent Background Auto-Updates Only (Opt-in)
#   Zero hardcoded minified identifiers; preserves manual updates (--front-update).
#   Site A: startPollingUpdateCheck() -> early return (blocks background polling/download).
#   Site B: async silentInstall(<p>)  -> if(<p>)return; (blocks --back-update only).
# ==============================================================================
function Analyze-ModuleBlockSilentUpdate {
    param([Parameter(Mandatory = $true)][string]$Text)

    $idPat = '[A-Za-z_$][A-Za-z0-9_$]*'
    $sw    = [System.Diagnostics.Stopwatch]::StartNew()

    $report = [ordered]@{
        Module             = 'BlockSilentUpdate'
        DisplayName        = 'Block Silent Background Auto-Updates (Opt-in)'
        Status             = 'Unknown'   # Unpatched | Patched | Partial | NotFound | Ambiguous
        Reason             = ''
        PollMatchCount     = 0
        InstallMatchCount  = 0
        BgFlagParam        = $null
        PollSite           = $null
        InstallSite        = $null
        ElapsedMs          = 0
    }

    $tagEsc = [regex]::Escape($TAG_NO_SILENT_UPD)

    # Site A: startPollingUpdateCheck() anchored on "[Updater] startPollingUpdateCheck" + "startPreDownload()" + "setInterval("
    $pollOffsets = @(Find-AllLiteralOffsets -Text $Text -Needle '[Updater] startPollingUpdateCheck')
    $rePollHdr   = New-Object System.Text.RegularExpressions.Regex(
        "startPollingUpdateCheck\s*\(\s*\)\s*\{(?<existingTag>$tagEsc\s*return\s*;)?",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )
    $pollHits = @{}
    foreach ($off in $pollOffsets) {
        $wStart = [Math]::Max(0, $off - 160)
        $wEnd   = [Math]::Min($Text.Length, $off + 360)
        $win    = $Text.Substring($wStart, $wEnd - $wStart)
        if ($win.IndexOf('startPreDownload', [System.StringComparison]::Ordinal) -lt 0) { continue }
        if ($win.IndexOf('setInterval', [System.StringComparison]::Ordinal) -lt 0) { continue }

        $preWin = $Text.Substring($wStart, $off - $wStart)
        $ms     = $rePollHdr.Matches($preWin)
        if ($ms.Count -gt 0) {
            $m      = $ms[$ms.Count - 1]
            $braceP = $wStart + $m.Index + $m.Value.IndexOf('{') + 1
            $tagGrp = $m.Groups['existingTag']
            if (-not $pollHits.ContainsKey($braceP)) {
                $isPatched = $tagGrp.Success
                $insText   = "${TAG_NO_SILENT_UPD}return;"
                $ctxStart  = [Math]::Max(0, $wStart + $m.Index - 8)
                $ctxEnd    = [Math]::Min($Text.Length, $braceP + $(if ($isPatched) { $tagGrp.Length + 34 } else { 34 }))
                $ctxBefore = Format-CompactContext -Text $Text -Start $ctxStart -End $ctxEnd
                $ctxAfter  = if ($isPatched) {
                    $ctxBefore
                }
                else {
                    $rel = $braceP - $ctxStart
                    ($Text.Substring($ctxStart, $rel) + $insText + $Text.Substring($braceP, $ctxEnd - $braceP)) -replace "[\r\n\t]+", ' '
                }
                $pollHits[$braceP] = [pscustomobject]@{
                    Name          = 'startPollingUpdateCheck'
                    InsertStart   = $braceP
                    TagLength     = if ($isPatched) { $tagGrp.Length } else { 0 }
                    InsertText    = $insText
                    IsPatched     = $isPatched
                    ContextBefore = $ctxBefore
                    ContextAfter  = $ctxAfter
                }
            }
        }
    }

    # Site B: async silentInstall(<p>) cross-validated with app_shell_cache_8311 & customArgs:[<p>?"--back-update":"--front-update"]
    $backOffsets = @(Find-AllLiteralOffsets -Text $Text -Needle '--back-update')
    $reCustomArg = New-Object System.Text.RegularExpressions.Regex(
        "customArgs\s*:\s*\[\s*(?<bgParam>$idPat)\s*\?\s*[`"']--back-update[`"']\s*:\s*[`"']--front-update[`"']\s*\]",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )
    $reSilentHdr = New-Object System.Text.RegularExpressions.Regex(
        "async\s+silentInstall\s*\(\s*(?<sigParam>$idPat)\s*\)\s*\{(?<existingTag>$tagEsc\s*if\s*\(\s*\k<sigParam>\s*\)\s*return\s*;)?",
        [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    )

    $installHits = @{}
    foreach ($off in $backOffsets) {
        $wStart = [Math]::Max(0, $off - 1050)
        $wEnd   = [Math]::Min($Text.Length, $off + 120)
        $win    = $Text.Substring($wStart, $wEnd - $wStart)
        if ($win.IndexOf('--front-update', [System.StringComparison]::Ordinal) -lt 0) { continue }
        if ($win.IndexOf('app_shell_cache_8311', [System.StringComparison]::Ordinal) -lt 0) { continue }

        $mArg = $reCustomArg.Match($win)
        if (-not $mArg.Success) { continue }
        $bgParam = $mArg.Groups['bgParam'].Value

        $preWin = $Text.Substring($wStart, $off - $wStart)
        $hdrMs  = $reSilentHdr.Matches($preWin)
        if ($hdrMs.Count -eq 0) { continue }

        $m = $hdrMs[$hdrMs.Count - 1]
        if ($m.Groups['sigParam'].Value -cne $bgParam) { continue }

        $braceP = $wStart + $m.Index + $m.Value.IndexOf('{') + 1
        $tagGrp = $m.Groups['existingTag']
        if (-not $installHits.ContainsKey($braceP)) {
            $isPatched = $tagGrp.Success
            $insText   = "${TAG_NO_SILENT_UPD}if($bgParam)return;"
            $ctxStart  = [Math]::Max(0, $wStart + $m.Index - 8)
            $ctxEnd    = [Math]::Min($Text.Length, $braceP + $(if ($isPatched) { $tagGrp.Length + 34 } else { 34 }))
            $ctxBefore = Format-CompactContext -Text $Text -Start $ctxStart -End $ctxEnd
            $ctxAfter  = if ($isPatched) {
                $ctxBefore
            }
            else {
                $rel = $braceP - $ctxStart
                ($Text.Substring($ctxStart, $rel) + $insText + $Text.Substring($braceP, $ctxEnd - $braceP)) -replace "[\r\n\t]+", ' '
            }
            $installHits[$braceP] = [pscustomobject]@{
                Name          = "silentInstall($bgParam)"
                ParamName     = $bgParam
                InsertStart   = $braceP
                TagLength     = if ($isPatched) { $tagGrp.Length } else { 0 }
                InsertText    = $insText
                IsPatched     = $isPatched
                ContextBefore = $ctxBefore
                ContextAfter  = $ctxAfter
            }
        }
    }

    $pArr                     = @($pollHits.Values | Sort-Object InsertStart)
    $iArr                     = @($installHits.Values | Sort-Object InsertStart)
    $report.PollMatchCount    = $pArr.Count
    $report.InstallMatchCount = $iArr.Count
    $report.ElapsedMs         = $sw.ElapsedMilliseconds

    if ($pArr.Count -eq 0 -or $iArr.Count -eq 0) {
        $report.Status = 'NotFound'
        $report.Reason = "Could not locate both silent-update sites (startPollingUpdateCheck=$($pArr.Count), silentInstall=$($iArr.Count))."
        return [pscustomobject]$report
    }
    if ($pArr.Count -gt 1 -or $iArr.Count -gt 1) {
        $report.Status = 'Ambiguous'
        $report.Reason = "Multiple silent-update sites matched (startPollingUpdateCheck=$($pArr.Count), silentInstall=$($iArr.Count)). Strict unique match (1 each) required."
        return [pscustomobject]$report
    }

    $report.PollSite    = $pArr[0]
    $report.InstallSite = $iArr[0]
    $report.BgFlagParam = $iArr[0].ParamName

    if ($pArr[0].IsPatched -and $iArr[0].IsPatched) {
        $report.Status = 'Patched'
        $report.Reason = "Background polling & --back-update silent install blocked (startup foreground --front-update preserved)."
    }
    elseif ((-not $pArr[0].IsPatched) -and (-not $iArr[0].IsPatched)) {
        $report.Status = 'Unpatched'
        $report.Reason = "Background polling & --back-update silent install are active (param='$($iArr[0].ParamName)')."
    }
    else {
        $report.Status = 'Partial'
        $report.Reason = "Only 1 of 2 silent-update guards is active (poll=$($pArr[0].IsPatched), silentInstall=$($iArr[0].IsPatched))."
    }

    return [pscustomobject]$report
}

function Analyze-AllModules {
    param([Parameter(Mandatory = $true)][string]$Text)

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $m1 = Analyze-ModuleFreeze60s         -Text $Text
    $m2 = Analyze-ModuleDisableAISDK      -Text $Text
    $m3 = Analyze-ModuleBlockSilentUpdate -Text $Text
    $sw.Stop()

    $statuses     = @($m1.Status, $m2.Status, $m3.Status)
    $anyPatched   = ($statuses -contains 'Patched') -or ($statuses -contains 'Partial')
    $allUnpatched = ($m1.Status -eq 'Unpatched') -and ($m2.Status -eq 'Unpatched') -and ($m3.Status -eq 'Unpatched')

    return [pscustomobject]@{
        Freeze60s         = $m1
        DisableAISDK      = $m2
        BlockSilentUpdate = $m3
        AnyPatched        = $anyPatched
        AllUnpatched      = $allUnpatched
        TotalElapsedMs    = $sw.ElapsedMilliseconds
    }
}

# ==============================================================================
# Atomic In-Memory Multi-Module Transform Engine & Protected Backup Management
# ==============================================================================
function Invoke-TransformBundleInMemory {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)]$Analysis,
        $WantFreeze60s,         # $true | $false | $null (unchanged)
        $WantDisableAISDK,      # $true | $false | $null (unchanged)
        $WantBlockSilentUpdate, # $true | $false | $null (unchanged)
        [string]$StockText = ''
    )

    $edits = New-Object System.Collections.Generic.List[object]
    $diffs = New-Object System.Collections.Generic.List[object]

    # 1. Validate & plan Freeze60s
    if ($null -ne $WantFreeze60s) {
        $m = $Analysis.Freeze60s
        if ($m.Status -notin @('Unpatched', 'Patched')) {
            return [pscustomobject]@{ Success = $false; Reason = "Freeze60s anchor gate failed ($($m.Status)): $($m.Reason)" }
        }
        if ($WantFreeze60s -eq $true -and $m.Status -eq 'Unpatched') {
            $edits.Add([pscustomobject]@{ Start = $m.IntervalStart; Length = $m.IntervalLength; Replacement = $PATCHED_INTERVAL })
            $diffs.Add([pscustomobject]@{ Heading = 'Module 1 - Freeze60s (ON):'; Before = $m.ContextBefore; After = $m.ContextAfter })
        }
        elseif ($WantFreeze60s -eq $false -and $m.Status -eq 'Patched') {
            $origInterval = '1e3*60'
            if (-not [string]::IsNullOrEmpty($StockText)) {
                $stockM1 = Analyze-ModuleFreeze60s -Text $StockText
                if ($stockM1.Status -eq 'Unpatched' -and -not [string]::IsNullOrEmpty($stockM1.IntervalValue)) {
                    $origInterval = $stockM1.IntervalValue
                }
            }
            $ctxStart = [Math]::Max(0, $m.MatchStart - 16)
            $ctxEnd   = [Math]::Min($Text.Length, $m.MatchStart + $m.MatchLength + 10)
            $relIdx   = $m.IntervalStart - $ctxStart
            $afterCtx = ($Text.Substring($ctxStart, $relIdx) + $origInterval + $Text.Substring($m.IntervalStart + $m.IntervalLength, $ctxEnd - ($m.IntervalStart + $m.IntervalLength))) -replace "[\r\n\t]+", ' '
            $edits.Add([pscustomobject]@{ Start = $m.IntervalStart; Length = $m.IntervalLength; Replacement = $origInterval })
            $diffs.Add([pscustomobject]@{ Heading = 'Module 1 - Freeze60s (OFF):'; Before = $m.ContextBefore; After = $afterCtx })
        }
    }

    # 2. Validate & plan DisableAISDK
    if ($null -ne $WantDisableAISDK) {
        $m = $Analysis.DisableAISDK
        if ($m.Status -notin @('Unpatched', 'Patched')) {
            return [pscustomobject]@{ Success = $false; Reason = "DisableAISDK anchor gate failed ($($m.Status)): $($m.Reason)" }
        }
        if ($WantDisableAISDK -eq $true -and $m.Status -eq 'Unpatched') {
            $edits.Add([pscustomobject]@{ Start = $m.RetExprStart; Length = $m.RetExprLength; Replacement = $m.PatchedExprValue })
            $diffs.Add([pscustomobject]@{ Heading = 'Module 2 - DisableAISDK (ON):'; Before = $m.ContextBefore; After = $m.ContextAfter })
        }
        elseif ($WantDisableAISDK -eq $false -and $m.Status -eq 'Patched') {
            $ctxStart = [Math]::Max(0, $m.RetExprStart - 22)
            $ctxEnd   = [Math]::Min($Text.Length, $m.RetExprStart + $m.RetExprLength + 6)
            $relIdx   = $m.RetExprStart - $ctxStart
            $afterCtx = ($Text.Substring($ctxStart, $relIdx) + $m.OrigExprValue + $Text.Substring($m.RetExprStart + $m.RetExprLength, $ctxEnd - ($m.RetExprStart + $m.RetExprLength))) -replace "[\r\n\t]+", ' '
            $edits.Add([pscustomobject]@{ Start = $m.RetExprStart; Length = $m.RetExprLength; Replacement = $m.OrigExprValue })
            $diffs.Add([pscustomobject]@{ Heading = 'Module 2 - DisableAISDK (OFF):'; Before = $m.ContextBefore; After = $afterCtx })
        }
    }

    # 3. Validate & plan BlockSilentUpdate
    if ($null -ne $WantBlockSilentUpdate) {
        $m = $Analysis.BlockSilentUpdate
        if ($m.Status -notin @('Unpatched', 'Patched', 'Partial')) {
            return [pscustomobject]@{ Success = $false; Reason = "BlockSilentUpdate anchor gate failed ($($m.Status)): $($m.Reason)" }
        }
        if ($WantBlockSilentUpdate -eq $true) {
            if (-not $m.PollSite.IsPatched) {
                $edits.Add([pscustomobject]@{ Start = $m.PollSite.InsertStart; Length = 0; Replacement = $m.PollSite.InsertText })
                $diffs.Add([pscustomobject]@{ Heading = 'Module 3A - BlockSilentUpdate polling guard (ON):'; Before = $m.PollSite.ContextBefore; After = $m.PollSite.ContextAfter })
            }
            if (-not $m.InstallSite.IsPatched) {
                $edits.Add([pscustomobject]@{ Start = $m.InstallSite.InsertStart; Length = 0; Replacement = $m.InstallSite.InsertText })
                $diffs.Add([pscustomobject]@{ Heading = "Module 3B - BlockSilentUpdate --back-update guard ($($m.InstallSite.Name)) (ON):"; Before = $m.InstallSite.ContextBefore; After = $m.InstallSite.ContextAfter })
            }
        }
        elseif ($WantBlockSilentUpdate -eq $false) {
            if ($m.PollSite.IsPatched) {
                $p        = $m.PollSite
                $ctxStart = [Math]::Max(0, $p.InsertStart - 28)
                $ctxEnd   = [Math]::Min($Text.Length, $p.InsertStart + $p.TagLength + 34)
                $relIdx   = $p.InsertStart - $ctxStart
                $afterCtx = ($Text.Substring($ctxStart, $relIdx) + $Text.Substring($p.InsertStart + $p.TagLength, $ctxEnd - ($p.InsertStart + $p.TagLength))) -replace "[\r\n\t]+", ' '
                $edits.Add([pscustomobject]@{ Start = $p.InsertStart; Length = $p.TagLength; Replacement = '' })
                $diffs.Add([pscustomobject]@{ Heading = 'Module 3A - BlockSilentUpdate polling guard (OFF):'; Before = $p.ContextBefore; After = $afterCtx })
            }
            if ($m.InstallSite.IsPatched) {
                $s        = $m.InstallSite
                $ctxStart = [Math]::Max(0, $s.InsertStart - 26)
                $ctxEnd   = [Math]::Min($Text.Length, $s.InsertStart + $s.TagLength + 34)
                $relIdx   = $s.InsertStart - $ctxStart
                $afterCtx = ($Text.Substring($ctxStart, $relIdx) + $Text.Substring($s.InsertStart + $s.TagLength, $ctxEnd - ($s.InsertStart + $s.TagLength))) -replace "[\r\n\t]+", ' '
                $edits.Add([pscustomobject]@{ Start = $s.InsertStart; Length = $s.TagLength; Replacement = '' })
                $diffs.Add([pscustomobject]@{ Heading = "Module 3B - BlockSilentUpdate --back-update guard ($($s.Name)) (OFF):"; Before = $s.ContextBefore; After = $afterCtx })
            }
        }
    }

    if ($edits.Count -eq 0) {
        return [pscustomobject]@{
            Success     = $true
            Changed     = $false
            NewText     = $Text
            Diffs       = @()
            PostCheck   = $Analysis
        }
    }

    # Check for overlapping edits before applying
    $sortedAsc = @($edits | Sort-Object Start)
    for ($i = 1; $i -lt $sortedAsc.Count; $i++) {
        $prevEnd = $sortedAsc[$i - 1].Start + $sortedAsc[$i - 1].Length
        if ($sortedAsc[$i].Start -lt $prevEnd) {
            return [pscustomobject]@{ Success = $false; Reason = 'Internal safety error: overlapping patch offsets detected. Aborting.' }
        }
    }

    # Apply edits in descending offset order so indices never shift
    $newText    = $Text
    $sortedDesc = @($edits | Sort-Object Start -Descending)
    foreach ($ed in $sortedDesc) {
        $newText = $newText.Substring(0, $ed.Start) + $ed.Replacement + $newText.Substring($ed.Start + $ed.Length)
    }

    # In-memory post-transform verification BEFORE any disk write
    $post = Analyze-AllModules -Text $newText
    $expectedFreeze = if ($null -ne $WantFreeze60s) { if ($WantFreeze60s) { 'Patched' } else { 'Unpatched' } } else { $Analysis.Freeze60s.Status }
    $expectedAisdk  = if ($null -ne $WantDisableAISDK) { if ($WantDisableAISDK) { 'Patched' } else { 'Unpatched' } } else { $Analysis.DisableAISDK.Status }
    $expectedUpd    = if ($null -ne $WantBlockSilentUpdate) { if ($WantBlockSilentUpdate) { 'Patched' } else { 'Unpatched' } } else { $Analysis.BlockSilentUpdate.Status }

    if (($post.Freeze60s.Status -ne $expectedFreeze) -or
        ($post.DisableAISDK.Status -ne $expectedAisdk) -or
        ($post.BlockSilentUpdate.Status -ne $expectedUpd)) {
        return [pscustomobject]@{
            Success = $false
            Reason  = "In-memory post-transform verification failed! Expected (Freeze60s=$expectedFreeze, DisableAISDK=$expectedAisdk, BlockSilentUpdate=$expectedUpd), got ($($post.Freeze60s.Status), $($post.DisableAISDK.Status), $($post.BlockSilentUpdate.Status))."
        }
    }

    return [pscustomobject]@{
        Success   = $true
        Changed   = $true
        NewText   = $newText
        Diffs     = $diffs.ToArray()
        PostCheck = $post
    }
}

function Ensure-ProtectedStockBackup {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Bundle,
        [Parameter(Mandatory = $true)]$Analysis,
        [switch]$Quiet
    )

    $bakPath = "$Path.bak"
    if (-not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
        if ($Analysis.AnyPatched) {
            if (-not $Quiet) {
                Write-Warn 'No .bak backup exists and current main-bundle.js already has patch(es) active.'
                Write-Warn 'Skipping .bak creation so main-bundle.js.bak NEVER stores a patched copy.'
            }
            return [pscustomobject]@{ Success = $true; BakPath = $null; CreatedNew = $false }
        }
        [System.IO.File]::Copy($Path, $bakPath, $false)
        $bakSha = Get-FileSha256 -Path $bakPath
        if ($bakSha -ne $Bundle.Sha256) {
            return [pscustomobject]@{ Success = $false; Reason = 'Backup SHA-256 verification failed.'; CreatedNew = $false }
        }
        if (-not $Quiet) {
            Write-Ok "Untouched stock backup created : $bakPath"
        }
        return [pscustomobject]@{ Success = $true; BakPath = $bakPath; CreatedNew = $true }
    }

    # .bak already exists
    $existingBakSha = Get-FileSha256 -Path $bakPath

    # CRITICAL v1.1.0 -> v2.0 rule: If main-bundle.js has ANY patch module active, NEVER overwrite .bak!
    if ($Analysis.AnyPatched) {
        if (-not $Quiet) {
            Write-Ok "Preserving existing stock backup (.bak SHA-256: $($existingBakSha.Substring(0, 12))...)"
        }
        return [pscustomobject]@{ Success = $true; BakPath = $bakPath; CreatedNew = $false }
    }

    # Current main-bundle.js has ZERO patch modules active (stock original)
    if ($existingBakSha -eq $Bundle.Sha256) {
        if (-not $Quiet) {
            Write-Ok "Existing clean stock backup verified (SHA-256 matches): $bakPath"
        }
        return [pscustomobject]@{ Success = $true; BakPath = $bakPath; CreatedNew = $false }
    }

    # AllUnpatched + different SHA-256 -> In-place TTLS update dropped a new stock bundle!
    if ($Analysis.AllUnpatched) {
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
        if ($newBakSha -ne $Bundle.Sha256) {
            return [pscustomobject]@{ Success = $false; Reason = 'Updated backup SHA-256 verification failed.'; CreatedNew = $false }
        }
        if (-not $Quiet) {
            Write-Warn "In-place TTLS update detected: archived previous backup to $archivePath"
            Write-Ok   "Updated primary stock backup (.bak) with new unpatched original: $bakPath"
        }
        return [pscustomobject]@{ Success = $true; BakPath = $bakPath; CreatedNew = $true }
    }

    # Edge case: neither AnyPatched nor AllUnpatched -> preserve .bak safely
    if (-not $Quiet) {
        Write-Ok "Preserving existing backup: $bakPath"
    }
    return [pscustomobject]@{ Success = $true; BakPath = $bakPath; CreatedNew = $false }
}

# ==============================================================================
# MODULE 4: Safe Diagnostics & Config Repair (External PowerShell Only)
#   1) Windows 11 .json MIME Registry Check & Repair (Blank-UI Bug)
#   2) TTStore Config Health Check & Backup/Restore (Strict Allowlist ONLY)
# ==============================================================================
function Resolve-TTStoreDir {
    param([string]$OverrideDir)
    if (-not [string]::IsNullOrWhiteSpace($OverrideDir)) {
        return $OverrideDir.Trim().TrimEnd('\')
    }
    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        return (Join-Path $env:APPDATA 'TikTok LIVE Studio\TTStore')
    }
    return $null
}

function Get-JsonMimeStatus {
    $hives = @(
        [pscustomobject]@{ Name = 'HKCU'; Path = 'HKCU:\Software\Classes\.json'; Value = $null; KeyExists = $false },
        [pscustomobject]@{ Name = 'HKLM'; Path = 'HKLM:\Software\Classes\.json'; Value = $null; KeyExists = $false },
        [pscustomobject]@{ Name = 'HKCR'; Path = 'Registry::HKEY_CLASSES_ROOT\.json'; Value = $null; KeyExists = $false }
    )

    foreach ($h in $hives) {
        if (Test-Path -LiteralPath $h.Path -ErrorAction SilentlyContinue) {
            $h.KeyExists = $true
            $props = Get-ItemProperty -LiteralPath $h.Path -ErrorAction SilentlyContinue
            if ($props -and $props.PSObject.Properties['Content Type']) {
                $h.Value = [string]$props.'Content Type'
            }
        }
    }

    $hkcu = $hives[0]
    $hklm = $hives[1]
    $hkcr = $hives[2]

    $status = 'MISSING'
    $detail = 'Content Type is not set on HKCR\.json (expected: application/json).'
    if (-not [string]::IsNullOrEmpty($hkcr.Value)) {
        if ($hkcr.Value -ieq 'application/json') {
            $status = 'OK'
            $detail = 'application/json'
        }
        else {
            $status = 'BROKEN'
            $detail = "Effective HKCR\.json Content Type is '$($hkcr.Value)' (breaks TTLS WebView/UI loading)."
        }
    }

    return [pscustomobject]@{
        Status = $status
        Detail = $detail
        HKCU   = $hkcu
        HKLM   = $hklm
        HKCR   = $hkcr
    }
}

function Invoke-FixJsonMimeAction {
    param(
        [string]$OverrideConfigDir = '',
        [switch]$Quiet
    )

    $mime = Get-JsonMimeStatus
    if (-not $Quiet) {
        Write-Host ''
        Write-Info 'Inspecting Windows .json MIME registry entries...'
        Write-Host ("  HKCU\.json : {0}" -f $(if ($mime.HKCU.Value) { $mime.HKCU.Value } elseif ($mime.HKCU.KeyExists) { '<MISSING>' } else { '<KEY NOT FOUND>' })) -ForegroundColor Gray
        Write-Host ("  HKLM\.json : {0}" -f $(if ($mime.HKLM.Value) { $mime.HKLM.Value } elseif ($mime.HKLM.KeyExists) { '<MISSING>' } else { '<KEY NOT FOUND>' })) -ForegroundColor Gray
        Write-Host ("  HKCR\.json : {0}  [{1}]" -f $(if ($mime.HKCR.Value) { $mime.HKCR.Value } else { '<MISSING>' }), $mime.Status) -ForegroundColor $(if ($mime.Status -eq 'OK') { 'Green' } else { 'Yellow' })
    }

    $hkcuBroken = ($null -ne $mime.HKCU.Value -and $mime.HKCU.Value -ine 'application/json')
    $hklmNeeds  = ($null -eq $mime.HKLM.Value -or $mime.HKLM.Value -ine 'application/json')

    if ($mime.Status -eq 'OK' -and (-not $hkcuBroken) -and (-not $hklmNeeds)) {
        if ($Quiet) {
            Write-Host ''
            Write-Ok 'Blank-screen registry (.json) is already healthy.'
        }
        else {
            Write-Ok 'Windows .json MIME Content Type is already healthy (application/json). No changes needed.'
        }
        return 0
    }

    # Save timestamped backup of prior values BEFORE any registry edit
    $stamp     = Get-Date -Format 'yyyyMMdd_HHmmss'
    $ttStore   = Resolve-TTStoreDir -OverrideDir $OverrideConfigDir
    $backupDir = if ($ttStore -and (Test-Path -LiteralPath $ttStore -PathType Container -ErrorAction SilentlyContinue)) {
        Join-Path $ttStore $TTSTORE_BACKUP_DIR
    }
    else {
        Join-Path ([System.IO.Path]::GetTempPath()) 'ttls-fix-reg-backups'
    }
    if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) {
        [void](New-Item -Path $backupDir -ItemType Directory -Force)
    }

    $regBakPath = Join-Path $backupDir "json_mime_backup_$stamp.reg"
    $regLines   = New-Object System.Collections.Generic.List[string]
    $regLines.Add('Windows Registry Editor Version 5.00')
    $regLines.Add('')
    $regLines.Add("; Backup taken by ttls-toolkit v$SCRIPT_VERSION on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $regLines.Add('')
    $regLines.Add('[HKEY_CURRENT_USER\Software\Classes\.json]')
    if ($null -ne $mime.HKCU.Value) {
        $esc = $mime.HKCU.Value.Replace('\', '\\').Replace('"', '\"')
        $regLines.Add("`"Content Type`"=`"$esc`"")
    }
    else {
        $regLines.Add('"Content Type"=-')
    }
    $regLines.Add('')
    $regLines.Add('[HKEY_LOCAL_MACHINE\SOFTWARE\Classes\.json]')
    if ($null -ne $mime.HKLM.Value) {
        $esc = $mime.HKLM.Value.Replace('\', '\\').Replace('"', '\"')
        $regLines.Add("`"Content Type`"=`"$esc`"")
    }
    else {
        $regLines.Add('"Content Type"=-')
    }
    Write-Utf8NoBomText -Path $regBakPath -Content ($regLines -join "`r`n")
    if (-not $Quiet) {
        Write-Ok "Saved prior registry values to: $regBakPath"
    }

    $anyError = $false
    if ($hkcuBroken) {
        try {
            if (-not (Test-Path -LiteralPath 'HKCU:\Software\Classes\.json')) {
                [void](New-Item -Path 'HKCU:\Software\Classes\.json' -Force)
            }
            Set-ItemProperty -LiteralPath 'HKCU:\Software\Classes\.json' -Name 'Content Type' -Value 'application/json' -Type String
            if (-not $Quiet) {
                Write-Ok 'Repaired HKCU:\Software\Classes\.json -> Content Type = "application/json"'
            }
        }
        catch {
            $anyError = $true
            if (Test-IsUnauthorizedException -Exception $_.Exception) {
                Write-ElevationHint -TargetPath 'HKCU:\Software\Classes\.json' -Quiet:$Quiet.IsPresent
            }
            else {
                Write-Err "Failed updating HKCU:\Software\Classes\.json: $($_.Exception.Message)"
            }
        }
    }

    if ($hklmNeeds) {
        try {
            if (-not (Test-Path -LiteralPath 'HKLM:\Software\Classes\.json')) {
                [void](New-Item -Path 'HKLM:\Software\Classes\.json' -Force)
            }
            Set-ItemProperty -LiteralPath 'HKLM:\Software\Classes\.json' -Name 'Content Type' -Value 'application/json' -Type String
            if (-not $Quiet) {
                Write-Ok 'Repaired HKLM:\Software\Classes\.json -> Content Type = "application/json"'
            }
        }
        catch {
            $anyError = $true
            if (Test-IsUnauthorizedException -Exception $_.Exception) {
                Write-ElevationHint -TargetPath 'HKLM:\Software\Classes\.json' -Quiet:$Quiet.IsPresent
            }
            else {
                Write-Err "Failed updating HKLM:\Software\Classes\.json: $($_.Exception.Message)"
            }
        }
    }

    $after = Get-JsonMimeStatus
    if ($after.Status -eq 'OK') {
        if ($Quiet) {
            if (-not $anyError) {
                Write-Host ''
                Write-Ok 'Blank-screen registry repaired! (Backup saved)'
            }
        }
        else {
            Write-Ok "Re-verified HKCR\.json -> Content Type = '$($after.HKCR.Value)' [OK]"
        }
        return $(if ($anyError) { 1 } else { 0 })
    }
    if (-not ($Quiet -and $anyError)) {
        Write-Host ''
        Write-Err "Registry repair did not take effect: .json Content Type is still $($after.Status)."
    }
    return 1
}

function Get-JsonElementProperty {
    param(
        [Parameter(Mandatory = $true)]$Element,
        [Parameter(Mandatory = $true)][string]$Name
    )
    if ($null -eq $Element) { return $null }
    if ($Element.ValueKind.ToString() -ne 'Object') { return $null }
    foreach ($prop in $Element.EnumerateObject()) {
        if ($prop.Name -ceq $Name) {
            return $prop.Value
        }
    }
    return $null
}

function Get-TTStoreHealth {
    param([string]$OverrideConfigDir = '')

    $dir = Resolve-TTStoreDir -OverrideDir $OverrideConfigDir
    $res = [ordered]@{
        Directory       = $dir
        Exists          = $false
        Files           = @()
        SceneCount      = $null
        CanvasPreviewOn = $null
        AllValid        = $true
    }

    if ([string]::IsNullOrWhiteSpace($dir) -or (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction SilentlyContinue))) {
        $res.AllValid = $false
        return [pscustomobject]$res
    }
    $res.Exists = $true

    # Dual-runtime JSON parser:
    #   - PowerShell 7+ (.NET Core / .NET 5+): System.Text.Json.JsonDocument (System.Web.Extensions does not exist)
    #   - Windows PowerShell 5.1 (.NET Framework): System.Web.Extensions JavaScriptSerializer (high limits + case-sensitive)
    $useSystemTextJson = ($PSVersionTable.PSVersion.Major -ge 7)
    $ser = $null
    if (-not $useSystemTextJson) {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
        $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $ser.MaxJsonLength  = [int]::MaxValue
        $ser.RecursionLimit = 256
    }

    $fileResults = New-Object System.Collections.Generic.List[object]

    # STRICT ALLOWLIST ONLY: services.json & localStore.json (NEVER touch login.json!)
    foreach ($fn in $TTSTORE_ALLOWLIST) {
        $fp = Join-Path -Path $dir -ChildPath $fn
        if (-not (Test-Path -LiteralPath $fp -PathType Leaf -ErrorAction SilentlyContinue)) {
            $fileResults.Add([pscustomobject]@{
                Name   = $fn
                Exists = $false
                Bytes  = 0
                Valid  = $true
                Status = 'MISSING'
                Error  = ''
            })
            continue
        }

        $len = [long](Get-Item -LiteralPath $fp).Length
        try {
            $raw = [System.IO.File]::ReadAllText($fp, [System.Text.Encoding]::UTF8)
            if ([string]::IsNullOrWhiteSpace($raw)) {
                throw (New-Object System.FormatException('File is empty (0 valid JSON tokens).'))
            }

            if ($useSystemTextJson) {
                $docOpts = New-Object System.Text.Json.JsonDocumentOptions
                $docOpts.MaxDepth = 256
                $doc = $null
                try {
                    $doc = [System.Text.Json.JsonDocument]::Parse($raw, $docOpts)
                    $root = $doc.RootElement
                    if ($root.ValueKind.ToString() -ne 'Object') {
                        throw (New-Object System.FormatException('Top-level JSON value is not an object.'))
                    }

                    if ($fn -eq 'services.json') {
                        $ssElem = Get-JsonElementProperty -Element $root -Name 'SourceService'
                        if ($null -ne $ssElem) {
                            $stElem = Get-JsonElementProperty -Element $ssElem -Name 'state'
                            if ($null -ne $stElem) {
                                $scElem = Get-JsonElementProperty -Element $stElem -Name 'scenes'
                                if ($null -ne $scElem) {
                                    $scKind = $scElem.ValueKind.ToString()
                                    if ($scKind -eq 'Array') {
                                        $res.SceneCount = $scElem.GetArrayLength()
                                    }
                                    elseif ($scKind -eq 'Object') {
                                        $cnt = 0
                                        foreach ($p in $scElem.EnumerateObject()) { $cnt++ }
                                        $res.SceneCount = $cnt
                                    }
                                }
                            }
                        }

                        $asElem = Get-JsonElementProperty -Element $root -Name 'AppService'
                        if ($null -ne $asElem) {
                            $astElem = Get-JsonElementProperty -Element $asElem -Name 'state'
                            if ($null -ne $astElem) {
                                $cpElem = Get-JsonElementProperty -Element $astElem -Name 'canvasPreviewOn'
                                if ($null -ne $cpElem) {
                                    $cpKind = $cpElem.ValueKind.ToString()
                                    if ($cpKind -eq 'True') {
                                        $res.CanvasPreviewOn = $true
                                    }
                                    elseif ($cpKind -eq 'False') {
                                        $res.CanvasPreviewOn = $false
                                    }
                                    elseif ($cpKind -eq 'Null') {
                                        $res.CanvasPreviewOn = $null
                                    }
                                    else {
                                        $res.CanvasPreviewOn = $cpElem.ToString()
                                    }
                                }
                            }
                        }
                    }
                }
                finally {
                    if ($null -ne $doc) { $doc.Dispose() }
                }
            }
            else {
                $parsed = $ser.DeserializeObject($raw)
                if (-not ($parsed -is [System.Collections.IDictionary])) {
                    throw (New-Object System.FormatException('Top-level JSON value is not an object.'))
                }

                if ($fn -eq 'services.json') {
                    if ($parsed.ContainsKey('SourceService') -and ($parsed['SourceService'] -is [System.Collections.IDictionary])) {
                        $ss = $parsed['SourceService']
                        if ($ss.ContainsKey('state') -and ($ss['state'] -is [System.Collections.IDictionary])) {
                            $st = $ss['state']
                            if ($st.ContainsKey('scenes') -and ($st['scenes'] -is [System.Collections.ICollection])) {
                                $res.SceneCount = ([System.Collections.ICollection]$st['scenes']).Count
                            }
                        }
                    }
                    if ($parsed.ContainsKey('AppService') -and ($parsed['AppService'] -is [System.Collections.IDictionary])) {
                        $as = $parsed['AppService']
                        if ($as.ContainsKey('state') -and ($as['state'] -is [System.Collections.IDictionary])) {
                            $ast = $as['state']
                            if ($ast.ContainsKey('canvasPreviewOn')) {
                                $res.CanvasPreviewOn = $ast['canvasPreviewOn']
                            }
                        }
                    }
                }
            }

            $fileResults.Add([pscustomobject]@{
                Name   = $fn
                Exists = $true
                Bytes  = $len
                Valid  = $true
                Status = 'VALID'
                Error  = ''
            })
        }
        catch {
            $res.AllValid = $false
            $fileResults.Add([pscustomobject]@{
                Name   = $fn
                Exists = $true
                Bytes  = $len
                Valid  = $false
                Status = 'CORRUPTED'
                Error  = $_.Exception.Message
            })
        }
    }

    $res.Files = $fileResults.ToArray()
    return [pscustomobject]$res
}

function Resolve-CrashFlagDir {
    param([string]$OverrideDir = '')
    if (-not [string]::IsNullOrWhiteSpace($OverrideDir)) {
        return $OverrideDir.Trim()
    }
    return (Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'TikTok LIVE Studio')
}

function Get-StaleCrashFlags {
    param([string]$OverrideDir = '')
    $dir   = Resolve-CrashFlagDir -OverrideDir $OverrideDir
    $found = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($dir) -or (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction SilentlyContinue))) {
        return $found.ToArray()
    }
    foreach ($fn in $STALE_CRASH_FLAGS) {
        $fp = Join-Path -Path $dir -ChildPath $fn
        if (Test-Path -LiteralPath $fp -PathType Leaf -ErrorAction SilentlyContinue) {
            $found.Add([pscustomobject]@{
                Name = $fn
                Path = $fp
            })
        }
    }
    return $found.ToArray()
}

function Clear-StaleCrashFlags {
    param([string]$OverrideDir = '')
    $found   = @(Get-StaleCrashFlags -OverrideDir $OverrideDir)
    $removed = New-Object System.Collections.Generic.List[object]
    foreach ($item in $found) {
        try {
            Remove-Item -LiteralPath $item.Path -Force -ErrorAction Stop
            if (-not (Test-Path -LiteralPath $item.Path -PathType Leaf -ErrorAction SilentlyContinue)) {
                $removed.Add($item)
            }
        }
        catch {
            # Non-fatal: never fail bundle revert if a temp flag is locked
        }
    }
    return $removed.ToArray()
}

function Show-DiagnosticsSummary {
    param(
        [string]$OverrideConfigDir = '',
        [switch]$Compact
    )

    $mime       = Get-JsonMimeStatus
    $staleFlags = @(Get-StaleCrashFlags)
    $health     = Get-TTStoreHealth -OverrideConfigDir $OverrideConfigDir

    if (-not $Compact) {
        Write-Host ''
        Write-Host '  === External Diagnostics (Read-Only) ===' -ForegroundColor Cyan
    }
    else {
        Write-Host '  External Health Summary (Read-Only):' -ForegroundColor Cyan
    }

    $mimeColor = if ($mime.Status -eq 'OK') { 'Green' } else { 'Yellow' }
    Write-Host ("    Win11 .json MIME (HKCR) : [{0}] {1}" -f $mime.Status, $mime.Detail) -ForegroundColor $mimeColor
    if (-not $Compact) {
        Write-Host ("      HKCU\.json            : {0}" -f $(if ($mime.HKCU.Value) { $mime.HKCU.Value } elseif ($mime.HKCU.KeyExists) { '<not set>' } else { '<key absent>' })) -ForegroundColor DarkGray
        Write-Host ("      HKLM\.json            : {0}" -f $(if ($mime.HKLM.Value) { $mime.HKLM.Value } elseif ($mime.HKLM.KeyExists) { '<not set>' } else { '<key absent>' })) -ForegroundColor DarkGray
    }

    if ($staleFlags.Count -gt 0) {
        $flagNames = ($staleFlags | ForEach-Object { $_.Name }) -join ', '
        Write-Host ("    Stale Crash Flag(s)     : [FOUND] {0}" -f $flagNames) -ForegroundColor Yellow
        if (-not $Compact) {
            Write-Host '                              (Causes a one-shot "Files may have been lost" popup on next launch; press [R] or launch twice to clear.)' -ForegroundColor DarkYellow
        }
    }
    else {
        Write-Host '    Stale Crash Flag(s)     : [OK] None' -ForegroundColor Green
    }

    if (-not $health.Exists) {
        Write-Host ("    TTStore Config Folder   : [NOT FOUND] {0}" -f $health.Directory) -ForegroundColor DarkGray
        return
    }

    foreach ($f in $health.Files) {
        $fCol = if ($f.Status -eq 'VALID') { 'Green' } elseif ($f.Status -eq 'MISSING') { 'DarkGray' } else { 'Red' }
        $kb   = [Math]::Round($f.Bytes / 1KB, 1).ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
        if ($f.Status -eq 'CORRUPTED') {
            Write-Host ("    TTStore {0,-15} : [CORRUPTED] ({1} KB) - {2}" -f $f.Name, $kb, $f.Error) -ForegroundColor $fCol
        }
        elseif ($f.Status -eq 'VALID') {
            Write-Host ("    TTStore {0,-15} : [VALID]     ({1} KB)" -f $f.Name, $kb) -ForegroundColor $fCol
        }
        else {
            Write-Host ("    TTStore {0,-15} : [MISSING]" -f $f.Name) -ForegroundColor $fCol
        }
    }

    if ($null -ne $health.SceneCount) {
        Write-Host ("    Detected Scenes         : {0}" -f $health.SceneCount) -ForegroundColor Gray
    }
    if ($null -ne $health.CanvasPreviewOn) {
        Write-Host ("    canvasPreviewOn         : {0}" -f $health.CanvasPreviewOn) -ForegroundColor Gray
    }
    Write-Host '    Privacy Guard           : Strictly allowlisted (services.json & localStore.json only; login.json never touched).' -ForegroundColor DarkGray
    Write-Host '    Preview Tip             : To cut ~30 Hz GPU preview overhead without minimizing, use TTLS''s built-in' -ForegroundColor DarkCyan
    Write-Host '                              bottom-toolbar "Turn Off LIVE Preview" button (persisted in canvasPreviewOn).' -ForegroundColor DarkCyan
}

function Invoke-BackupConfigAction {
    param(
        [string]$OverrideConfigDir = '',
        [string]$SubFolderPrefix = '',
        [switch]$Quiet,
        $SceneCount = $null
    )

    $dir = Resolve-TTStoreDir -OverrideDir $OverrideConfigDir
    if ([string]::IsNullOrWhiteSpace($dir) -or (-not (Test-Path -LiteralPath $dir -PathType Container))) {
        Write-Host ''
        Write-Err "TTStore config directory not found: $dir"
        return 1
    }

    # STRICT ALLOWLIST ONLY: verify at least one allowlisted file exists before creating backup directories
    $existingFiles = New-Object System.Collections.Generic.List[string]
    foreach ($fn in $TTSTORE_ALLOWLIST) {
        $src = Join-Path -Path $dir -ChildPath $fn
        if (Test-Path -LiteralPath $src -PathType Leaf -ErrorAction SilentlyContinue) {
            $existingFiles.Add($fn)
        }
    }
    if ($existingFiles.Count -eq 0) {
        Write-Host ''
        Write-Warn 'No scene/settings files were found to back up.'
        return 1
    }

    $stamp      = Get-Date -Format 'yyyyMMdd_HHmmss'
    $folderName = if ($SubFolderPrefix) { "${SubFolderPrefix}_${stamp}" } else { $stamp }
    $backupRoot = Join-Path -Path $dir -ChildPath $TTSTORE_BACKUP_DIR
    $destDir    = Join-Path -Path $backupRoot -ChildPath $folderName

    if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
        [void](New-Item -Path $destDir -ItemType Directory -Force)
    }

    $manifestLines = New-Object System.Collections.Generic.List[string]
    $copiedCount   = 0

    # STRICT ALLOWLIST ONLY: services.json & localStore.json (NEVER login.json!)
    foreach ($fn in $existingFiles) {
        $src = Join-Path -Path $dir -ChildPath $fn
        $dst = Join-Path -Path $destDir -ChildPath $fn
        [System.IO.File]::Copy($src, $dst, $true)
        $srcSha = Get-FileSha256 -Path $src
        $dstSha = Get-FileSha256 -Path $dst
        if ($srcSha -ne $dstSha) {
            Write-Host ''
            Write-Err "Backup SHA-256 mismatch for $fn! Aborting."
            return 1
        }
        $manifestLines.Add("$dstSha *$fn")
        $copiedCount++
    }

    $manifestPath = Join-Path -Path $destDir -ChildPath 'manifest.sha256.txt'
    Write-Utf8NoBomText -Path $manifestPath -Content (($manifestLines -join "`r`n") + "`r`n")

    if ($Quiet) {
        Write-Host ''
        if ($null -ne $SceneCount) {
            $scWord = if ($SceneCount -eq 1) { 'scene' } else { 'scenes' }
            Write-Ok "Scenes & settings backed up ($SceneCount $scWord). Your login was not touched."
        }
        else {
            Write-Ok 'Scenes & settings backed up. Your login was not touched.'
        }
        return 0
    }

    Write-Ok "Backed up $copiedCount config file(s) to: $destDir"
    Write-Info 'Manifest saved (manifest.sha256.txt). Sensitive files such as login.json were strictly excluded.'
    return 0
}

function Get-TTStoreBackups {
    param([string]$OverrideConfigDir = '')

    $dir = Resolve-TTStoreDir -OverrideDir $OverrideConfigDir
    if ([string]::IsNullOrWhiteSpace($dir)) { return @() }
    $backupRoot = Join-Path -Path $dir -ChildPath $TTSTORE_BACKUP_DIR
    if (-not (Test-Path -LiteralPath $backupRoot -PathType Container -ErrorAction SilentlyContinue)) { return @() }

    $dirs = @(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.sha256.txt') -PathType Leaf } |
        Sort-Object Name -Descending)
    return $dirs
}

function Invoke-RestoreConfigAction {
    param(
        [string]$OverrideConfigDir = '',
        [string]$TargetBundlePath = '',
        [string]$BackupFolderPath = '',
        [switch]$Interactive
    )

    if (-not (Assert-TTLSNotRunning -TargetBundlePath $TargetBundlePath)) {
        return 1
    }

    $dir = Resolve-TTStoreDir -OverrideDir $OverrideConfigDir
    if ([string]::IsNullOrWhiteSpace($dir) -or (-not (Test-Path -LiteralPath $dir -PathType Container))) {
        Write-Err "TTStore config directory not found: $dir"
        return 1
    }

    $chosenDir = $BackupFolderPath
    if ([string]::IsNullOrWhiteSpace($chosenDir)) {
        $backups = @(Get-TTStoreBackups -OverrideConfigDir $OverrideConfigDir | Where-Object { $_.Name -notlike 'pre_restore_*' })
        if ($backups.Count -eq 0) {
            $backups = @(Get-TTStoreBackups -OverrideConfigDir $OverrideConfigDir)
        }
        if ($backups.Count -eq 0) {
            Write-Err "No TTStore config backups found in: $(Join-Path $dir $TTSTORE_BACKUP_DIR)"
            return 1
        }

        if ($Interactive) {
            Write-Host ''
            Write-Info "Available TTStore backups ($($backups.Count)):"
            for ($i = 0; $i -lt $backups.Count; $i++) {
                Write-Host ("  [{0}] {1}" -f ($i + 1), $backups[$i].Name) -ForegroundColor White
            }
            Write-Host '  [C] Cancel' -ForegroundColor Gray
            $rawPick = Read-Host "Select backup [1-$($backups.Count)] or [C] Cancel"
            if ($null -eq $rawPick) {
                Write-Info 'Restore cancelled.'
                return 0
            }
            $pick = $rawPick.Trim()
            if ([string]::IsNullOrEmpty($pick) -or $pick -match '^[CcQq]$') {
                Write-Info 'Restore cancelled.'
                return 0
            }
            $num = 0
            if (-not ([int]::TryParse($pick, [ref]$num) -and $num -ge 1 -and $num -le $backups.Count)) {
                Write-Err 'Invalid backup selection.'
                return 1
            }
            $chosenDir = $backups[$num - 1].FullName
        }
        else {
            $chosenDir = $backups[0].FullName
        }
    }

    $manifestPath = Join-Path -Path $chosenDir -ChildPath 'manifest.sha256.txt'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        Write-Err "Backup manifest missing in: $chosenDir"
        return 1
    }

    # Verify backup manifest hashes BEFORE touching live TTStore files (allowlist ONLY!)
    $expectedHashes = @{}
    foreach ($line in (Get-Content -LiteralPath $manifestPath -Encoding UTF8)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $m = [regex]::Match($line.Trim(), '^(?<sha>[0-9a-fA-F]{64})\s+\*(?<fn>.+)$')
        if (-not $m.Success) { continue }
        $fn = $m.Groups['fn'].Value.Trim()
        if ($TTSTORE_ALLOWLIST -notcontains $fn) {
            Write-Warn "Ignoring non-allowlisted entry in manifest: $fn"
            continue
        }
        $expectedHashes[$fn] = $m.Groups['sha'].Value.ToLowerInvariant()
    }

    if ($expectedHashes.Count -eq 0) {
        Write-Err 'Backup manifest contains no valid allowlisted entries.'
        return 1
    }

    foreach ($fn in $expectedHashes.Keys) {
        $bakFile = Join-Path -Path $chosenDir -ChildPath $fn
        if (-not (Test-Path -LiteralPath $bakFile -PathType Leaf)) {
            Write-Err "Backup file missing: $bakFile"
            return 1
        }
        $actualSha = Get-FileSha256 -Path $bakFile
        if ($actualSha -ne $expectedHashes[$fn]) {
            Write-Err "Backup integrity check failed for $fn (expected $($expectedHashes[$fn]), got $actualSha). Aborting restore."
            return 1
        }
    }

    # Take pre-restore safety snapshot of current live allowlisted files
    Write-Info 'Taking pre-restore safety snapshot of current config...'
    [void](Invoke-BackupConfigAction -OverrideConfigDir $OverrideConfigDir -SubFolderPrefix 'pre_restore')

    # Restore allowlisted files atomically and verify SHA-256
    foreach ($fn in $expectedHashes.Keys) {
        $bakFile  = Join-Path -Path $chosenDir -ChildPath $fn
        $liveFile = Join-Path -Path $dir -ChildPath $fn
        $tmpFile  = "$liveFile.ttlsrestore.$PID.tmp"
        try {
            [System.IO.File]::Copy($bakFile, $tmpFile, $true)
            [System.IO.File]::Copy($tmpFile, $liveFile, $true)
        }
        finally {
            if (Test-Path -LiteralPath $tmpFile) {
                Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
            }
        }
        $restoredSha = Get-FileSha256 -Path $liveFile
        if ($restoredSha -ne $expectedHashes[$fn]) {
            Write-Err "Post-restore SHA-256 mismatch for $fn!"
            return 1
        }
        Write-Ok "Restored $fn (SHA-256 verified: $($restoredSha.Substring(0, 12))...)"
    }

    Write-Ok "Config restore complete from: $chosenDir"
    return 0
}

# ==============================================================================
# Core Actions: Check (Dry-Run), Apply/Toggle Modules, Revert
# ==============================================================================
function Show-BundleHeaderAndModules {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Bundle,
        [Parameter(Mandatory = $true)]$Analysis
    )

    $bakPath = "$Path.bak"
    $bakInfo = if (Test-Path -LiteralPath $bakPath -PathType Leaf) {
        $bSha = Get-FileSha256 -Path $bakPath
        "Present ($($bSha.Substring(0, 12))...)"
    }
    else {
        'None (will be created on first patch)'
    }

    $ver     = Get-VersionFromBundlePath -Path $Path
    $sizeFmt = $Bundle.ByteLength.ToString('N0', [System.Globalization.CultureInfo]::InvariantCulture)

    Write-Host ''
    Write-Host "  Target file  : $Path" -ForegroundColor White
    Write-Host "  Version      : $ver | Size: $sizeFmt bytes (UTF-8$(if ($Bundle.HasBom) { ' + BOM' } else { ', no BOM' }))" -ForegroundColor Gray
    Write-Host "  SHA-256      : $($Bundle.Sha256)" -ForegroundColor Gray
    Write-Host "  Stock Backup : $bakInfo" -ForegroundColor Gray
    Write-Host "  Scan time    : $($Analysis.TotalElapsedMs) ms" -ForegroundColor DarkGray
    Write-Host ''
    Write-Host '  Patch Modules (main-bundle.js):' -ForegroundColor Cyan

    foreach ($entry in @(
        @{ Num = 1; Mod = $Analysis.Freeze60s },
        @{ Num = 2; Mod = $Analysis.DisableAISDK },
        @{ Num = 3; Mod = $Analysis.BlockSilentUpdate }
    )) {
        $badge = Format-StatusBadge -Status $entry.Mod.Status
        $col   = Get-StatusColor -Status $entry.Mod.Status
        Write-Host ("    {0}. {1} {2}" -f $entry.Num, $badge, $entry.Mod.DisplayName) -ForegroundColor $col
    }
    Write-Host ''
}

function Invoke-CheckAction {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$OverrideConfigDir = '',
        [switch]$SkipCompactDiag
    )

    try {
        Write-Info 'Running read-only status check (Dry-Run)...'
        $running = @(Get-RunningTTLSProcesses -TargetBundlePath $Path)
        if ($running.Count -gt 0) {
            Write-Warn "TikTok LIVE Studio is currently running ($($running.Count) process(es)). Close it before applying or reverting."
        }

        $bundle   = Read-BundleExact -Path $Path
        $analysis = Analyze-AllModules -Text $bundle.Text
        Show-BundleHeaderAndModules -Path $Path -Bundle $bundle -Analysis $analysis

        # Print per-module anchor details
        $m1 = $analysis.Freeze60s
        Write-Host "  [Module 1 - Freeze60s] $($m1.Status): $($m1.Reason)" -ForegroundColor (Get-StatusColor $m1.Status)
        Write-Host ("    Anchors: rpcFn={0}, monitorFn={1}, timerVar={2}, matches={3}" -f $(if ($m1.RpcFn) { $m1.RpcFn } else { '<inlined>' }), $(if ($m1.MonitorFn) { $m1.MonitorFn } else { '<none>' }), $(if ($m1.TimerVar) { $m1.TimerVar } else { '<none>' }), $m1.MatchCount) -ForegroundColor DarkGray

        $m2 = $analysis.DisableAISDK
        Write-Host "  [Module 2 - DisableAISDK] $($m2.Status): $($m2.Reason)" -ForegroundColor (Get-StatusColor $m2.Status)
        Write-Host ("    Anchors: stubCandidates=[{0}], loaderStub={1}, matches={2}" -f ($m2.StubIds -join ', '), $(if ($m2.MatchedStubId) { $m2.MatchedStubId } else { '<none>' }), $m2.MatchCount) -ForegroundColor DarkGray

        $m3 = $analysis.BlockSilentUpdate
        Write-Host "  [Module 3 - BlockSilentUpdate] $($m3.Status): $($m3.Reason)" -ForegroundColor (Get-StatusColor $m3.Status)
        Write-Host ("    Anchors: pollMatches={0}, silentInstallMatches={1}, bgParam={2}" -f $m3.PollMatchCount, $m3.InstallMatchCount, $(if ($m3.BgFlagParam) { $m3.BgFlagParam } else { '<none>' })) -ForegroundColor DarkGray

        if (-not $SkipCompactDiag) {
            Write-Host ''
            Show-DiagnosticsSummary -OverrideConfigDir $OverrideConfigDir -Compact
        }

        if ($m1.Status -in @('NotFound', 'Ambiguous')) {
            return 1
        }
        return 0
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

function Invoke-ApplyModulesAction {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        $WantFreeze60s = $null,
        $WantDisableAISDK = $null,
        $WantBlockSilentUpdate = $null,
        [switch]$Quiet,
        [string]$ActionSummary = '',
        [string]$AlreadySummary = ''
    )

    try {
        if (-not (Assert-TTLSNotRunning -TargetBundlePath $Path -Quiet:$Quiet.IsPresent)) { return 1 }

        $bundle   = Read-BundleExact -Path $Path
        $analysis = Analyze-AllModules -Text $bundle.Text
        if (-not $Quiet) {
            Show-BundleHeaderAndModules -Path $Path -Bundle $bundle -Analysis $analysis

            if ($WantDisableAISDK -eq $true) {
                Write-Info 'Note (DisableAISDK): Disables optional AISDK features only (Auto-Bleep, VLM Highlights,'
                Write-Info '                     Gesture/Body Vibe Triggers). MediaSDK camera beauty filters & Go LIVE are unaffected.'
            }
            if ($WantBlockSilentUpdate -eq $true) {
                Write-Info 'Note (BlockSilentUpdate): Blocks silent background polling & mid-session --back-update overwrites only;'
                Write-Info '                          startup foreground updates (--front-update) still trigger normally.'
            }
        }

        # Read stock .bak text if present (for exact byte-for-byte interval restore when toggling Freeze60s OFF)
        $stockText = ''
        $bakPath   = "$Path.bak"
        if (Test-Path -LiteralPath $bakPath -PathType Leaf) {
            try { $stockText = (Read-BundleExact -Path $bakPath).Text } catch { $stockText = '' }
        }

        # Compute & self-verify ALL requested module transforms in memory BEFORE any write
        $xform = Invoke-TransformBundleInMemory `
            -Text $bundle.Text `
            -Analysis $analysis `
            -WantFreeze60s $WantFreeze60s `
            -WantDisableAISDK $WantDisableAISDK `
            -WantBlockSilentUpdate $WantBlockSilentUpdate `
            -StockText $stockText

        if (-not $xform.Success) {
            Write-Host ''
            Write-Err "Refusing to modify file: $($xform.Reason)"
            Write-Info 'No files were modified.'
            return 1
        }

        if (-not $xform.Changed) {
            if ($Quiet) {
                Write-Host ''
                $alreadyMsg = if (-not [string]::IsNullOrWhiteSpace($AlreadySummary)) { $AlreadySummary } else { 'Already up to date.' }
                Write-Ok $alreadyMsg
            }
            else {
                Write-Ok 'Requested module state is already applied. File and backup were NOT modified.'
            }
            return 0
        }

        # Pre-check write permissions cleanly before touching disk
        $perm = Test-BundleWriteAccess -Path $Path
        if (-not $perm.CanWrite) {
            if ($perm.IsAdminNeeded) {
                Write-ElevationHint -TargetPath $Path -Quiet:$Quiet.IsPresent
            }
            else {
                Write-Host ''
                Write-Err "Cannot write to file: $($perm.Reason)"
            }
            return 1
        }

        # Protected untouched stock backup check / creation / rotation
        $bakRes = Ensure-ProtectedStockBackup -Path $Path -Bundle $bundle -Analysis $analysis -Quiet:$Quiet.IsPresent
        if (-not $bakRes.Success) {
            Write-Host ''
            Write-Err "Backup guard aborted patch: $($bakRes.Reason)"
            return 1
        }

        # Atomic all-or-nothing write
        Write-BundleAtomic -Path $Path -Text $xform.NewText -HasBom $bundle.HasBom

        # Post-write disk verification
        $afterBundle = Read-BundleExact -Path $Path
        $afterCheck  = Analyze-AllModules -Text $afterBundle.Text
        if (($afterCheck.Freeze60s.Status -ne $xform.PostCheck.Freeze60s.Status) -or
            ($afterCheck.DisableAISDK.Status -ne $xform.PostCheck.DisableAISDK.Status) -or
            ($afterCheck.BlockSilentUpdate.Status -ne $xform.PostCheck.BlockSilentUpdate.Status)) {
            Write-Host ''
            Write-Err 'Post-write disk verification failed! Restoring original backup...'
            if ($bakRes.BakPath -and (Test-Path -LiteralPath $bakRes.BakPath -PathType Leaf)) {
                [System.IO.File]::Copy($bakRes.BakPath, $Path, $true)
            }
            return 1
        }

        if ($Quiet) {
            Write-Host ''
            if (-not [string]::IsNullOrWhiteSpace($ActionSummary)) {
                Write-Ok $ActionSummary
            }
            else {
                if ($null -ne $WantFreeze60s) {
                    Write-Ok ("60s Lag/Freeze Fix turned {0}." -f $(if ($WantFreeze60s) { 'ON' } else { 'OFF' }))
                }
                if ($null -ne $WantDisableAISDK) {
                    if ($WantDisableAISDK) {
                        Write-Ok 'Stop AI Process (AISDK) turned ON. (Auto-Bleep, Highlights & Gestures disabled)'
                    }
                    else {
                        Write-Ok 'Stop AI Process (AISDK) turned OFF.'
                    }
                }
                if ($null -ne $WantBlockSilentUpdate) {
                    if ($WantBlockSilentUpdate) {
                        Write-Ok 'Block Silent Background Updates turned ON. (Normal startup updates still work)'
                    }
                    else {
                        Write-Ok 'Block Silent Background Updates turned OFF.'
                    }
                }
            }
            if ($bakRes.CreatedNew) {
                Write-Info 'Original file backed up automatically.'
            }
            return 0
        }

        Write-Host ''
        Write-Ok 'Changes applied and verified successfully!'
        foreach ($d in $xform.Diffs) {
            Write-DiffBlock -Heading $d.Heading -Before $d.Before -After $d.After
        }
        Write-Host ''
        Write-Host "  Previous SHA-256 : $($bundle.Sha256)" -ForegroundColor Gray
        Write-Host "  Current  SHA-256 : $($afterBundle.Sha256)" -ForegroundColor Green
        if ($bakRes.BakPath) {
            Write-Host "  Stock .bak path  : $($bakRes.BakPath)" -ForegroundColor Gray
        }
        Write-Host ''
        Write-Info 'Tip: Use TTLS''s built-in "Turn Off LIVE Preview" button (or minimize the main window) while gaming for lowest GPU queue latency.'
        return 0
    }
    catch {
        if (Test-IsUnauthorizedException -Exception $_.Exception) {
            Write-ElevationHint -TargetPath $Path -Quiet:$Quiet.IsPresent
        }
        else {
            Write-Host ''
            Write-Err "Unexpected error while applying changes: $($_.Exception.Message)"
        }
        return 1
    }
}

function Invoke-RevertAction {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$Quiet
    )

    try {
        if (-not (Assert-TTLSNotRunning -TargetBundlePath $Path -Quiet:$Quiet.IsPresent)) { return 1 }

        $bakPath = "$Path.bak"
        if (-not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
            $dir     = Split-Path -Path $Path -Parent
            $fname   = Split-Path -Path $Path -Leaf
            $altBaks = @(Get-ChildItem -LiteralPath $dir -Filter "$fname.*.bak" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
            if ($altBaks.Count -gt 0) {
                $bakPath = $altBaks[0].FullName
                if (-not $Quiet) {
                    Write-Info "Primary .bak not found; using newest archived backup: $bakPath"
                }
            }
            else {
                Write-Host ''
                if ($Quiet) {
                    Write-Err 'No original backup found to restore. Nothing was modified.'
                }
                else {
                    Write-Err "No backup file found at: $Path.bak"
                    Write-Info 'Nothing was modified.'
                }
                return 1
            }
        }

        $bakBundle   = Read-BundleExact -Path $bakPath
        $bakAnalysis = Analyze-AllModules -Text $bakBundle.Text
        if ($bakAnalysis.AnyPatched) {
            Write-Host ''
            Write-Err "Refusing to restore: '$bakPath' has active patch(es) and is NOT an untouched stock original!"
            return 1
        }

        $perm = Test-BundleWriteAccess -Path $Path
        if (-not $perm.CanWrite) {
            if ($perm.IsAdminNeeded) {
                Write-ElevationHint -TargetPath $Path -Quiet:$Quiet.IsPresent
            }
            else {
                Write-Host ''
                Write-Err "Cannot write to file: $($perm.Reason)"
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
            Write-Host ''
            Write-Err "SHA-256 mismatch after restore! Expected $($bakBundle.Sha256), got $restoredSha."
            return 1
        }

        $clearedFlags = @(Clear-StaleCrashFlags)

        if ($Quiet) {
            Write-Host ''
            Write-Ok 'All fixes undone - original TikTok LIVE Studio file restored.'
            if ($clearedFlags.Count -gt 0) {
                Write-Info 'Cleared stale crash flag(s) to prevent "Files may have been lost" popup.'
            }
            return 0
        }

        Write-Host ''
        Write-Ok 'Original stock main-bundle.js restored and SHA-256 verified!'
        Write-Host "  Restored from    : $bakPath" -ForegroundColor Gray
        Write-Host "  Previous SHA-256 : $beforeSha" -ForegroundColor Gray
        Write-Host "  Restored SHA-256 : $restoredSha" -ForegroundColor Green
        if ($clearedFlags.Count -gt 0) {
            $clearedNames = ($clearedFlags | ForEach-Object { $_.Name }) -join ', '
            Write-Ok "Cleared stale crash flag(s): $clearedNames"
        }
        return 0
    }
    catch {
        if (Test-IsUnauthorizedException -Exception $_.Exception) {
            Write-ElevationHint -TargetPath $Path -Quiet:$Quiet.IsPresent
        }
        else {
            Write-Host ''
            Write-Err "Unexpected error while restoring backup: $($_.Exception.Message)"
        }
        return 1
    }
}

# ==============================================================================
# Interactive Target Selection & Sub-Menus
# ==============================================================================
function Select-TargetBundleInteractive {
    param(
        [string]$InitialPath,
        [switch]$AlwaysPrompt
    )

    $found = @(Find-TTLSBundles -ExplicitPath $InitialPath)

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
            $rawChoice = Read-Host $promptText
            if ($null -eq $rawChoice) { return $null }
            $choice = $rawChoice.Trim()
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

    $exitHint = if ($AlwaysPrompt) { 'C to cancel' } else { 'Q to quit' }
    while ($true) {
        Write-Host ''
        Write-Info 'You can paste or drag-and-drop a TikTok LIVE Studio folder, .exe, .lnk shortcut, or main-bundle.js.'
        $manual = Read-Host "Enter path (or $exitHint)"
        if ($null -eq $manual) { return $null }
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

function Clear-InteractiveScreen {
    try {
        if (($Host.Name -eq 'ConsoleHost') -and (-not [Console]::IsOutputRedirected)) {
            Clear-Host
            return $true
        }
    }
    catch {
        # Ignore cleanly in hosts without an interactive console buffer
    }
    return $false
}

function Wait-InteractiveReturn {
    try {
        if (-not [Console]::IsInputRedirected) {
            Write-Host ''
            [void](Read-Host 'Press Enter to return to menu')
        }
    }
    catch {
        # Ignore cleanly if stdin is unavailable
    }
}

function Write-DashboardBadgeRow {
    param(
        [string]$Key,
        [string]$Badge,
        [string]$BadgeColor,
        [string]$Title,
        [string]$Description = '',
        [string]$DescColor = 'Gray'
    )
    Write-Host ("  [{0}] " -f $Key) -NoNewline -ForegroundColor Cyan
    if (-not [string]::IsNullOrEmpty($Badge)) {
        Write-Host $Badge -NoNewline -ForegroundColor $BadgeColor
        Write-Host ' ' -NoNewline
    }
    else {
        Write-Host '      ' -NoNewline
    }
    Write-Host $Title -NoNewline -ForegroundColor White
    if (-not [string]::IsNullOrEmpty($Description)) {
        Write-Host (" - {0}" -f $Description) -ForegroundColor $DescColor
    }
    else {
        Write-Host ''
    }
}

function Get-CompactModuleBadge {
    param($Mod)
    if ($null -eq $Mod) {
        return [pscustomobject]@{ Text = '[N/A]'; Color = 'Red'; Available = $false }
    }
    switch ($Mod.Status) {
        'Patched'   { return [pscustomobject]@{ Text = '[ON ]'; Color = 'Green';      Available = $true } }
        'Unpatched' { return [pscustomobject]@{ Text = '[OFF]'; Color = 'Yellow';     Available = $true } }
        'Partial'   { return [pscustomobject]@{ Text = '[PRT]'; Color = 'DarkYellow'; Available = $true } }
        default     { return [pscustomobject]@{ Text = '[N/A]'; Color = 'Red';        Available = $false } }
    }
}

# ==============================================================================
# Main Entry Point
# ==============================================================================
try {
    Write-Banner

    # Validate mutually exclusive switches explicitly
    if ($DisableAISDK -and $EnableAISDK) {
        Write-Err 'Cannot specify both -DisableAISDK and -EnableAISDK.'
        exit 1
    }
    if ($BlockSilentUpdate -and $AllowSilentUpdate) {
        Write-Err 'Cannot specify both -BlockSilentUpdate and -AllowSilentUpdate.'
        exit 1
    }
    if ($All -and ($DisableFreeze60s -or $EnableAISDK -or $AllowSilentUpdate)) {
        Write-Err 'Cannot combine -All with -DisableFreeze60s, -EnableAISDK, or -AllowSilentUpdate.'
        exit 1
    }
    if ($BackupConfig -and $RestoreConfig) {
        Write-Err 'Cannot specify both -BackupConfig and -RestoreConfig in the same invocation.'
        exit 1
    }

    $hasModuleToggle = $DisableAISDK.IsPresent -or $EnableAISDK.IsPresent -or $BlockSilentUpdate.IsPresent -or $AllowSilentUpdate.IsPresent -or $DisableFreeze60s.IsPresent
    $hasDiagAction   = $Diagnostics.IsPresent -or $FixJsonMime.IsPresent -or $BackupConfig.IsPresent -or $RestoreConfig.IsPresent

    $bundleModes = ([int]($Apply.IsPresent -or $All.IsPresent -or $hasModuleToggle)) + ([int]$Revert.IsPresent) + ([int]$Check.IsPresent)
    if ($bundleModes -gt 1) {
        Write-Err 'Specify only one primary bundle mode: -Apply / -All (with optional module switches), -Revert, or -Check.'
        exit 1
    }

    # Non-interactive CLI mode (supports bundle actions, external diagnostics/config actions, OR both combined sequentially)
    if ($bundleModes -eq 1 -or $hasDiagAction) {
        $overallRc    = 0
        $resolvedPath = $BundlePath

        if ($bundleModes -eq 1) {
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
                Write-Warn 'Multiple installations detected and none marked active via launcher_config.json:'
                foreach ($c in $candidates) { Write-Host "  - $($c.Path) ($($c.Source))" -ForegroundColor Yellow }
                Write-Err 'Pass -BundlePath explicitly to choose the exact target.'
                exit 1
            }

            $resolvedPath = $target
            $bundleRc     = 0
            if ($Check) {
                $bundleRc = Invoke-CheckAction -Path $target -OverrideConfigDir $ConfigDir -SkipCompactDiag:$Diagnostics.IsPresent
            }
            elseif ($Revert) {
                $bundleRc = Invoke-RevertAction -Path $target
            }
            else {
                $wFreeze = $null
                $wAisdk  = $null
                $wUpd    = $null

                if ($All) {
                    $wFreeze = $true
                    $wAisdk  = $true
                    $wUpd    = $true
                }
                else {
                    if ($DisableFreeze60s) {
                        $wFreeze = $false
                    }
                    elseif ($Apply) {
                        $wFreeze = $true
                    }

                    if ($DisableAISDK)     { $wAisdk = $true }
                    elseif ($EnableAISDK)  { $wAisdk = $false }

                    if ($BlockSilentUpdate)     { $wUpd = $true }
                    elseif ($AllowSilentUpdate) { $wUpd = $false }
                }

                $bundleRc = Invoke-ApplyModulesAction -Path $target -WantFreeze60s $wFreeze -WantDisableAISDK $wAisdk -WantBlockSilentUpdate $wUpd
            }

            if ($bundleRc -ne 0) { $overallRc = $bundleRc }
        }

        if ($hasDiagAction) {
            if ($Diagnostics) {
                Show-DiagnosticsSummary -OverrideConfigDir $ConfigDir
            }
            if ($FixJsonMime) {
                $r = Invoke-FixJsonMimeAction -OverrideConfigDir $ConfigDir
                if ($r -ne 0) { $overallRc = $r }
            }
            if ($BackupConfig) {
                $r = Invoke-BackupConfigAction -OverrideConfigDir $ConfigDir
                if ($r -ne 0) { $overallRc = $r }
            }
            if ($RestoreConfig) {
                $r = Invoke-RestoreConfigAction -OverrideConfigDir $ConfigDir -TargetBundlePath $resolvedPath
                if ($r -ne 0) { $overallRc = $r }
            }
        }

        exit $overallRc
    }

    # Interactive Flat Dashboard Mode (Single Screen - No Nested Submenus)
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

    if (Clear-InteractiveScreen) { Write-Banner }

    while ($true) {
        $liveAnalysis = $null
        try {
            $liveBundle   = Read-BundleExact -Path $targetPath
            $liveAnalysis = Analyze-AllModules -Text $liveBundle.Text
        }
        catch {
            Write-Warn "Could not inspect target bundle: $($_.Exception.Message)"
        }

        $mimeStatus = Get-JsonMimeStatus
        $cfgHealth  = Get-TTStoreHealth -OverrideConfigDir $ConfigDir
        $runningNow = @(Get-RunningTTLSProcesses -TargetBundlePath $targetPath)

        $verLabel = Get-VersionFromBundlePath -Path $targetPath
        $hasBak   = Test-Path -LiteralPath "$targetPath.bak" -PathType Leaf
        $bakText  = if ($hasBak) { 'Ready (original saved)' } else { 'None (created automatically on first fix)' }
        $bakColor = if ($hasBak) { 'Green' } else { 'Yellow' }

        $b1 = Get-CompactModuleBadge -Mod $(if ($null -ne $liveAnalysis) { $liveAnalysis.Freeze60s } else { $null })
        $b2 = Get-CompactModuleBadge -Mod $(if ($null -ne $liveAnalysis) { $liveAnalysis.DisableAISDK } else { $null })
        $b3 = Get-CompactModuleBadge -Mod $(if ($null -ne $liveAnalysis) { $liveAnalysis.BlockSilentUpdate } else { $null })

        $mimeBadge = if ($mimeStatus.Status -eq 'OK') { '[OK ]' } else { '[FIX]' }
        $mimeColor = if ($mimeStatus.Status -eq 'OK') { 'Green' } else { 'Red' }

        $cfgCorrupt = (@($cfgHealth.Files | Where-Object { $_.Status -eq 'CORRUPTED' }).Count -gt 0)
        $cfgDesc    = if ($cfgCorrupt) {
            'Saves layouts ([CORRUPTED] JSON detected; never touches login)'
        }
        elseif ($null -ne $cfgHealth.SceneCount) {
            "Saves layouts ($($cfgHealth.SceneCount) scenes; never touches login)"
        }
        else {
            'Saves layouts (never touches login)'
        }
        $cfgDescColor = if ($cfgCorrupt) { 'Red' } else { 'Gray' }

        Write-Host ''
        Write-Host '------------------------------------------------------------------------' -ForegroundColor DarkCyan
        Write-Host ("  Install : v{0} | {1}" -f $verLabel, $targetPath) -ForegroundColor White
        Write-Host '  Backup  : ' -NoNewline -ForegroundColor Gray
        Write-Host $bakText -ForegroundColor $bakColor
        if ($runningNow.Count -gt 0) {
            Write-Host ("  Notice  : TikTok LIVE Studio is running ({0} proc) - close it before toggling fixes." -f $runningNow.Count) -ForegroundColor Yellow
        }
        Write-Host '------------------------------------------------------------------------' -ForegroundColor DarkCyan
        Write-Host ''
        Write-Host '  PATCHES (press key to toggle ON / OFF):' -ForegroundColor Cyan
        Write-DashboardBadgeRow -Key '1' -Badge $b1.Text -BadgeColor $b1.Color -Title '60s Lag/Freeze Fix             ' -Description 'Stops 1-min stutter spikes'
        Write-DashboardBadgeRow -Key '2' -Badge $b2.Text -BadgeColor $b2.Color -Title 'Stop AI Process (AISDK)        ' -Description 'Cuts GPU spikes (disables Auto-Bleep/Gestures)'
        Write-DashboardBadgeRow -Key '3' -Badge $b3.Text -BadgeColor $b3.Color -Title 'Block Silent Background Updates' -Description 'Stops hidden mid-session updates'
        Write-DashboardBadgeRow -Key 'A' -Badge ''       -BadgeColor 'Gray'    -Title 'Apply All 3 Fixes at once'
        Write-DashboardBadgeRow -Key 'R' -Badge ''       -BadgeColor 'Gray'    -Title 'Undo All Fixes                 ' -Description 'Restore original stock file'
        Write-Host ''
        Write-Host '  TOOLS & REPAIR:' -ForegroundColor Cyan
        Write-DashboardBadgeRow -Key '4' -Badge $mimeBadge -BadgeColor $mimeColor -Title 'Fix Blank/White Screen Bug     ' -Description 'Repairs Win11 .json registry'
        Write-DashboardBadgeRow -Key '5' -Badge ''         -BadgeColor 'Gray'     -Title 'Backup Scenes & Settings       ' -Description $cfgDesc -DescColor $cfgDescColor
        Write-DashboardBadgeRow -Key '6' -Badge ''         -BadgeColor 'Gray'     -Title 'Restore Scenes Backup          ' -Description 'Restores saved layouts (close TTLS first)'
        Write-DashboardBadgeRow -Key '7' -Badge ''         -BadgeColor 'Gray'     -Title 'Technical Status Report        ' -Description 'Full anchor check, SHA-256 & diagnostics'
        Write-DashboardBadgeRow -Key '8' -Badge ''         -BadgeColor 'Gray'     -Title 'Change Install Folder          ' -Description 'Pick another folder or drag-and-drop'
        Write-DashboardBadgeRow -Key 'Q' -Badge ''         -BadgeColor 'Gray'     -Title 'Quit'
        Write-Host ''

        $rawSel = Read-Host 'Choose [1-3/A/R] or [4-8/Q]'
        if ($null -eq $rawSel) {
            Write-Host ''
            Write-Info 'Goodbye!'
            exit 0
        }
        $sel = $rawSel.Trim().ToUpperInvariant()

        if ($sel -eq 'Q') {
            Write-Host ''
            Write-Info 'Goodbye!'
            exit 0
        }

        if (Clear-InteractiveScreen) { Write-Banner }

        switch ($sel) {
            '1' {
                if (-not $b1.Available) {
                    Write-Warn ("60s Lag/Freeze Fix is unavailable on this file: {0}" -f $(if ($null -ne $liveAnalysis) { $liveAnalysis.Freeze60s.Reason } else { 'bundle unreadable' }))
                }
                else {
                    $want = ($liveAnalysis.Freeze60s.Status -ne 'Patched')
                    [void](Invoke-ApplyModulesAction -Path $targetPath -WantFreeze60s $want -Quiet)
                }
            }
            '2' {
                if (-not $b2.Available) {
                    Write-Warn ("Stop AI Process (AISDK) is unavailable on this file: {0}" -f $(if ($null -ne $liveAnalysis) { $liveAnalysis.DisableAISDK.Reason } else { 'bundle unreadable' }))
                }
                else {
                    $want = ($liveAnalysis.DisableAISDK.Status -ne 'Patched')
                    [void](Invoke-ApplyModulesAction -Path $targetPath -WantDisableAISDK $want -Quiet)
                }
            }
            '3' {
                if (-not $b3.Available) {
                    Write-Warn ("Block Silent Background Updates is unavailable on this file: {0}" -f $(if ($null -ne $liveAnalysis) { $liveAnalysis.BlockSilentUpdate.Reason } else { 'bundle unreadable' }))
                }
                else {
                    $want = ($liveAnalysis.BlockSilentUpdate.Status -ne 'Patched')
                    [void](Invoke-ApplyModulesAction -Path $targetPath -WantBlockSilentUpdate $want -Quiet)
                }
            }
            'A' {
                if ((-not $b1.Available) -or (-not $b2.Available) -or (-not $b3.Available)) {
                    Write-Host ''
                    Write-Warn 'One or more patch modules reported [N/A] on this file. Press [7] Technical Status Report for details.'
                }
                else {
                    [void](Invoke-ApplyModulesAction -Path $targetPath -WantFreeze60s $true -WantDisableAISDK $true -WantBlockSilentUpdate $true -Quiet -ActionSummary 'All 3 fixes applied!' -AlreadySummary 'All 3 fixes are already ON.')
                }
            }
            'R' {
                [void](Invoke-RevertAction -Path $targetPath -Quiet)
            }
            '4' {
                [void](Invoke-FixJsonMimeAction -OverrideConfigDir $ConfigDir -Quiet)
            }
            '5' {
                [void](Invoke-BackupConfigAction -OverrideConfigDir $ConfigDir -Quiet -SceneCount $cfgHealth.SceneCount)
            }
            '6' {
                [void](Invoke-RestoreConfigAction -OverrideConfigDir $ConfigDir -TargetBundlePath $targetPath -Interactive)
                Wait-InteractiveReturn
                if (Clear-InteractiveScreen) { Write-Banner }
            }
            '7' {
                [void](Invoke-CheckAction -Path $targetPath -OverrideConfigDir $ConfigDir -SkipCompactDiag)
                Show-DiagnosticsSummary -OverrideConfigDir $ConfigDir
                Wait-InteractiveReturn
                if (Clear-InteractiveScreen) { Write-Banner }
            }
            '8' {
                $newTarget = Select-TargetBundleInteractive -InitialPath '' -AlwaysPrompt
                if ($newTarget) {
                    $targetPath = $newTarget
                    Write-Ok "Target updated to: $targetPath"
                }
                else {
                    Write-Info 'Target unchanged.'
                }
                Wait-InteractiveReturn
                if (Clear-InteractiveScreen) { Write-Banner }
            }
            default {
                Write-Warn 'Please choose 1, 2, 3, A, R, 4, 5, 6, 7, 8, or Q.'
            }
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
