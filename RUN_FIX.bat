@echo off
setlocal
title TikTok LIVE Studio - 60s Freeze Fix

set "SCRIPT_PATH=%~dp0ttls-60s-freeze-fix.ps1"
if not exist "%SCRIPT_PATH%" (
    echo [ERROR] Could not find "%SCRIPT_PATH%".
    echo Make sure RUN_FIX.bat and ttls-60s-freeze-fix.ps1 are in the same folder.
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_PATH%" %*
set "EXIT_CODE=%ERRORLEVEL%"

:: Detect CLI mode (-Check / -Apply / -Revert / -BundlePath) safely even with special chars.
:: Never hang on pause in CLI mode; in double-click mode, pause on error so user can read it.
set "FIRST_ARG=%~1"
if not defined FIRST_ARG (
    if not "%EXIT_CODE%"=="0" (
        echo.
        pause
    )
)

exit /b %EXIT_CODE%
