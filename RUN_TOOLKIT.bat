@echo off
setlocal
title TikTok LIVE Studio - Freeze Fix and Toolkit (v2.0.0)

set "SCRIPT_PATH=%~dp0ttls-toolkit.ps1"
if exist "%SCRIPT_PATH%" goto :run_ps
echo [ERROR] Could not find "%SCRIPT_PATH%".
echo Make sure RUN_TOOLKIT.bat and ttls-toolkit.ps1 are in the same folder.
pause
exit /b 1

:run_ps

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_PATH%" %*
set "EXIT_CODE=%ERRORLEVEL%"

:: Detect CLI mode (-Check / -Apply / -Revert / -Diagnostics / etc.) safely even with special chars.
:: Never hang on pause in CLI mode; in double-click mode, pause on error so user can read it.
set "FIRST_ARG=%~1"
if not defined FIRST_ARG (
    if not "%EXIT_CODE%"=="0" (
        echo.
        pause
    )
)

exit /b %EXIT_CODE%
