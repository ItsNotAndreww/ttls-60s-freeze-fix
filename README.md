# TikTok LIVE Studio — Freeze Fix & Toolkit (v2.0.1)

Fixes the recurring **60-second game freeze / stutter** caused by **TikTok LIVE Studio (TTLS)**, plus optional 1-key fixes for **AI process GPU spikes**, **silent background updates**, **Windows 11 blank/white screens**, and **scene backups**.

No installers, no Python, no `.exe` files — just plain, readable PowerShell (`ttls-toolkit.ps1`) and a double-click launcher (`RUN_TOOLKIT.bat`).

![Before vs After Frametime](assets/before_after_frametime.png)

---

## Quick Start (3 Steps)

1. **Close TikTok LIVE Studio completely** — right-click its icon in the Windows system tray -> **Quit**.
2. Click **Code -> Download ZIP** (or download the latest **Release**) and extract the folder.
3. Double-click **`RUN_TOOLKIT.bat`**, then press the key for the fix you want (press **`[1]`** for the safe 60s freeze fix, or **`[A]`** to apply all 3 patches at once).

> **Installed in `Program Files`?** Right-click `RUN_TOOLKIT.bat` and choose **Run as administrator** (also needed if you use `[4]` to repair the Windows registry). Installs in `%LocalAppData%` or custom drives don't need admin rights.

<details>
<summary><strong>Windows SmartScreen warning ("Windows protected your PC")? Click here</strong></summary>

Windows shows SmartScreen on unsigned `.bat` / `.ps1` files downloaded from GitHub because they aren't signed with a paid commercial certificate.

- **Inspect first:** Both `RUN_TOOLKIT.bat` and `ttls-toolkit.ps1` are plain text — right-click and open them in **Notepad** to inspect every line.
- **Run safely:** Click **More info -> Run anyway**, or unblock them once in PowerShell:
  ```powershell
  Unblock-File .\RUN_TOOLKIT.bat, .\ttls-toolkit.ps1
  ```
</details>

---

## What Each Key Does

Double-clicking `RUN_TOOLKIT.bat` opens one simple menu showing live `[ON ]` / `[OFF]` / `[OK ]` status badges:

| Key | Option | What it does |
| :---: | --- | --- |
| **`[1]`** | **60s Lag/Freeze Fix** | Stops the 1-minute game stutter by changing TTLS's 60-second monitor check to 6 hours. Safe default — disables zero features. |
| **`[2]`** | **Stop AI Process (AISDK)** *(Opt-in)* | Stops `AISDK_Server.exe` from launching/respawning and spiking GPU usage. Disables local AISDK-only features — see full breakdown below. |
| **`[3]`** | **Block Silent Background Updates** *(Opt-in)* | Stops TTLS from polling and silently overwriting itself mid-session (`--back-update`). **Tradeoff:** normal startup updates (`--front-update`) still trigger when TikTok pushes a new release so you won't get locked out by `version_too_low`. |
| **`[A]`** | **Apply All 3 Fixes** | Turns `[1]`, `[2]`, and `[3]` ON together in one step. |
| **`[R]`** | **Undo All Fixes** | Restores your exact untouched original TTLS file from the automatic backup. |
| **`[4]`** | **Fix Blank/White Screen Bug** | Checks and repairs the Windows 11 `.json` registry entry (`application/json`) that causes a blank TTLS window (saves a `.reg` backup first). |
| **`[5]`** | **Backup Scenes & Settings** | Backs up your layouts and settings (`services.json` & `localStore.json`) with SHA-256 verification. **Never touches `login.json` or account credentials.** |
| **`[6]`** | **Restore Scenes Backup** | Restores a saved scene/settings backup if TTLS configs ever get corrupted (close TTLS first; never touches `login.json`). |
| **`[7]`** | **Technical Status Report** | Full read-only report of patch anchors, SHA-256 hashes, Windows `.json` registry, and config health. |
| **`[8]`** | **Change Install Folder** | Pick another TTLS folder or drag-and-drop your install folder, `.exe`, shortcut, or `main-bundle.js`. |

### Blocking `AISDK_Server.exe` (`[2]`): What Stops Working vs. What Keeps Working

