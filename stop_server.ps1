# Stop all processes, background services, and Windows auto-start persistence for KernalLink

$currentPid = [System.Diagnostics.Process]::GetCurrentProcess().Id

Write-Host "======================================================================" -ForegroundColor Yellow
Write-Host "          KERNALLINK - STOP BACKGROUND SERVICE & AUTO-START" -ForegroundColor Yellow
Write-Host "======================================================================" -ForegroundColor Yellow
Write-Host ""

# 0. Remove Windows Startup Auto-Run Persistence
Write-Host "[*] Disabling Windows startup auto-run persistence..." -ForegroundColor Cyan
try {
    $runPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
    if (Test-Path $runPath) {
        Remove-ItemProperty -Path $runPath -Name "KernalLinkServer" -ErrorAction SilentlyContinue
    }
    $stateDir = Join-Path $env:LOCALAPPDATA "KernalLink"
    $flagFile = Join-Path $stateDir "autostart.enabled"
    if (Test-Path $flagFile) {
        Remove-Item -Path $flagFile -Force -ErrorAction SilentlyContinue
    }
    $startupDir = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup"
    if (Test-Path $startupDir) {
        Get-ChildItem -Path $startupDir -Filter "KernalLink*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
} catch {}

# 1. Terminate Terminal Windows
Write-Host "[*] Terminating KernalLink terminal windows..." -ForegroundColor Cyan
taskkill /F /FI "WINDOWTITLE eq KernalLink*" /T >$null 2>&1
taskkill /F /FI "WINDOWTITLE eq Touch PC Controller*" /T >$null 2>&1

# 2. Terminate Standalone Executables
Write-Host "[*] Terminating standalone executables..." -ForegroundColor Cyan
$exes = @("KernalLink.exe", "TouchPCServer.exe", "TouchPCServer_Console.exe", "TouchPC_Console.exe")
foreach ($exe in $exes) {
    taskkill /F /IM $exe >$null 2>&1
}

# 3. Terminate Port 8889 (Control), 8890 (Discovery), 8891 (Audio), 8892 (File Share) listeners
Write-Host "[*] Terminating processes bound to ports 8889, 8890, 8891, and 8892..." -ForegroundColor Cyan
$ports = @(8889, 8890, 8891, 8892)
foreach ($port in $ports) {
    $lines = netstat -ano | Select-String ":$port\s"
    foreach ($line in $lines) {
        $parts = ($line.ToString().Trim() -split '\s+')
        if ($parts.Length -ge 4) {
            $p = $parts[-1]
            if ($p -match '^\d+$' -and $p -ne '0' -and $p -ne $currentPid) {
                Write-Host "   -> Terminating port $port process (PID: $p)..." -ForegroundColor Yellow
                Stop-Process -Id $p -Force -ErrorAction SilentlyContinue
                taskkill /F /T /PID $p >$null 2>&1
            }
        }
    }
}

# 4. Terminate any Python / Pythonw / CMD processes running server.py, pc_console.py, or start_server.bat
Write-Host "[*] Scanning for lingering project Python background processes..." -ForegroundColor Cyan
$projProcs = Get-CimInstance Win32_Process | Where-Object {
    ($_.ProcessId -ne $currentPid) -and (
        (
            ($_.Name -in @('python.exe', 'pythonw.exe', 'cmd.exe')) -and
            $_.CommandLine -and (
                $_.CommandLine -match 'server\.py' -or
                $_.CommandLine -match 'pc_console\.py' -or
                $_.CommandLine -match 'start_server\.bat'
            )
        ) -or
        ($_.Name -in @('KernalLink.exe', 'TouchPCServer.exe', 'TouchPCServer_Console.exe', 'TouchPC_Console.exe'))
    )
}

foreach ($proc in $projProcs) {
    Write-Host "   -> Terminating $($proc.Name) (PID: $($proc.ProcessId))..." -ForegroundColor Yellow
    taskkill /F /T /PID $proc.ProcessId >$null 2>&1
}

# 5. Clear ADB Reverse Port Mappings
Write-Host "[*] Resetting ADB reverse port rules..." -ForegroundColor Cyan
$adbPaths = @(
    "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
    "C:\platform-tools\adb.exe",
    "adb"
)
$adbCmd = ""
foreach ($p in $adbPaths) {
    if ($p -eq "adb" -or (Test-Path $p)) {
        $adbCmd = $p
        break
    }
}
if ($adbCmd) {
    & $adbCmd reverse --remove tcp:8889 >$null 2>&1
    & $adbCmd reverse --remove tcp:8891 >$null 2>&1
    & $adbCmd reverse --remove tcp:8892 >$null 2>&1
}

# 6. Detach secondary monitor & play disconnect chime
Write-Host "[*] Detaching secondary monitor & reverting to primary display..." -ForegroundColor Cyan
DisplaySwitch.exe /internal >$null 2>&1
try {
    $player = New-Object System.Media.SoundPlayer("C:\Windows\Media\Windows Hardware Remove.wav")
    $player.Play()
} catch {}

Write-Host ""
Write-Host "======================================================================" -ForegroundColor Green
Write-Host " [SUCCESS] KernalLink background service stopped!" -ForegroundColor Green
Write-Host "  * Windows auto-start disabled (will NOT run after reboot)." -ForegroundColor Green
Write-Host "  * Ports 8889 / 8890 / 8891 / 8892 released & display reverted." -ForegroundColor Green
Write-Host "  * Run start_server.bat again whenever you want to re-enable it." -ForegroundColor Green
Write-Host "======================================================================" -ForegroundColor Green
