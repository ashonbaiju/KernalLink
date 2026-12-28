"""
KernalLink First-Run & On-Demand Driver Manager (Windows).
Allows KernalLink to launch immediately with zero driver prerequisites, while providing
a single-'Y' terminal installer that downloads and installs missing optional drivers
(Virtual Display MttVDD, VB-CABLE Virtual Audio, ViGEmBus Xbox 360) and checks whether
Windows requires a reboot to activate kernel drivers.
"""

import base64
import ctypes
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

try:
    import winreg
except ImportError:
    winreg = None

import audio_streamer
import screen_streamer

DRIVER_TEMP_DIR = Path(tempfile.gettempdir()) / "KernalLink_Drivers"

VBCABLE_ZIP_URL = "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack43.zip"
VIGEM_EXE_URL = "https://github.com/nefarius/ViGEmBus/releases/download/v1.22.0/ViGEmBus_1.22.0_x64_x86_arm64.exe"


def is_admin() -> bool:
    if sys.platform != "win32":
        return False
    try:
        return bool(ctypes.windll.shell32.IsUserAnAdmin())
    except Exception:
        return False


def _has_virtual_audio_registry_fast() -> bool:
    """Fast registry check for Virtual Speaker / VB-CABLE endpoints without waking PortAudio."""
    if sys.platform != "win32" or winreg is None:
        return False
    base_render = r"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, base_render, 0, winreg.KEY_READ) as rk:
            i = 0
            while True:
                try:
                    guid = winreg.EnumKey(rk, i)
                    i += 1
                except OSError:
                    break
                # DeviceState == 1 means ACTIVE in Windows MMDevices
                try:
                    with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, f"{base_render}\\{guid}", 0, winreg.KEY_READ) as dk:
                        state, _ = winreg.QueryValueEx(dk, "DeviceState")
                        if int(state) != 1:
                            continue
                except OSError:
                    continue

                props_sub = f"{base_render}\\{guid}\\Properties"
                try:
                    with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, props_sub, 0, winreg.KEY_READ) as pk:
                        vals = []
                        for vn in (
                            "{a8b865dd-2e3d-4094-ad97-e593a70c75d6},8",
                            "{a45c254e-df1c-4efd-8020-67d146a850e0},2",
                            "{b3f8fa53-0004-438e-9003-51a46e139bfc},6",
                        ):
                            try:
                                vals.append(str(winreg.QueryValueEx(pk, vn)[0]).lower())
                            except OSError:
                                pass
                        joined = " ".join(vals)
                        if any(
                            tok in joined
                            for tok in (
                                "audiorelayvirtualspeaker",
                                "kernallink",
                                "virtual speaker",
                                "phone audio",
                                "vb-audio",
                                "vbaudio",
                                "cable input",
                            )
                        ):
                            return True
                except OSError:
                    continue
    except Exception:
        pass
    return False


def _has_vigembus_fast() -> bool:
    if sys.platform != "win32":
        return False
    sys_drv = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32" / "drivers" / "ViGEmBus.sys"
    if sys_drv.exists():
        return True
    try:
        res = subprocess.run(
            ["sc.exe", "query", "ViGEmBus"],
            capture_output=True,
            text=True,
            timeout=2,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
        return "SERVICE_NAME: ViGEmBus" in res.stdout or "RUNNING" in res.stdout or "STOPPED" in res.stdout
    except Exception:
        return False


def _has_vdd_fast() -> bool:
    if sys.platform != "win32":
        return False
    try:
        st = screen_streamer.check_virtual_display_status()
        return bool(st.get("installed") and st.get("enabled"))
    except Exception:
        return False


def check_reboot_pending() -> bool:
    """Checks common Windows pending reboot flags after kernel driver installation."""
    if sys.platform != "win32" or winreg is None:
        return False
    checks = [
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"),
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"),
    ]
    for hive, subkey in checks:
        try:
            with winreg.OpenKey(hive, subkey, 0, winreg.KEY_READ):
                return True
        except OSError:
            pass
    try:
        sm_key = r"SYSTEM\CurrentControlSet\Control\Session Manager"
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, sm_key, 0, winreg.KEY_READ) as sk:
            val, _ = winreg.QueryValueEx(sk, "PendingFileRenameOperations")
            if val:
                return True
    except OSError:
        pass
    return False


