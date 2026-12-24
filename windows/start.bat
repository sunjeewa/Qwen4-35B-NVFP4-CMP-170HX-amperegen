@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0kit.ps1" -NoDownload %*
if errorlevel 1 (
    echo.
    echo [ERROR] Server exited with code %ERRORLEVEL%.
    pause
)
