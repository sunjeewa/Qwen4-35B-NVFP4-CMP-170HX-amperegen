@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0kit.ps1" %*
if errorlevel 1 (
    echo.
    echo [ERROR] Setup or launch exited with code %ERRORLEVEL%.
    pause
)