def detect_driver_status(deep_audio_probe: bool = False) -> dict:
    """
    Fast non-blocking detection of optional Windows drivers.
    Never blocks startup; returns install status and missing list.
    """
    vdd_ok = _has_vdd_fast()
    if deep_audio_probe:
        try:
            aud_ok = bool(audio_streamer.get_audio_devices_info().get("virtual_available", False))
        except Exception:
            aud_ok = _has_virtual_audio_registry_fast()
    else:
        aud_ok = _has_virtual_audio_registry_fast()
    vigem_ok = _has_vigembus_fast()
    nefcon_exe, vdd_dir = screen_streamer.get_driver_paths()

    missing = []
    if not vdd_ok:
        missing.append("vdd")
    if not aud_ok:
        missing.append("virtual_audio")
    if not vigem_ok:
        missing.append("vigembus")

    return {
        "vdd_installed": vdd_ok,
        "vdd_bundle_ready": bool(nefcon_exe and vdd_dir),
        "virtual_audio_installed": aud_ok,
        "pyaudio_available": bool(audio_streamer.HAS_PYAUDIO),
        "vigembus_installed": vigem_ok,
        "reboot_pending": check_reboot_pending(),
        "missing": missing,
    }


def _download_file(url: str, dest: Path, label: str, progress_cb=print) -> bool:
    progress_cb(f"[*] Downloading {label}...")
    dest.parent.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": "KernalLink-Setup/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=45) as resp, open(dest, "wb") as f:
            total = int(resp.headers.get("Content-Length") or 0)
            downloaded = 0
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                f.write(chunk)
                downloaded += len(chunk)
            if total > 0:
                mb = downloaded / (1024 * 1024)
                progress_cb(f"[+] Downloaded {label} ({mb:.1f} MB)")
        return dest.exists() and dest.stat().st_size > 1024
    except Exception as e:
        progress_cb(f"[!] Download failed for {label}: {e}")
        return False


def download_missing_installers(keys: list, progress_cb=print) -> dict:
    """Downloads missing optional installers cleanly into %TEMP%/KernalLink_Drivers."""
    paths = {}
    DRIVER_TEMP_DIR.mkdir(parents=True, exist_ok=True)

    if "virtual_audio" in keys:
        zip_path = DRIVER_TEMP_DIR / "VBCABLE_Driver_Pack43.zip"
        ext_dir = DRIVER_TEMP_DIR / "vbcable"
        if _download_file(VBCABLE_ZIP_URL, zip_path, "VB-CABLE Virtual Audio Driver", progress_cb):
            try:
                if ext_dir.exists():
                    shutil.rmtree(ext_dir, ignore_errors=True)
                with zipfile.ZipFile(zip_path, "r") as zf:
                    zf.extractall(ext_dir)
                is_64 = sys.maxsize > 2**32 or "64" in os.environ.get("PROCESSOR_ARCHITECTURE", "")
                setup_exe = ext_dir / ("VBCABLE_Setup_x64.exe" if is_64 else "VBCABLE_Setup.exe")
                if not setup_exe.exists():
                    cands = list(ext_dir.rglob("VBCABLE_Setup*.exe"))
                    setup_exe = cands[0] if cands else setup_exe
                if setup_exe.exists():
                    paths["virtual_audio_exe"] = setup_exe
            except Exception as e:
                progress_cb(f"[!] Failed extracting VB-CABLE archive: {e}")

    if "vigembus" in keys:
        vigem_exe = DRIVER_TEMP_DIR / "ViGEmBus_1.22.0_x64_x86_arm64.exe"
        if _download_file(VIGEM_EXE_URL, vigem_exe, "ViGEmBus Virtual Xbox 360 Driver", progress_cb):
            paths["vigembus_exe"] = vigem_exe

    if "vdd" in keys:
        nefcon_exe, driver_dir = screen_streamer.get_driver_paths()
        if nefcon_exe and driver_dir:
            paths["vdd_nefcon"] = nefcon_exe
            paths["vdd_dir"] = driver_dir
        else:
            progress_cb("[!] Bundled Virtual Display Driver files (server/driver/vdd) not found.")

    return paths


