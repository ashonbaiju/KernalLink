@echo off
title KernalLink - Stop All & Disable Auto-Start
color 0E
cd /d "%~dp0"

:: ======================================================================
:: 1. Execute PowerShell Stop Controller (standard user works directly)
:: ======================================================================
if exist "%~dp0stop_server.ps1" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop_server.ps1"
) else (
    echo [*] Removing Windows startup persistence...
    reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "KernalLinkServer" /f >nul 2>&1
    del /f /q "%LOCALAPPDATA%\KernalLink\autostart.enabled" >nul 2>&1
    del /f /q "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\KernalLink*" >nul 2>&1

    echo [*] Terminating KernalLink processes and windows...
    taskkill /F /FI "WINDOWTITLE eq KernalLink*" /T >nul 2>&1
    taskkill /F /FI "WINDOWTITLE eq Touch PC Controller*" /T >nul 2>&1
    taskkill /F /IM KernalLink.exe >nul 2>&1
    taskkill /F /IM TouchPCServer.exe >nul 2>&1
    taskkill /F /IM TouchPCServer_Console.exe >nul 2>&1
    taskkill /F /IM TouchPC_Console.exe >nul 2>&1

    for /f "tokens=5" %%p in ('netstat -aon 2^>nul ^| findstr :8889') do (
        taskkill /F /PID %%p >nul 2>&1
    )
    for /f "tokens=5" %%p in ('netstat -aon 2^>nul ^| findstr :8890') do (
        taskkill /F /PID %%p >nul 2>&1
    )
    for /f "tokens=5" %%p in ('netstat -aon 2^>nul ^| findstr :8891') do (
        taskkill /F /PID %%p >nul 2>&1
    )
    for /f "tokens=5" %%p in ('netstat -aon 2^>nul ^| findstr :8892') do (
        taskkill /F /PID %%p >nul 2>&1
    )

    DisplaySwitch.exe /internal >nul 2>&1
    echo [OK] Display reverted, auto-start disabled, and all processes stopped.
)

:: 2. Only elevate if an elevated process still holds port 8889
netstat -aon 2>nul | findstr ":8889 " | findstr "LISTENING" >nul 2>&1
if %ERRORLEVEL% equ 0 (
    net session >nul 2>&1
    if %ERRORLEVEL% neq 0 (
        echo [*] Elevated background process still active; requesting Administrator stop...
        powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -WorkingDirectory '%~dp0' -Verb RunAs -Wait" >nul 2>&1
    )
)

echo.
pause
