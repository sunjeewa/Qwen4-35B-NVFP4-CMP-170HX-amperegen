@echo off
setlocal
taskkill /IM amperegen.exe /F >nul 2>&1
if errorlevel 1 (
    echo amperegen.exe is not running.
) else (
    echo Stopped amperegen.exe.
)
