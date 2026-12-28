"""
KernalLink Background Service & Windows Startup Persistence Manager.
Enables one-time runnable behavior: once started, KernalLink runs detached in
the background, automatically restarts after Windows reboots/logins (HKCU Run,
zero UAC required), and only stops permanently when stop_server.bat/ps1 runs.
"""

import ctypes
import os
import subprocess
import sys
from pathlib import Path

try:
    import winreg
except ImportError:
    winreg = None

RUN_REG_PATH = r"Software\Microsoft\Windows\CurrentVersion\Run"
RUN_VALUE_NAME = "KernalLinkServer"
STATE_DIR = Path(os.environ.get("LOCALAPPDATA") or (Path.home() / "AppData" / "Local")) / "KernalLink"
LOG_FILE = STATE_DIR / "server.log"
FLAG_FILE = STATE_DIR / "autostart.enabled"


def _startup_folder() -> Path:
    appdata = os.environ.get("APPDATA")
    if appdata:
        return Path(appdata) / "Microsoft" / "Windows" / "Start Menu" / "Programs" / "Startup"
    return Path.home() / "AppData" / "Roaming" / "Microsoft" / "Windows" / "Start Menu" / "Programs" / "Startup"


def build_background_command(base_dir: Path = None) -> str:
    """Returns the command line registered in Windows Run to launch silently on boot."""
    if getattr(sys, "frozen", False):
        exe_path = Path(sys.executable).resolve()
        return f'"{exe_path}" --background'

    server_dir = (base_dir or Path(__file__).parent.resolve())
    server_script = (server_dir / "server.py").resolve()
    py_exe = Path(sys.executable).resolve()
    pyw_exe = py_exe.with_name("pythonw.exe")
    runner = pyw_exe if pyw_exe.exists() else py_exe
    return f'"{runner}" "{server_script}" --background'


def build_background_argv(base_dir: Path = None) -> list:
    """Returns argv list for spawning the detached background server process."""
    if getattr(sys, "frozen", False):
        return [str(Path(sys.executable).resolve()), "--background"]

    server_dir = (base_dir or Path(__file__).parent.resolve())
    server_script = (server_dir / "server.py").resolve()
    py_exe = Path(sys.executable).resolve()
    pyw_exe = py_exe.with_name("pythonw.exe")
    runner = pyw_exe if pyw_exe.exists() else py_exe
    return [str(runner), str(server_script), "--background"]


def enable_autostart(command: str = None) -> tuple:
    """Registers KernalLink in HKCU Run so it restarts silently after PC reboot."""
    cmd = command or build_background_command()
    try:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        FLAG_FILE.write_text(cmd, encoding="utf-8")
    except OSError:
        pass

    if sys.platform != "win32" or winreg is None:
        return False, "Non-Windows platform"

    try:
        with winreg.CreateKeyEx(winreg.HKEY_CURRENT_USER, RUN_REG_PATH, 0, winreg.KEY_SET_VALUE) as key:
            winreg.SetValueEx(key, RUN_VALUE_NAME, 0, winreg.REG_SZ, cmd)
        return True, cmd
    except Exception as e:
        return False, str(e)


def disable_autostart() -> tuple:
    """Removes Windows Run persistence & startup shortcuts cleanly."""
    errors = []
    try:
        if FLAG_FILE.exists():
            FLAG_FILE.unlink()
    except OSError as e:
        errors.append(str(e))

    try:
        sdir = _startup_folder()
        if sdir.exists():
            for p in sdir.glob("KernalLink*"):
                try:
                    p.unlink()
                except OSError as e:
                    errors.append(str(e))
    except Exception as e:
        errors.append(str(e))

    if sys.platform == "win32" and winreg is not None:
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_REG_PATH, 0, winreg.KEY_SET_VALUE) as key:
                try:
                    winreg.DeleteValue(key, RUN_VALUE_NAME)
                except FileNotFoundError:
                    pass
        except FileNotFoundError:
            pass
        except Exception as e:
            errors.append(str(e))

    return (len(errors) == 0), "; ".join(errors)


def is_autostart_enabled() -> bool:
    """Returns True when HKCU Run entry for KernalLinkServer is registered."""
    if sys.platform != "win32" or winreg is None:
        return FLAG_FILE.exists()
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_REG_PATH, 0, winreg.KEY_READ) as key:
            val, _ = winreg.QueryValueEx(key, RUN_VALUE_NAME)
            return bool(str(val).strip())
    except OSError:
        return False


def detach_background_console(log_path: Path = LOG_FILE):
    """Detaches console window on Windows and redirects stdio to rotating log file."""
    try:
        log_path.parent.mkdir(parents=True, exist_ok=True)
        if log_path.exists() and log_path.stat().st_size > 2 * 1024 * 1024:
            log_path.write_text("", encoding="utf-8")
        log_stream = open(log_path, "a", encoding="utf-8", buffering=1, errors="replace")
        sys.stdout = log_stream
        sys.stderr = log_stream
        sys.stdin = None
    except Exception:
        pass

    if sys.platform == "win32":
        try:
            hwnd = ctypes.windll.kernel32.GetConsoleWindow()
            if hwnd:
                ctypes.windll.user32.ShowWindow(hwnd, 0)  # SW_HIDE
            ctypes.windll.kernel32.FreeConsole()
        except Exception:
            pass


def launch_detached_server(base_dir: Path = None) -> bool:
    """Starts the server in a fully detached background process that survives terminal close."""
    argv = build_background_argv(base_dir=base_dir)
    cwd = str((base_dir or Path(__file__).parent.resolve()))
    flags = 0
    if sys.platform == "win32":
        flags = (
            getattr(subprocess, "DETACHED_PROCESS", 0x00000008)
            | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0x00000200)
            | getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)
        )
    try:
        subprocess.Popen(
            argv,
            cwd=cwd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            close_fds=True,
            creationflags=flags,
        )
        return True
    except Exception:
        return False