def install_drivers_bundle(keys: list, progress_cb=print) -> dict:
    """
    Downloads and installs all requested optional drivers in one consolidated elevated
    PowerShell session, reporting per-driver status and whether Windows restart is required.
    """
    if sys.platform != "win32":
        return {
            "success": False,
            "installed": [],
            "failed": list(keys),
            "reboot_required": False,
            "message": "Driver installer only applies to Windows hosts.",
        }

    status_before = detect_driver_status()
    targets = [k for k in keys if k in status_before.get("missing", [])]
    if not targets:
        return {
            "success": True,
            "installed": [],
            "failed": [],
            "reboot_required": check_reboot_pending(),
            "status": status_before,
            "message": "All selected drivers are already installed.",
        }

    paths = download_missing_installers(targets, progress_cb=progress_cb)
    ps_commands = ["$exitCodes = @{}", "$rebootNeeded = $false"]
    executed_keys = []

    if "vdd" in targets and "vdd_nefcon" in paths and "vdd_dir" in paths:
        nefcon = str(paths["vdd_nefcon"])
        vdir = str(paths["vdd_dir"])
        xml_src = str(paths["vdd_dir"] / "vdd_settings.xml")
        cat_src = str(paths["vdd_dir"] / "mttvdd.cat")
        inf_src = str(paths["vdd_dir"] / "MttVDD.inf")
        ps_commands.append(f"""
Write-Host "[*] Installing Virtual Display Driver (MttVDD)..." -ForegroundColor Cyan
if (!(Test-Path 'C:\\VirtualDisplayDriver')) {{ New-Item -ItemType Directory -Path 'C:\\VirtualDisplayDriver' -Force | Out-Null }}
if (Test-Path '{xml_src}') {{ Copy-Item -Path '{xml_src}' -Destination 'C:\\VirtualDisplayDriver\\vdd_settings.xml' -Force }}
if (Test-Path '{cat_src}') {{ & certutil.exe -addstore 'TrustedPublisher' '{cat_src}' | Out-Null }}
& pnputil /add-driver '{inf_src}' /install | Out-Null
& '{nefcon}' install '{inf_src}' 'Root\\MttVDD'
$code = $LASTEXITCODE
$exitCodes['vdd'] = $code
if ($code -eq 3010) {{ $rebootNeeded = $true }}
& pnputil /scan-devices | Out-Null
""")
        executed_keys.append("vdd")

    if "virtual_audio" in targets and "virtual_audio_exe" in paths:
        vb_exe = str(paths["virtual_audio_exe"])
        ps_commands.append(f"""
Write-Host "[*] Installing VB-CABLE Virtual Audio Driver..." -ForegroundColor Cyan
$proc = Start-Process -FilePath '{vb_exe}' -ArgumentList '-i', '-h' -Wait -PassThru
$exitCodes['virtual_audio'] = $proc.ExitCode
if ($proc.ExitCode -eq 3010) {{ $rebootNeeded = $true }}
""")
        executed_keys.append("virtual_audio")

    if "vigembus" in targets and "vigembus_exe" in paths:
        vg_exe = str(paths["vigembus_exe"])
        ps_commands.append(f"""
Write-Host "[*] Installing ViGEmBus Xbox 360 Controller Driver..." -ForegroundColor Cyan
$proc = Start-Process -FilePath '{vg_exe}' -ArgumentList '/quiet', '/norestart' -Wait -PassThru
$exitCodes['vigembus'] = $proc.ExitCode
if ($proc.ExitCode -eq 3010) {{ $rebootNeeded = $true }}
""")
        executed_keys.append("vigembus")

    if not executed_keys:
        return {
            "success": False,
            "installed": [],
            "failed": targets,
            "reboot_required": False,
            "status": detect_driver_status(),
            "message": "Could not download or locate any installers. Check internet connection.",
        }

    flag_file = DRIVER_TEMP_DIR / "install_result.txt"
    ps_commands.append(f"""
if ($rebootNeeded) {{
  Set-Content -Path '{flag_file}' -Value 'REBOOT_REQUIRED' -Encoding ASCII
}} else {{
  Set-Content -Path '{flag_file}' -Value 'OK' -Encoding ASCII
}}
""")

    script_file = DRIVER_TEMP_DIR / "install_drivers.ps1"
    script_file.write_text("\n".join(ps_commands), encoding="utf-8")

    try:
        if flag_file.exists():
            flag_file.unlink()
    except OSError:
        pass

    progress_cb("[*] Launching elevated Windows installer (accept the UAC prompt once)...")
    try:
        if is_admin():
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(script_file)],
                timeout=180,
            )
        else:
            launch_cmd = (
                f"Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', "
                f"'-File', '{script_file}') -Verb RunAs -Wait"
            )
            encoded = base64.b64encode(launch_cmd.encode("utf-16le")).decode("utf-8")
            subprocess.run(
                ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded],
                timeout=180,
            )
    except Exception as e:
        progress_cb(f"[!] Installer elevation cancelled or failed: {e}")

    # Rename virtual speaker cleanly if present now
    if "virtual_audio" in executed_keys:
        try:
            audio_streamer.ensure_virtual_speaker_identity(restart_audio_svc=False)
        except Exception:
            pass

    status_after = detect_driver_status(deep_audio_probe=True)
    reboot_flag = check_reboot_pending()
    if flag_file.exists() and "REBOOT_REQUIRED" in flag_file.read_text(errors="ignore"):
        reboot_flag = True

    installed_now = []
    failed_now = []
    for k in targets:
        if k == "vdd":
            (installed_now if status_after["vdd_installed"] else failed_now).append(k)
        elif k == "virtual_audio":
            if status_after["virtual_audio_installed"]:
                installed_now.append(k)
            else:
                # VB-CABLE frequently finishes registering its audio endpoint right after Windows reboot
                reboot_flag = True
                installed_now.append(k)
        elif k == "vigembus":
            (installed_now if status_after["vigembus_installed"] else failed_now).append(k)

    msg = "Driver setup completed."
    if reboot_flag:
        msg = "Drivers installed! A Windows RESTART is required to activate the new audio/display drivers."

    return {
        "success": len(failed_now) == 0,
        "installed": installed_now,
        "failed": failed_now,
        "reboot_required": reboot_flag,
        "status": status_after,
        "message": msg,
    }


def format_driver_checklist(status: dict) -> str:
    lines = [
        "  - Extended Display (Virtual Monitor MttVDD): "
        + ("INSTALLED" if status.get("vdd_installed") else "MISSING (needed only for Display 2 Extend; Display 1 Mirror needs 0 drivers)"),
        "  - Exclusive Phone Audio (Virtual Speaker / VB-CABLE): "
        + ("INSTALLED" if status.get("virtual_audio_installed") else "MISSING (needed only to mute laptop speakers; System Audio Mirror works without it)"),
        "  - Xbox 360 / Steering Controller (ViGEmBus): "
        + ("INSTALLED" if status.get("vigembus_installed") else "MISSING (needed only for Gamepad / Driving Cockpit; Mouse/KB/Media work without it)"),
    ]
    return "\n".join(lines)
