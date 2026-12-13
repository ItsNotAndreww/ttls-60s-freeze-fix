# TikTok LIVE Studio — 60-Second Freeze Fix

A small, self-contained Windows PowerShell patcher that eliminates the recurring **60-second 50–80 ms game freeze / stutter** caused by **TikTok LIVE Studio (TTLS)** running in the background (even with an empty scene and without streaming).

Zero dependencies (no Python, no `.exe`, no third-party binaries) — just plain, auditable PowerShell (`ttls-60s-freeze-fix.ps1`) and a double-click launcher (`RUN_FIX.bat`).

![Before vs After Frametime](assets/before_after_frametime.png)

---

## Root Cause (What the Bug Actually Does)

Inside TikTok LIVE Studio's Electron main bundle (`<version>\resources\app\electron\main-bundle.js`), TTLS starts a hardcoded **60-second `setInterval()`** that polls power status and calls the native SDK RPC `ls_config.GetMonitorInfos` via `MediaSDK_Server.exe`:

```js
// Unpatched (v1.41.2 minified example; identifiers change across builds):
function sGn() {
  cxe(), $Z(), uvt = setInterval(() => { cxe(), $Z() }, 1e3 * 60);
}
```

Every **60.00 seconds**, `ls_config.GetMonitorInfos` triggers a synchronous display/monitor enumeration inside `MediaSDK_Server.exe` (logged as `ThreadMonitor::OnFrameEnd more than 50ms`). On Windows, this blocks the display/graphics pipeline for **~50–80 ms**, causing a sharp freeze/stutter in low-latency games (especially OpenGL titles like **osu! Stable**), even when:
- the scene is completely empty (0 sources),
- you are not streaming,
- HAGS, MPO, Process Lasso, AI filters, or `--disable-gpu` have already been tried.

### What This Fix Does
This patcher **does not delete any functions** or modify Windows, drivers, or game files. It only changes that single `setInterval` period from **60 seconds** (`1e3*60` / `60000` / `6e4`) to **6 hours** (`216e5` = `21,600,000 ms`, safely below the 32-bit timer overflow limit).

### Does This Affect Every PC?
The 60-second `ls_config.GetMonitorInfos` poll runs in every TikTok LIVE Studio installation, **but its real-world impact is setup-dependent (PC by PC)**. On some GPU/driver/monitor/fullscreen combinations it triggers a harsh 50–80 ms freeze every minute, while on other setups it passes quietly with little to no noticeable stutter.

If you are getting rhythmic ~60-second hitches or freezes while TTLS is open, this fix targets that exact cause. If TTLS already runs smoothly on your machine, you don't need it.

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

**Tip for best smoothness:** In addition to applying this fix, **minimize the main TikTok LIVE Studio window** while playing (keeping the floating chat popout on a second monitor does not hurt frame pacing). Leaving the full TTLS preview UI open triggers separate ~30 Hz GPU preemption micro-stalls on Windows.

---

## How to Use

1. **Close TikTok LIVE Studio completely** (right-click its icon in the Windows system tray -> Quit, and make sure no background `MediaSDK_Server.exe` remains).
2. Click the green **Code** button -> **Download ZIP** (or grab the latest ZIP from **Releases**) and extract it to a folder.
3. Double-click **`RUN_FIX.bat`**:
    - **`[1] Apply Fix`** — verifies anchors, saves an untouched `.bak` backup, applies the single-site `60s -> 6h` patch, and prints a diff + SHA-256 hash.
    - **`[2] Restore Backup`** — restores the exact original `main-bundle.js` from `.bak` and verifies SHA-256.
    - **`[3] Check Status (Dry-Run)`** — read-only check showing whether your install is unpatched or already patched.
    - **`[4] Change Target`** — manually enter or drag-and-drop any TTLS folder, `.exe`, `.lnk` shortcut, or `main-bundle.js` (auto-detection checks Windows Registry, Desktop/Start Menu `.lnk` shortcuts, and standard/fixed-drive paths automatically).

> **Protected folder note:** If TikTok LIVE Studio is installed under `C:\Program Files\...`, Windows requires elevation to write there — right-click `RUN_FIX.bat` and choose **Run as administrator**. Installs under `%LocalAppData%` or user-writable folders do **not** require admin rights.

### Windows SmartScreen Notice
When you download a `.zip` containing unsigned `.bat` / `.ps1` scripts from GitHub, Windows Defender SmartScreen may display a blue **"Windows protected your PC"** warning. This happens because the scripts are not signed with a paid commercial code-signing certificate (Mark-of-the-Web).