| Stops working (AISDK-only local features) | Keeps working 100% (MediaSDK / EffectSDK / server-side) |
| --- | --- |
| Local Auto-Bleep / Profanity Mute (SherpaASR) | Going LIVE, NVENC/H264/H265 encoding & RTMP/Lyrax streaming |
| Local VLM & OCR Auto-Highlights / Game-Moment Detection | Regular webcam AR/beauty filters, makeup, skin smoothing & virtual background / matting |
| Gesture / Hand & Body Vibe Triggers | Manual Instant Replay & server-side LIVE Highlights |
| Local Audio VAD telemetry & Language ID (LID) | Mic Noise Suppression, Echo Cancellation & AGC |
| Local Singing/Emotion detection & Audio Fingerprinting | Cloud Bleep (when active server-side) |
| Local Co-Host Friend Recommender (XGBoost) & AISDK face-detection helper | All scene, game, window, camera & browser capture, chat & alerts |

---

## Quick FAQ & Safety

- **Is it safe and reversible?** Yes — before changing anything, an untouched backup (`main-bundle.js.bak`) is saved automatically. Press **`[R]`** anytime to restore the exact original file.
- **What happens when TikTok LIVE Studio updates?** Updates replace `main-bundle.js` with a fresh copy. Just close TTLS and run `RUN_TOOLKIT.bat` again — the script dynamically locates the targets without hardcoded names (and aborts safely with zero changes if TikTok ever fixes or rewrites them).
- **Does it touch my games or TikTok login?** Never. Game files (like `osu!.exe`), GPU drivers, and `login.json` are never read or modified.
- **Does this affect every PC?** The 60-second `ls_config.GetMonitorInfos` poll runs in every TTLS install, **but real-world impact is setup-dependent (PC by PC)**. On some GPU/driver/monitor/fullscreen combos it causes a harsh 50–80 ms freeze every minute; on others it passes quietly. If TTLS already runs smoothly on your PC, you don't need this.
- **I saw "Files may have been lost — Try reinstalling" after TTLS crashed. Did the toolkit break my install?** **No — do NOT reinstall.** Whenever TikTok LIVE Studio crashes for any reason, `tt_crash_reporter.exe` checks `md5.json` and drops a one-shot `.flag` file in `%TEMP%\TikTok LIVE Studio\` (this even happens on a 100% unpatched stock install because TTLS modifies its own `ttnet.json`). When `Launcher.exe` shows that popup, it automatically deletes the `.flag` file — just close the dialog and launch TikTok LIVE Studio again normally (or press **`[R]`** in the toolkit to clear it).
- **Does `[2]` fix Error `0xc0000142` (`STATUS_DLL_INIT_FAILED`) popups?** **Yes — if `AISDK_Server.exe` is the binary crashing.** Blocking it prevents `AISDK_Client.node` from ever loading and `AISDK_Server.exe` from ever spawning, which stops both the `0xc0000142` crash popup and its infinite respawn loop completely. **Caveat:** it will **not** fix `0xc0000142` caused by other TTLS binaries (such as `MediaSDK_Server.exe`) if the root cause on your PC is a corrupted VC++ runtime, broken GPU driver, or an antivirus/overlay DLL hook.
- **Tip for lower GPU overhead while gaming:** Click TTLS's built-in bottom-toolbar **"Turn Off LIVE Preview"** button (in PresentMon testing it dropped `MsRenderPresentLatency` P99 from `0.56 ms` to `0.21 ms`, matching Minimized `0.22 ms`, without having to minimize the window).

---

## PresentMon Benchmark Proof (A / B / E)

Measured with **Intel PresentMon 2.6.1** (180 seconds continuous gameplay per run, `t >= 4.0 s`) on **Ryzen 7 5700X, RTX 5070 12GB, 32 GB RAM, Windows 10 22H2, 165 Hz primary + 60 Hz secondary monitor**, playing **osu! Stable (Native OpenGL, `Hardware: Legacy Flip`)**:

| Metric (180s run, `t >= 4.0 s`) | **A — Baseline** (no TTLS) | **B — Unpatched TTLS** (not streaming, default preview)\* | **E — Patched TTLS (Full LIVE 1080p60 H265)**\*\* |
|---|---:|---:|---:|
| `PresentMode` / Dropped frames | 100% Legacy Flip / `0` | 100% Legacy Flip / `0` | **100% Legacy Flip / `0`** |
| Avg / Median Frametime (~FPS) | `0.365` / `0.322 ms` (`~2742 FPS`) | `0.428` / `0.388 ms` (`~2334 FPS`) | **`0.495` / `0.430 ms` (`~2019 FPS`)** |
| Worst Screen Freeze (`MsBetweenDisplayChange` max) | `3.63 ms` | **`62.90 ms`** | **`17.13 ms`** |
| Screen Freezes `> 18 ms` (3+ refreshes @ 165 Hz) | `0` | **`3`** *(exact 60.00 s cadence)* | **`0`** |
| Screen Freezes `> 50 ms` (8+ refreshes @ 165 Hz) | `0` | **`3`** | **`0`** |
| `MediaSDK_Server.exe` `OnFrameEnd > 50ms` warnings | N/A | **`3`** *(synced to ms)* | **`0`** |
| GPU Queue Stalls `MsRenderPresentLatency > 2 ms` | `0` | **`84`** *(max `13.38 ms`)* | **`19`** *(max `6.60 ms`)* |

> \* **Run B** had TTLS open in its default unminimized preview (with an auto-loaded 30 FPS camera source, which accounts for the smaller 4–7 ms ~30 Hz GPU preemption micro-spikes visible in the red curve). The three **60.00 s / ~63 ms freezes** are caused purely by the unconditional `ls_config.GetMonitorInfos` timer and still occurred even when minimized with 0 capture sources prior to patching.
>
> \*\* **Run E** was a real live broadcast at **1920×1080 @ 60 FPS, 5500 kbps, NVIDIA H265 (NVENC)** with active 60 FPS osu! game capture, USB webcam, overlay, Discord voice chat in background, **main TTLS window minimized**, and the **floating TTLS chat window visible on the 2nd monitor**.

---

## Advanced & Technical Info

<details>
<summary><strong>How It Works Under the Hood (Technical Details, Anchors & Safety Architecture)</strong></summary>

### 60s Freeze Root Cause (`main-bundle.js`)
Inside `<version>\resources\app\electron\main-bundle.js`, TTLS starts a hardcoded **60-second `setInterval()`** that polls power status and invokes the native SDK RPC `ls_config.GetMonitorInfos` via `MediaSDK_Server.exe`:

```js
// Unpatched (v1.41.2 minified example; identifiers change across builds):
function sGn() {
  cxe(), $Z(), uvt = setInterval(() => { cxe(), $Z() }, 1e3 * 60);
}
```

Every **60.00 seconds**, `ls_config.GetMonitorInfos` triggers synchronous monitor enumeration inside `MediaSDK_Server.exe` (logged as `ThreadMonitor::OnFrameEnd more than 50ms`), stalling the display/graphics pipeline for ~50–80 ms. Patch `[1]` changes only that interval to `216e5` (6 hours, safely below the 32-bit timer overflow limit).

### Dynamic Anchor Resolution (Zero Hardcoded Minified Names)
Every JS patch module resolves targets dynamically from stable unminified strings and enforces a **strict unique-match gate (`count == 1`)** before modifying anything:
- **`Freeze60s`:** `ls_config.GetMonitorInfos` -> `[getMonitorInfo] error:` -> `stopCollectPowerAndMonitor` (`clearInterval`) -> exact `setInterval(..., 60s|216e5)`.
- **`DisableAISDK`:** `AI_API_IsServerAlive(){return!1}` + `AI_API_Initialize(){return!1}` (resolves TTLS's own macOS `< 13.4` no-op stub object) -> cross-validated against `process.getSystemVersion()` + `require("./aisdk/libAISDK_Client.node")` + `require("./aisdk/AISDK_Client.node")`. Wraps return in a reversible tagged short-circuit (`/*TTLS_FIX_AISDK_OFF*/<stub>||(<orig>)`).
- **`BlockSilentUpdate`:** Anchored on `[Updater] startPollingUpdateCheck` + `startPreDownload` + `setInterval` (blocks background polling) AND `--back-update` + `--front-update` + `app_shell_cache_8311` (cross-validates `async silentInstall(<p>)` param and guards `if(<p>)return;`, preserving foreground `--front-update`).

### Safety Architecture & Compatibility
- **Atomic all-or-nothing writes:** Computes and self-verifies all module transforms in memory before writing via temp file + atomic replace (preserving exact UTF-8 no-BOM encoding).
- **Protected `.bak` & update rotation:** `main-bundle.js.bak` is never overwritten with a patched file. If an in-place TTLS update replaces `main-bundle.js` with a fresh unpatched build, the old `.bak` is archived by SHA-256 and `main-bundle.js.bak` updates to the new stock original.
- **Process & tray guard:** Refuses to edit `main-bundle.js` or restore configs while `TikTok LIVE Studio`, `MediaSDK_Server`, `AISDK_Server`, or any executable from the TTLS install folder is running.
- **Compatibility:** Tested on **TikTok LIVE Studio `v1.41.2`**; works on both **Windows PowerShell 5.1** (`JavaScriptSerializer`) and **PowerShell 7+ / `pwsh`** (`System.Text.Json.JsonDocument`).

</details>

<details>
<summary><strong>Command-Line (CLI) Automation & Flags (Optional — not needed when using RUN_TOOLKIT.bat)</strong></summary>

> Regular users do **not** need any commands — just double-click **`RUN_TOOLKIT.bat`** and press `[1]`–`[8]`. The CLI switches below are optional for scripting or automation.

Run via `powershell -NoProfile -ExecutionPolicy Bypass -File .\ttls-toolkit.ps1 <flags>` (or `RUN_TOOLKIT.bat <flags>`):

| Flag | Action |
| --- | --- |
| `-Check` | Read-only dry-run: inspects all 3 JS modules + compact diagnostics summary |
| `-Apply` | Applies Core `Freeze60s` fix (leaves already-applied opt-in modules untouched) |
| `-All` | 1-flag shorthand equivalent to `-Apply -DisableAISDK -BlockSilentUpdate` |
| `-Revert` | Restores full untouched stock `main-bundle.js` from `.bak` + SHA-256 verification |
| `-DisableAISDK` / `-EnableAISDK` | Toggle the `AISDK_Server.exe` kill-switch module ON / OFF |
| `-BlockSilentUpdate` / `-AllowSilentUpdate` | Toggle silent background update blocking ON / OFF |
| `-DisableFreeze60s` | Toggle `Freeze60s` OFF individually (restores original timer expression) |
| `-Diagnostics` | Read-only external check (Win11 `.json` MIME hives + `TTStore` JSON health) |
| `-FixJsonMime` | Backs up prior registry values (`.reg`) and repairs `.json` `Content Type` -> `application/json` |
| `-BackupConfig` | Timestamped SHA-256 backup of `services.json` & `localStore.json` (never `login.json`) |
| `-RestoreConfig` | Restores newest verified config backup (takes a pre-restore snapshot; requires TTLS closed) |
| `-BundlePath "<path>"` | Explicit target TTLS folder, `.exe`, `.lnk` shortcut, or `main-bundle.js` |
| `-ConfigDir "<path>"` | Optional explicit `TTStore` config directory override (defaults to `%AppData%\TikTok LIVE Studio\TTStore`) |

Bundle flags and diagnostics/config flags can be combined sequentially in a single command:

```powershell
# Apply all 3 fixes and back up scenes/settings in one command
.\ttls-toolkit.ps1 -All -BackupConfig

