@echo off
title KernalLink Server
color 0B
cd /d "%~dp0"

echo ======================================================================
echo                     KERNALLINK MASTER SERVER (Windows)
echo ======================================================================
echo.

:: First-run friendly: core Mouse, Keyboard, Media, Power, Volume, Brightness, Display 1 Mirror
:: and System Audio run immediately under standard permissions with zero mandatory drivers.
:: Runs once cleanly in background and auto-starts after PC restarts until stop_server.bat is run.
net session >nul 2>&1
if %ERRORLEVEL% equ 0 (
    echo [*] Administrator Privileges active.
    netsh advfirewall firewall show rule name="KernalLink Ports TCP" >nul 2>&1
    if %ERRORLEVEL% neq 0 (
        echo [*] Adding Windows Firewall exceptions for ports 8889, 8890, 8891, 8892...
        netsh advfirewall firewall delete rule name="KernalLink Ports TCP" >nul 2>&1
        netsh advfirewall firewall add rule name="KernalLink Ports TCP" dir=in action=allow protocol=TCP localport=8889,8891,8892 profile=any >nul 2>&1
        netsh advfirewall firewall add rule name="KernalLink Ports UDP" dir=in action=allow protocol=UDP localport=8890 profile=any >nul 2>&1
    )
    netsh advfirewall firewall add rule name="KernalLink App Allow" dir=in action=allow program="%~dp0KernalLink.exe" profile=any enable=yes >nul 2>&1
)

:: 1. Setup Android Platform-Tools for USB Zero-Latency
if exist "%LOCALAPPDATA%\Android\Sdk\platform-tools" (
    set "PATH=%LOCALAPPDATA%\Android\Sdk\platform-tools;%PATH%"
)
if exist "C:\platform-tools" (
    set "PATH=C:\platform-tools;%PATH%"
)

:: 2. Terminate Stale Server Instances (both .exe and background pythonw) & Free Ports 8889 / 8890 / 8891 / 8892
echo [*] Checking existing instances and freeing ports 8889 / 8890...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { (($_.Name -in @('python.exe','pythonw.exe')) -and ($_.CommandLine -match 'server\.py|pc_console\.py')) -or ($_.Name -in @('KernalLink.exe','TouchPCServer.exe','TouchPCServer_Console.exe','TouchPC_Console.exe')) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Get-NetTCPConnection -LocalPort 8889,8891,8892 -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }" >nul 2>&1
taskkill /f /im KernalLink.exe >nul 2>&1
ping 127.0.0.1 -n 2 >nul 2>&1

:: Sync newly built executable if present
if exist "%~dp0server\dist\KernalLink.exe" (
    copy /y "%~dp0server\dist\KernalLink.exe" "%~dp0KernalLink.exe" >nul 2>&1
)

:: 3. Locate Python Executable or Prebuilt Binary
set "PY_EXE="
if exist "%LOCALAPPDATA%\Programs\Python\Python314\python.exe" (
    set "PY_EXE=%LOCALAPPDATA%\Programs\Python\Python314\python.exe"
)
if "%PY_EXE%"=="" (
    where python >nul 2>&1
    if %ERRORLEVEL% equ 0 set "PY_EXE=python"
)

:: Explicit interactive terminal mode when requested via --console
if /i "%~1"=="--console" (
    echo [*] Launching KernalLink Interactive Terminal Mode...
    echo.
    if not "%PY_EXE%"=="" (
        cd /d "%~dp0server"
        "%PY_EXE%" server.py
    ) else if exist "%~dp0KernalLink.exe" (
        "%~dp0KernalLink.exe"
    )
    pause
    exit /b 0
)

:: 4. One-Time Persistent Background Launch + Auto-Start on Boot
echo [*] Starting KernalLink persistent background service & registering startup...
if not "%PY_EXE%"=="" (
    pushd "%~dp0server"
    "%PY_EXE%" server.py --daemon
    popd
) else if exist "%~dp0KernalLink.exe" (
    "%~dp0KernalLink.exe" --daemon
) else (
    color 0C
    echo [ERROR] Neither Python nor KernalLink.exe was found.
    echo Please install Python 3.14 or run KernalLink.exe.
    pause
    exit /b 1
)

:: Wait briefly for background server socket on port 8889
set "READY=0"
for /l %%i in (1,1,10) do (
    netstat -an 2>nul | findstr ":8889 " | findstr "LISTENING" >nul 2>&1
    if not errorlevel 1 (
        set "READY=1"
        goto :server_ready
    )
    ping 127.0.0.1 -n 2 >nul 2>&1
)

:server_ready
echo.
if "%READY%"=="1" (
    echo [OK] KernalLink is ACTIVE in the background on port 8889!
) else (
    echo [*] KernalLink background service launched. Check system tray near clock.
)
echo [OK] Auto-Start Enabled: Automatically restarts after Windows reboots.
echo [OK] Display Sharing ^& Audio Sharing: OFF (Only runs when toggled ON from Phone or PC).
echo.
echo   - Open the KernalLink app on your phone anytime to connect automatically.
echo   - Only stops permanently when you run: stop_server.bat
echo   - Log file: %%LOCALAPPDATA%%\KernalLink\server.log
echo.

choice /C SGC /N /T 5 /D C /M "[Optional] Press [S] Setup Drivers | [G] Control Panel | Auto-closes in 5s: "
if errorlevel 3 exit /b 0
if errorlevel 2 (
    if not "%PY_EXE%"=="" (
        start "" "%~dp0start_panel.bat"
    ) else if exist "%~dp0KernalLink.exe" (
        start "" "%~dp0KernalLink.exe" --panel
    )
    exit /b 0
)
if errorlevel 1 (
    if not "%PY_EXE%"=="" (
        pushd "%~dp0server"
        "%PY_EXE%" server.py --setup
        popd
    ) else if exist "%~dp0KernalLink.exe" (
        "%~dp0KernalLink.exe" --setup
    )
    pause
)
exit /b 0