- **Verify it yourself first:** Both `RUN_FIX.bat` and `ttls-60s-freeze-fix.ps1` are 100% plain-text, un-obfuscated source files — right-click either file and open it in **Notepad** to inspect every single line before running.
- **How to run safely:** Click **More info -> Run anyway**, *or* unblock the extracted files once in PowerShell:
  ```powershell
  Unblock-File .\RUN_FIX.bat, .\ttls-60s-freeze-fix.ps1
  ```

### CLI Usage (Optional)
```powershell
# Read-only status check
powershell -NoProfile -ExecutionPolicy Bypass -File .\ttls-60s-freeze-fix.ps1 -Check

# Apply fix non-interactively
powershell -NoProfile -ExecutionPolicy Bypass -File .\ttls-60s-freeze-fix.ps1 -Apply

# Revert to original backup
powershell -NoProfile -ExecutionPolicy Bypass -File .\ttls-60s-freeze-fix.ps1 -Revert

# Target a specific folder or file explicitly
powershell -NoProfile -ExecutionPolicy Bypass -File .\ttls-60s-freeze-fix.ps1 -Check -BundlePath "C:\Path\To\TikTok LIVE Studio"
```

### After a TikTok LIVE Studio Update
Future TTLS updates install a fresh `main-bundle.js`. Simply close TTLS and run `RUN_FIX.bat` again — the script dynamically re-resolves minified symbols from stable unminified anchors:
1. `ls_config.GetMonitorInfos` -> resolves the monitor RPC helper function.
2. `[getMonitorInfo] error:` -> resolves the async polling wrapper calling that RPC.
3. `stopCollectPowerAndMonitor` -> cross-validates the timer handle variable via `clearInterval(...)`.
4. Matches the exact `setInterval(...)` call and **refuses to touch the file unless there is exactly 1 unambiguous match**.

---

## Safety Guarantees

- **Strict unique-match gate:** If `0` or `>1` matches are found (e.g., if TikTok officially fixes or refactors the timer), the script aborts cleanly with zero file changes.
- **Idempotent & update-safe backups:** Running Apply on an already-patched file never touches `main-bundle.js` or `.bak`. If an in-place TTLS update replaces `main-bundle.js` with a fresh unpatched version in the same folder, the previous `.bak` is archived by SHA-256 and `main-bundle.js.bak` is updated to the new unpatched original so `Restore Backup` always matches your installed version.
- **Process & tray guard:** Refuses to modify files while `TikTok LIVE Studio`, `MediaSDK_Server`, `AISDK_Server`, or any executable running from the TTLS install directory is still open (including system tray).
- **Clean permission check:** Checks write access upfront and gives a clear "Run as administrator" instruction instead of crashing on protected folders like `Program Files`.

---

## Under Investigation (v2.0 Roadmap)

The following community-reported TikTok LIVE Studio issues are currently under investigation for a potential modular v2.0 patcher (**not promised until verified with reproducible tests**):

- **`AISDK_server` high GPU usage (70–100%)** and automatic process respawning even when AI/beauty filters are disabled.
- **30 Hz preview & open-window micro-stalls** — testing whether TTLS's built-in "Turn Off LIVE Preview" toggle fully eliminates the ~30 Hz GPU stalls compared to minimizing, and investigating open-window UI throttling / Co-Host auto-reenable behavior.
- **One-click Windows diagnostics/fixes** for common TTLS breakages (the Windows 11 `.json` MIME registry blank-UI bug and corrupted scene/source configs causing startup/runtime freezes).
- **Forced silent auto-updates** and **hidden audio processing flags**.

If you run into any of these issues — or want to report whether the 60s fix resolved your freezes — please open a **GitHub Issue** with your GPU, OS, monitor setup, and TTLS version.

---

## License & Disclaimer

Released under the [MIT License](LICENSE).

This is an **unofficial, community-made client modification** that edits TikTok LIVE Studio's local JavaScript bundle (`main-bundle.js`). Modifying third-party client files may violate TikTok's Terms of Service — **use at your own risk**.

- This tool **never touches** your game files (e.g. `osu!.exe`), Windows registry, drivers, or system settings.
- It **only** addresses the recurring **60-second `ls_config.GetMonitorInfos` freeze** inside TikTok LIVE Studio. It will not fix unrelated GPU bottlenecks, capture misconfigurations, or network drops.