# Full read-only bundle + registry/config health check
.\ttls-toolkit.ps1 -Check -Diagnostics

# Target a custom installation folder explicitly
.\ttls-toolkit.ps1 -Apply -BundlePath "C:\Path\To\TikTok LIVE Studio"
```

</details>

> Found a bug, new TTLS build break, or want to share whether the fixes helped on your PC? Open a **GitHub Issue** with your GPU, OS, monitor setup, and TTLS version.

---

## License & Disclaimer

Released under the [MIT License](LICENSE).

This is an **unofficial, community-made client modification** that edits TikTok LIVE Studio's local JavaScript bundle (`main-bundle.js`). Modifying third-party client files may violate TikTok's Terms of Service — **use at your own risk**.

- This tool **never touches** your game files (e.g. `osu!.exe`), GPU drivers, or TikTok account credentials (`login.json`).
- Patch options (`[1]`–`[3]`) modify only `main-bundle.js` inside your TTLS folder. The optional Windows 11 blank-screen repair (`[4]` / `-FixJsonMime`) modifies only the `.json` `Content Type` registry value when you explicitly run it, after saving a `.reg` backup first.
- These fixes target specific TTLS bugs (60s `GetMonitorInfos` freeze, `AISDK_Server.exe` GPU/respawn, silent background updates, Win11 `.json` MIME blank UI, and corrupted scene JSON). They will not fix unrelated GPU bottlenecks, encoder overloads, or network drops.
