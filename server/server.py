"""
High-Performance PC Server for Touch PC Controller.
Handles Xbox 360 emulation (ViGEm), Trackpad Mouse, Keyboard, and Media controls via WebSockets.
"""

import sys
import os
import json
import asyncio
import socket
import subprocess
import threading
import math
import struct
import ctypes
import csv
import io
import uuid
import time
from ctypes import wintypes
from pathlib import Path

# Add current dir to path for local imports
server_dir = Path(__file__).parent.resolve()
sys.path.insert(0, str(server_dir))

import websockets
import virtual_gamepad as vg
import input_handler
import screen_streamer
import audio_streamer
import driver_manager
import service_persistence
import file_transfer
import clipboard_sync

IS_BACKGROUND_MODE = ("--background" in sys.argv)
if IS_BACKGROUND_MODE and "--panel" not in sys.argv and "--gui" not in sys.argv:
    service_persistence.detach_background_console()

try:
    import pystray
    from PIL import Image, ImageDraw
    HAS_PYSTRAY = True
except ImportError:
    HAS_PYSTRAY = False

# Constants & Port
PORT = 8889
AUDIO_PORT = 8891
FILE_PORT = file_transfer.FILE_PORT

# Map distinct ViGEm button flags to all recognized alias names
BUTTON_FLAG_TO_NAMES = {
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_A: {"A"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_B: {"B"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_X: {"X"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_Y: {"Y"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_LEFT_SHOULDER: {"LB", "L1"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_RIGHT_SHOULDER: {"RB", "R1"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_LEFT_THUMB: {"THUMBL", "LS", "L3"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_RIGHT_THUMB: {"THUMBR", "RS", "R3"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_START: {"START", "MENU"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_BACK: {"BACK", "SELECT", "VIEW"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_UP: {"UP"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_DOWN: {"DOWN"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_LEFT: {"LEFT"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_RIGHT: {"RIGHT"},
    vg.vcom.XUSB_BUTTON.XUSB_GAMEPAD_GUIDE: {"GUIDE", "HOME", "XBOX"},
}
BUTTON_MAP = {name: flag for flag, names in BUTTON_FLAG_TO_NAMES.items() for name in names}

_VIRTUAL_ADAPTER_KEYWORDS = (
    "virtual",
    "virtualbox",
    "vmware",
    "hyper-v",
    "vethernet",
    "tap-",
    "tap ",
    "wintun",
    "openvpn",
    "tunnel",
    "tun",
    "wireguard",
    "zerotier",
    "loopback",
    "bluetooth",
    "teredo",
    "isatap",
    "miniport",
    "kernel debug",
    "wan ",
)


def _enable_shutdown_privilege() -> bool:
    """Enables SeShutdownPrivilege on the current 64-bit/32-bit process token."""
    if sys.platform != "win32":
        return False
    try:
        class LUID(ctypes.Structure):
            _fields_ = [("LowPart", wintypes.DWORD), ("HighPart", wintypes.LONG)]

        class LUID_AND_ATTRIBUTES(ctypes.Structure):
            _fields_ = [("Luid", LUID), ("Attributes", wintypes.DWORD)]

        class TOKEN_PRIVILEGES(ctypes.Structure):
            _fields_ = [("PrivilegeCount", wintypes.DWORD), ("Privileges", LUID_AND_ATTRIBUTES * 1)]

        adv = ctypes.WinDLL("advapi32", use_last_error=True)
        k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        k32.GetCurrentProcess.restype = wintypes.HANDLE
        k32.CloseHandle.argtypes = [wintypes.HANDLE]
        adv.OpenProcessToken.argtypes = [wintypes.HANDLE, wintypes.DWORD, ctypes.POINTER(wintypes.HANDLE)]
        adv.OpenProcessToken.restype = wintypes.BOOL
        adv.LookupPrivilegeValueW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR, ctypes.POINTER(LUID)]
        adv.LookupPrivilegeValueW.restype = wintypes.BOOL
        adv.AdjustTokenPrivileges.argtypes = [
            wintypes.HANDLE,
            wintypes.BOOL,
            ctypes.POINTER(TOKEN_PRIVILEGES),
            wintypes.DWORD,
            ctypes.c_void_p,
            ctypes.c_void_p,
        ]
        adv.AdjustTokenPrivileges.restype = wintypes.BOOL

        token = wintypes.HANDLE()
        # TOKEN_ADJUST_PRIVILEGES (0x20) | TOKEN_QUERY (0x08)
        if not adv.OpenProcessToken(k32.GetCurrentProcess(), 0x0028, ctypes.byref(token)):
            return False
        try:
            luid = LUID()
            if not adv.LookupPrivilegeValueW(None, "SeShutdownPrivilege", ctypes.byref(luid)):
                return False
            tp = TOKEN_PRIVILEGES(1, (LUID_AND_ATTRIBUTES(luid, 0x00000002),))
            ctypes.set_last_error(0)
            ok = adv.AdjustTokenPrivileges(token, False, ctypes.byref(tp), 0, None, None)
            err = ctypes.get_last_error()
            return bool(ok) and err == 0
        finally:
            k32.CloseHandle(token)
    except Exception:
        return False


def _arm_wake_adapters_async():
    """Attempts to enable wake capability on programmable Wi-Fi/Ethernet NICs when elevated."""
    if sys.platform != "win32":
        return
    try:
        res = subprocess.run(
            ["powercfg", "-devicequery", "wake_programmable"],
            capture_output=True,
            text=True,
            timeout=4,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
        if res.returncode != 0:
            return
        for raw_line in res.stdout.splitlines():
            name = raw_line.strip()
            if not name or name.upper() == "NONE":
                continue
            low = name.lower()
            if any(k in low for k in _VIRTUAL_ADAPTER_KEYWORDS):
                continue
            if any(k in low for k in ("wi-fi", "wifi", "wireless", "ethernet", "gbe", "realtek", "intel")):
                subprocess.run(
                    ["powercfg", "-deviceenablewake", name],
                    capture_output=True,
                    timeout=3,
                    creationflags=subprocess.CREATE_NO_WINDOW,
                )
    except Exception:
        pass


class _BrightnessController:
    """
    Persistent in-process Windows WMI COM brightness controller (~11ms updates)
    using a latest-wins background worker so dragging the mobile slider updates smoothly.
    """

    def __init__(self):
        self.level = 80
        self.supported = True
        self._lock = threading.Lock()
        self._pending = None
        self._last_set_ts = 0.0
        self._last_read_ts = 0.0
        self._event = threading.Event()
        self._svc = None
        self._method_obj = None
        self._in_params = None
        if sys.platform == "win32":
            threading.Thread(target=self._worker_loop, daemon=True).start()

    def _connect_wmi(self):
        import win32com.client
        loc = win32com.client.Dispatch("WbemScripting.SWbemLocator")
        self._svc = loc.ConnectServer(".", r"root\WMI")
        methods = list(self._svc.ExecQuery("SELECT * FROM WmiMonitorBrightnessMethods"))
        if methods:
            self._method_obj = methods[0]
            meth_def = self._method_obj.Methods_("WmiSetBrightness")
            self._in_params = meth_def.InParameters.SpawnInstance_()
            self._in_params.Properties_.Item("Timeout").Value = 1
            self.supported = True
        else:
            self._method_obj = None
            self._in_params = None
            self.supported = False

    def _read_wmi_brightness(self):
        if self._svc is None:
            self._connect_wmi()
        if self._svc is None:
            return
        rows = list(self._svc.ExecQuery("SELECT CurrentBrightness FROM WmiMonitorBrightness"))
        if rows:
            val = rows[0].CurrentBrightness
            if val is not None:
                self.level = max(0, min(100, int(val)))
                self.supported = True
        else:
            self.supported = False

    def _write_wmi_brightness(self, pct: int):
        if self._method_obj is None or self._in_params is None:
            self._connect_wmi()
        if self._method_obj is not None and self._in_params is not None:
            self._in_params.Properties_.Item("Brightness").Value = int(pct)
            self._method_obj.ExecMethod_("WmiSetBrightness", self._in_params)
            self.supported = True

    def _worker_loop(self):
        try:
            import pythoncom
            pythoncom.CoInitialize()
        except Exception:
            pass

        try:
            self._connect_wmi()
            self._read_wmi_brightness()
            self._last_read_ts = time.monotonic()
        except Exception:
            self._svc = None
            self._method_obj = None

        while True:
            self._event.wait(timeout=2.0)
            self._event.clear()

            while True:
                with self._lock:
                    target = self._pending
                    self._pending = None
                if target is None:
                    break
                try:
                    self._write_wmi_brightness(target)
                except Exception:
                    # Reconnect COM handle once (e.g. after Windows wakes from Sleep)
                    try:
                        self._connect_wmi()
                        self._write_wmi_brightness(target)
                    except Exception:
                        self._svc = None
                        self._method_obj = None
                        self._apply_ddc_fallback(target)

            # Periodically sync external Windows Fn brightness hotkeys when idle
            now = time.monotonic()
            if (now - self._last_set_ts) > 2.0 and (now - self._last_read_ts) > 2.0:
                self._last_read_ts = now
                try:
                    self._read_wmi_brightness()
                except Exception:
                    self._svc = None

    def _apply_ddc_fallback(self, pct: int):
        """Optional external monitor DDC/CI fallback when WmiMonitorBrightnessMethods is unavailable."""
        try:
            class _PHYS_MON(ctypes.Structure):
                _fields_ = [("hPhysicalMonitor", wintypes.HANDLE), ("szPhysicalMonitorDescription", wintypes.WCHAR * 128)]

            user32 = ctypes.WinDLL("user32", use_last_error=True)
            dxva2 = ctypes.WinDLL("dxva2", use_last_error=True)
            hmon = user32.MonitorFromPoint(wintypes.POINT(0, 0), 1)
            cnt = wintypes.DWORD(0)
            if not dxva2.GetNumberOfPhysicalMonitorsFromHMONITOR(hmon, ctypes.byref(cnt)) or cnt.value == 0:
                return
            arr = (_PHYS_MON * cnt.value)()
            if not dxva2.GetPhysicalMonitorsFromHMONITOR(hmon, cnt.value, arr):
                return
            try:
                lo, cur, hi = wintypes.DWORD(), wintypes.DWORD(), wintypes.DWORD()
                for m in arr:
                    if dxva2.GetMonitorBrightness(m.hPhysicalMonitor, ctypes.byref(lo), ctypes.byref(cur), ctypes.byref(hi)):
                        span = max(1, hi.value - lo.value)
                        target = int(lo.value + (pct / 100.0) * span)
                        if dxva2.SetMonitorBrightness(m.hPhysicalMonitor, target):
                            self.supported = True
            finally:
                dxva2.DestroyPhysicalMonitors(cnt.value, arr)
        except Exception:
            pass

    def set_level(self, percent: int):
        pct = max(0, min(100, int(percent)))
        with self._lock:
            self.level = pct
            self._pending = pct
            self._last_set_ts = time.monotonic()
        self._event.set()


class TouchServer:
    def __init__(self):
        input_handler.attach_interactive_desktop()
        self.input_handler = input_handler.InputHandler()
        self.gamepad = None
        self.connected_clients = set()
        self.panel_clients = set()
        self.audio_clients = set()
        self.file_clients = set()
        self.screen_sessions = {}
        self._packet_count = 0
        self.screen_mode_enabled = False
        self.monitor_mode_enabled = False
        self.audio_mode_enabled = False
        self.file_mode_enabled = False
        self.clipboard_sync_enabled = False
        self.pending_setup_targets = []
        self.awaiting_setup_confirm = False
        self._setup_running = False
        self.current_fps = 60
        self.current_quality = 80
        self.current_scale = 1.0
        self.current_monitor = 0
        # Track primary (control) websocket per client IP for deduplication
        self._client_by_ip: dict = {}
        self._loop = None
        # Audio relay server (strictly dormant until explicitly turned ON)
        self.audio_relay = audio_streamer.get_audio_relay(port=AUDIO_PORT)
        self.audio_relay.on_device_changed = self._on_external_audio_change
        # Two-way streaming file transfer server (strictly dormant until File Share is opened/enabled)
        self.file_server = file_transfer.FileTransferServer(
            port=FILE_PORT,
            shared_dir_provider=file_transfer.get_shared_dir,
            on_files_changed=self._on_external_file_change,
        )
        self._file_watch_task = None
        self._last_file_sig = None
        # Two-way clipboard sync watcher (runs only while phone connected & sync enabled)
        self.clipboard_watcher = clipboard_sync.ClipboardWatcher(
            on_local_copy=self._on_pc_clipboard_copied,
        )
        # Initialize virtual Xbox 360 controller only if ViGEmBus is present; core PC features always work without it
        self.get_or_create_gamepad(silent_if_missing=True)
        # Persistent WMI COM brightness controller + physical MAC addresses for Wake-on-LAN
        self.brightness_ctrl = _BrightnessController()
        self._mac_addresses = self._detect_mac_addresses()
        threading.Thread(target=_arm_wake_adapters_async, daemon=True).start()

    def _detect_mac_addresses(self) -> list:
        """Returns physical Wi-Fi/Ethernet MAC addresses via getmac, active links prioritized first."""
        active_macs = []
        idle_macs = []
        try:
            if sys.platform == "win32":
                res = subprocess.run(
                    ["getmac", "/v", "/fo", "csv"],
                    capture_output=True,
                    text=True,
                    timeout=4,
                    creationflags=subprocess.CREATE_NO_WINDOW,
                )
                rows = list(csv.reader(io.StringIO(res.stdout)))
                for row in rows[1:]:
                    if len(row) < 4:
                        continue
                    conn_name, adapter_desc, raw_mac, transport = row[0], row[1], row[2], row[3]
                    combined = f"{conn_name} {adapter_desc}".lower()
                    if any(k in combined for k in _VIRTUAL_ADAPTER_KEYWORDS):
                        continue
                    mac = raw_mac.strip().replace("-", ":").upper()
                    if len(mac) != 17 or mac == "00:00:00:00:00:00" or mac == "N/A":
                        continue
                    is_active = ("disconnected" not in transport.lower()) and ("n/a" not in transport.lower())
                    target_list = active_macs if is_active else idle_macs
                    if mac not in active_macs and mac not in idle_macs:
                        target_list.append(mac)
            macs = active_macs + idle_macs
            if not macs:
                node = uuid.getnode()
                mac = ":".join(f"{(node >> shift) & 0xFF:02X}" for shift in range(40, -1, -8))
                if mac != "00:00:00:00:00:00":
                    macs.append(mac)
            return macs
        except Exception:
            return []

    def prepare_for_power_action(self):
        """Releases display/audio/gamepad capture handles cleanly before Sleep/Restart/Shutdown."""
        try:
            self.stop_all_screen_sessions()
        except Exception:
            pass
        try:
            self.audio_relay.stop()
        except Exception:
            pass
        try:
            self.release_gamepad()
        except Exception:
            pass
        if self.monitor_mode_enabled:
            self.monitor_mode_enabled = False
            try:
                screen_streamer.switch_display_mode("internal")
            except Exception:
                pass
        if sys.platform == "win32":
            try:
                k32 = ctypes.WinDLL("kernel32", use_last_error=True)
                k32.SetThreadExecutionState.argtypes = [wintypes.DWORD]
                k32.SetThreadExecutionState.restype = wintypes.DWORD
                # Clear any lingering system/display stay-awake flags before sleep
                k32.SetThreadExecutionState(0x80000000)
            except Exception:
                pass

    def execute_power_action(self, act: str):
        """Executes Windows 11-safe Lock, Sleep, Wake, Display Off, Restart, or Shutdown."""
        if sys.platform != "win32":
            return

        if act == "lock":
            user32 = ctypes.WinDLL("user32", use_last_error=True)
            user32.LockWorkStation.restype = wintypes.BOOL
            if not user32.LockWorkStation():
                rundll = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "rundll32.exe")
                subprocess.Popen([rundll, "user32.dll,LockWorkStation"], creationflags=subprocess.CREATE_NO_WINDOW)
            return

        if act == "display_off":
            user32 = ctypes.WinDLL("user32", use_last_error=True)
            # HWND_BROADCAST=0xFFFF, WM_SYSCOMMAND=0x0112, SC_MONITORPOWER=0xF170, POWER_OFF=2
            user32.SendNotifyMessageW(wintypes.HWND(0xFFFF), 0x0112, 0xF170, 2)
            return

        if act == "wake":
            k32 = ctypes.WinDLL("kernel32", use_last_error=True)
            user32 = ctypes.WinDLL("user32", use_last_error=True)
            k32.SetThreadExecutionState.argtypes = [wintypes.DWORD]
            # Pulse ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED briefly, then revert to ES_CONTINUOUS
            k32.SetThreadExecutionState(0x80000003)
            user32.SendNotifyMessageW(wintypes.HWND(0xFFFF), 0x0112, 0xF170, -1)
            self.input_handler.mouse_move_relative(1, 0)
            self.input_handler.mouse_move_relative(-1, 0)
            time.sleep(0.4)
            k32.SetThreadExecutionState(0x80000000)
            return

        if act == "sleep":
            self.prepare_for_power_action()
            _enable_shutdown_privilege()
            powrprof = ctypes.WinDLL("powrprof", use_last_error=True)
            powrprof.SetSuspendState.argtypes = [wintypes.BOOLEAN, wintypes.BOOLEAN, wintypes.BOOLEAN]
            powrprof.SetSuspendState.restype = wintypes.BOOLEAN
            ctypes.set_last_error(0)
            # Graceful sleep: Hibernate=0, ForceCritical=0, DisableWakeEvent=0
            ok = powrprof.SetSuspendState(0, 0, 0)
            if not ok:
                err = ctypes.get_last_error()
                print(f"[!] SetSuspendState(0, 0, 0) returned FALSE (winerr={err})", flush=True)
            return

        if act in ("restart", "shutdown"):
            self.prepare_for_power_action()
            _enable_shutdown_privilege()
            shutdown_exe = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "shutdown.exe")
            flag = "/r" if act == "restart" else "/s"
            try:
                proc = subprocess.run(
                    [shutdown_exe, flag, "/f", "/t", "0"],
                    capture_output=True,
                    text=True,
                    timeout=5,
                    creationflags=subprocess.CREATE_NO_WINDOW,
                )
                if proc.returncode == 0:
                    return
            except Exception:
                pass
            # Direct Win32 ExitWindowsEx fallback (EWX_REBOOT=0x2 | EWX_POWEROFF=0x8 | EWX_FORCEIFHUNG=0x10)
            user32 = ctypes.WinDLL("user32", use_last_error=True)
            user32.ExitWindowsEx.argtypes = [wintypes.UINT, wintypes.DWORD]
            user32.ExitWindowsEx.restype = wintypes.BOOL
            ewx_flag = (0x00000002 if act == "restart" else 0x00000008) | 0x00000010
            user32.ExitWindowsEx(ewx_flag, 0)

    def build_pc_telemetry_payload(self) -> dict:
        """Returns live PC hostname, battery/power status, volume, brightness, and physical MACs."""
        has_battery = False
        battery_pct = None
        ac_online = True
        is_charging = False
        if sys.platform == "win32":
            try:
                class _SPS(ctypes.Structure):
                    _fields_ = [
                        ("ACLineStatus", ctypes.c_byte),
                        ("BatteryFlag", ctypes.c_byte),
                        ("BatteryLifePercent", ctypes.c_ubyte),
                        ("SystemStatusFlag", ctypes.c_byte),
                        ("BatteryLifeTime", wintypes.DWORD),
                        ("BatteryFullLifeTime", wintypes.DWORD),
                    ]
                sps = _SPS()
                if ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(sps)):
                    ac_online = (sps.ACLineStatus == 1)
                    flag = sps.BatteryFlag & 0xFF
                    has_battery = not (flag & 128) and (sps.BatteryLifePercent <= 100)
                    if has_battery:
                        battery_pct = int(sps.BatteryLifePercent)
                        is_charging = bool(flag & 8) or (ac_online and battery_pct < 100)
            except Exception:
                pass

        vol_info = audio_streamer.get_system_volume()
        return {
            "type": "pc_telemetry",
            "hostname": socket.gethostname(),
            "has_battery": has_battery,
            "battery_pct": battery_pct,
            "ac_online": ac_online,
            "is_charging": is_charging,
            "power_source": "AC Power" if ac_online else "Battery",
            "volume": vol_info.get("volume", 100),
            "muted": vol_info.get("muted", False),
            "brightness": self.brightness_ctrl.level,
            "brightness_supported": self.brightness_ctrl.supported,
            "mac": self._mac_addresses[0] if self._mac_addresses else "",
            "macs": self._mac_addresses,
        }

    def _on_external_audio_change(self):
        """Called from AudioRelay thread when Windows output device changes externally."""
        if not self.audio_mode_enabled:
            return
        if self._loop and not self._loop.is_closed():
            try:
                asyncio.run_coroutine_threadsafe(self.broadcast_audio_status(), self._loop)
            except Exception:
                pass

    def _on_external_file_change(self):
        """Called when files in the PC shared folder change or an upload completes."""
        if not self.file_mode_enabled:
            return
        if self._loop and not self._loop.is_closed():
            try:
                try:
                    asyncio.get_running_loop()
                    asyncio.create_task(self.broadcast_file_list(force=True))
                except RuntimeError:
                    asyncio.run_coroutine_threadsafe(self.broadcast_file_list(force=True), self._loop)
            except Exception:
                pass

    def _on_pc_clipboard_copied(self, text: str):
        """Called from ClipboardWatcher thread when PC user copies new text."""
        if not self.clipboard_sync_enabled or not self.connected_clients:
            return
        if self._loop and not self._loop.is_closed():
            try:
                asyncio.run_coroutine_threadsafe(self.broadcast_clipboard_update(text), self._loop)
            except Exception:
                pass

    async def broadcast_clipboard_update(self, text: str):
        if not self.clipboard_sync_enabled or not text:
            return
        payload = json.dumps({
            "type": "clipboard_update",
            "text": text,
            "source": "pc",
            "ts": int(time.time() * 1000),
            "history": self.clipboard_watcher.get_history(),
        })
        for ws in list(self.connected_clients):
            try:
                await ws.send(payload)
            except Exception:
                pass

    async def broadcast_clipboard_history(self):
        if not self.clipboard_sync_enabled:
            return
        payload = json.dumps({
            "type": "clipboard_history",
            "items": self.clipboard_watcher.get_history(),
        })
        for ws in list(self.connected_clients | self.panel_clients):
            try:
                await ws.send(payload)
            except Exception:
                pass

    def _sync_clipboard_watcher_state(self):
        if self.clipboard_sync_enabled and len(self.connected_clients) > 0:
            self.clipboard_watcher.start()
        else:
            self.clipboard_watcher.stop()

    def build_feature_state_payload(self) -> dict:
        return {
            "type": "feature_state",
            "screen_on": bool(self.screen_mode_enabled),
            "audio_on": bool(self.audio_mode_enabled and self.audio_relay.running),
            "file_on": bool(self.file_mode_enabled and self.file_server.running),
            "clipboard_on": bool(self.clipboard_sync_enabled),
            "shared_dir": str(file_transfer.get_shared_dir()),
            "screen_sessions": len(self.screen_sessions),
            "monitor": self.current_monitor,
        }

    def build_driver_status_payload(self, notice: str = "", triggered_by: str = "") -> dict:
        st = driver_manager.detect_driver_status(deep_audio_probe=self.audio_mode_enabled)
        return {
            "type": "driver_status",
            **st,
            "notice": notice,
            "triggered_by": triggered_by,
        }

    async def broadcast_feature_state(self):
        payload = json.dumps(self.build_feature_state_payload())
        for ws in list(self.connected_clients | self.panel_clients):
            try:
                await ws.send(payload)
            except Exception:
                pass

    async def broadcast_driver_status(self, notice: str = "", triggered_by: str = ""):
        payload = json.dumps(self.build_driver_status_payload(notice=notice, triggered_by=triggered_by))
        for ws in list(self.connected_clients | self.panel_clients):
            try:
                await ws.send(payload)
            except Exception:
                pass

    def build_audio_status_payload(self, deep_probe: bool = None) -> dict:
        if deep_probe is None:
            deep_probe = self.audio_mode_enabled
        if not deep_probe:
            drv = driver_manager.detect_driver_status(deep_audio_probe=False)
            return {
                "type": "audio_status",
                "dormant": True,
                "default_device": "",
                "is_virtual_default": False,
                "virtual_available": drv.get("virtual_audio_installed", False),
                "devices": [],
                "relay": {
                    "running": False,
                    "port": AUDIO_PORT,
                    "mode": getattr(self.audio_relay, "mode", "auto"),
                    "device": "Dormant",
                    "is_virtual": False,
                    "clients": 0,
                },
            }
        info = audio_streamer.get_audio_devices_info()
        st = self.audio_relay.get_status()
        return {
            "type": "audio_status",
            "dormant": False,
            "default_device": info.get("default_device", ""),
            "is_virtual_default": info.get("is_virtual_default", False),
            "virtual_available": info.get("virtual_available", False),
            "devices": info.get("devices", []),
            "relay": st,
        }

    async def broadcast_audio_status(self):
        if not self.audio_mode_enabled:
            return
        payload = json.dumps(self.build_audio_status_payload(deep_probe=True))
        for ws in list(self.audio_clients | self.panel_clients):
            try:
                await ws.send(payload)
            except Exception:
                pass

    async def enable_audio_mode(self, websocket=None, source: str = "pc") -> bool:
        self.audio_mode_enabled = True
        if websocket is not None:
            self.audio_clients.add(websocket)
        started = await asyncio.to_thread(self.audio_relay.start)
        await asyncio.to_thread(ensure_audio_adb_reverse, True)
        await self.broadcast_feature_state()
        await self.broadcast_audio_status()
        drv = driver_manager.detect_driver_status(deep_audio_probe=True)
        if not drv.get("virtual_audio_installed"):
            note = "Audio Sharing active (Speaker Mirror). Install VB-CABLE Virtual Speaker in PC setup for private Phone-Only mode."
            await self.broadcast_driver_status(notice=note, triggered_by=source)
        return started

    async def disable_audio_mode(self, reason: str = "stopped"):
        was_enabled = self.audio_mode_enabled or self.audio_relay.running
        self.audio_mode_enabled = False
        self.audio_clients.clear()
        if self.audio_relay.running:
            await asyncio.to_thread(self.audio_relay.stop)
        await asyncio.to_thread(ensure_audio_adb_reverse, False)
        if was_enabled:
            await self.broadcast_feature_state()

    async def enable_screen_mode(self, websocket=None, monitor_index: int = None, source: str = "pc"):
        self.screen_mode_enabled = True
        self.monitor_mode_enabled = True
        if monitor_index is not None:
            self.current_monitor = int(monitor_index)
        await self.broadcast_feature_state()
        if self.current_monitor > 0:
            drv = driver_manager.detect_driver_status(deep_audio_probe=False)
            if not drv.get("vdd_installed"):
                self.prompt_terminal_driver_setup(["vdd"], triggered_by=f"{source}_display2")
                await self.broadcast_driver_status(
                    notice="Display 2 requires Virtual Display Driver. Confirm [Y] in PC terminal or mirror Display 1.",
                    triggered_by=source,
                )

    async def disable_screen_mode(self, reason: str = "monitor_mode_disabled"):
        had_sessions = len(self.screen_sessions) > 0
        was_enabled = self.screen_mode_enabled or self.monitor_mode_enabled or had_sessions
        self.stop_all_screen_sessions()
        self.screen_mode_enabled = False
        self.monitor_mode_enabled = False
        if was_enabled:
            try:
                vdd = screen_streamer.check_virtual_display_status()
                if vdd.get("enabled"):
                    screen_streamer.switch_display_mode("internal")
            except Exception:
                pass
            await self.broadcast_feature_state()

    def build_file_list_payload(self) -> dict:
        shared_dir, files = file_transfer.list_shared_files()
        return {
            "type": "file_list",
            "running": bool(self.file_server.running),
            "port": FILE_PORT,
            "shared_dir": str(shared_dir),
            "files": files,
        }

    async def broadcast_file_list(self, force: bool = False):
        if not self.file_mode_enabled:
            return
        shared_dir, files = await asyncio.to_thread(file_transfer.list_shared_files)
        sig = (str(shared_dir), file_transfer.folder_signature(files))
        if not force and sig == self._last_file_sig:
            return
        self._last_file_sig = sig
        payload = json.dumps({
            "type": "file_list",
            "running": bool(self.file_server.running),
            "port": FILE_PORT,
            "shared_dir": str(shared_dir),
            "files": files,
        })
        for ws in list(self.file_clients | self.panel_clients):
            try:
                await ws.send(payload)
            except Exception:
                pass

    async def _watch_shared_folder_loop(self):
        try:
            while self.file_mode_enabled:
                await asyncio.sleep(1.5)
                if not self.file_mode_enabled:
                    break
                await self.broadcast_file_list(force=False)
        except asyncio.CancelledError:
            pass

    async def enable_file_mode(self, websocket=None, source: str = "pc") -> bool:
        self.file_mode_enabled = True
        if websocket is not None:
            self.file_clients.add(websocket)
        started = await self.file_server.start()
        await asyncio.to_thread(ensure_file_adb_reverse, True)
        if self._file_watch_task is None or self._file_watch_task.done():
            self._file_watch_task = asyncio.create_task(self._watch_shared_folder_loop())
        await self.broadcast_feature_state()
        await self.broadcast_file_list(force=True)
        return started

    async def disable_file_mode(self, reason: str = "stopped"):
        was_enabled = self.file_mode_enabled or self.file_server.running
        self.file_mode_enabled = False
        self._last_file_sig = None
        self.file_clients.clear()
        if self._file_watch_task is not None and not self._file_watch_task.done():
            self._file_watch_task.cancel()
            self._file_watch_task = None
        if self.file_server.running:
            await self.file_server.stop()
        await asyncio.to_thread(ensure_file_adb_reverse, False)
        if was_enabled:
            await self.broadcast_feature_state()

    def prompt_terminal_driver_setup(self, targets: list, triggered_by: str = "user"):
        drv = driver_manager.detect_driver_status(deep_audio_probe=False)
        missing = [k for k in (targets or drv.get("missing", [])) if k in drv.get("missing", [])]
        if not missing:
            return drv
        self.pending_setup_targets = missing
        self.awaiting_setup_confirm = True
        print("\n" + "=" * 66, flush=True)
        print(f" [OPTIONAL DRIVERS NEEDED] (Requested by: {triggered_by})", flush=True)
        print(driver_manager.format_driver_checklist(drv), flush=True)
        print("=" * 66, flush=True)
        print(" Download & install missing required drivers now? [Y/n]: ", end="", flush=True)
        return drv

    def play_test_chime(self):
        audio_streamer.play_test_chime_async()

    async def set_stream_config(self, fps: int = None, quality: int = None, scale: float = None, monitor: int = None):
        """Dynamically updates stream settings on PC and pushes live sync to connected mobile clients."""
        if fps is not None:
            self.current_fps = max(10, min(144, int(fps)))
        if quality is not None:
            self.current_quality = max(20, min(100, int(quality)))
        if scale is not None:
            self.current_scale = max(0.4, min(1.0, float(scale)))
        if monitor is not None:
            self.current_monitor = int(monitor)

        # Update all active streaming sessions
        for ws, session in list(self.screen_sessions.items()):
            session.update_settings(fps=self.current_fps, quality=self.current_quality, scale=self.current_scale, monitor_index=self.current_monitor)
            try:
                await ws.send(json.dumps({
                    "type": "stream_config",
                    "fps": self.current_fps,
                    "quality": self.current_quality,
                    "scale": self.current_scale,
                    "monitor": self.current_monitor,
                }))
            except Exception:
                pass

    def get_or_create_gamepad(self, silent_if_missing: bool = False):
        if self.gamepad is None:
            if not driver_manager._has_vigembus_fast():
                if not silent_if_missing:
                    self.prompt_terminal_driver_setup(["vigembus"], triggered_by="gamepad")
                return None
            try:
                self.gamepad = vg.VX360Gamepad()
                self.gamepad.reset()
                self.gamepad.update()
                print("[+] Emulated Xbox 360 controller initialized via ViGEmBus", flush=True)
            except Exception as e:
                if not silent_if_missing:
                    print(f"[!] Warning: Could not initialize ViGEmBus Xbox controller: {e}", flush=True)
                self.gamepad = None
        return self.gamepad

    def release_gamepad(self):
        if self.gamepad is not None:
            try:
                self.gamepad.reset()
                self.gamepad.update()
            except Exception:
                pass

    def stop_all_screen_sessions(self):
        for ws, sess in list(self.screen_sessions.items()):
            try:
                sess.stop()
            except Exception:
                pass
            try:
                asyncio.create_task(ws.send(json.dumps({
                    "type": "screen_stop_ack",
                    "reason": "monitor_mode_disabled"
                })))
            except Exception:
                pass
        self.screen_sessions.clear()

    def handle_gamepad_update(self, data):
        pad = self.get_or_create_gamepad()
        if pad is None:
            return

        # Joystick inputs: lx, ly, rx, ry in range [-1.0, 1.0]
        lx = float(data.get("lx", 0.0))
        ly = float(data.get("ly", 0.0))
        rx = float(data.get("rx", 0.0))
        ry = float(data.get("ry", 0.0))

        # Clamp and scale to [-32768, 32767]
        def clamp_scale(val):
            val = max(-1.0, min(1.0, val))
            return int(val * 32767)

        pad.left_joystick(x_value=clamp_scale(lx), y_value=clamp_scale(ly))
        pad.right_joystick(x_value=clamp_scale(rx), y_value=clamp_scale(ry))

        # Triggers: lt, rt in range [0.0, 1.0] -> [0, 255]
        lt = int(max(0.0, min(1.0, float(data.get("lt", 0.0)))) * 255)
        rt = int(max(0.0, min(1.0, float(data.get("rt", 0.0)))) * 255)
        pad.left_trigger(value=lt)
        pad.right_trigger(value=rt)

        # Buttons bitmask: press button if any alias name is sent
        pressed_buttons = set(data.get("buttons", []))
        for flag, aliases in BUTTON_FLAG_TO_NAMES.items():
            if not pressed_buttons.isdisjoint(aliases):
                pad.press_button(button=flag)
            else:
                pad.release_button(button=flag)

        pad.update()

    async def handle_client(self, websocket):
        client_address = websocket.remote_address
        client_ip = client_address[0]
        req_path = getattr(getattr(websocket, "request", None), "path", None) or getattr(websocket, "path", "/")
        is_panel = (req_path == "/panel")
        conn_mode = "PC Control Panel" if is_panel else ("USB Cable (ADB Reverse)" if client_ip == "127.0.0.1" else "Wi-Fi / LAN")

        if is_panel:
            self.panel_clients.add(websocket)
        else:
            # --- IP-based deduplication: close any stale phone connection from same IP ---
            existing = self._client_by_ip.get(client_ip)
            if existing is not None and existing is not websocket:
                try:
                    await existing.close()
                except Exception:
                    pass
                self.connected_clients.discard(existing)
                print(f"\n[>>>] Phone Reconnected ({conn_mode}): {client_ip}:{client_address[1]}", flush=True)
            else:
                print(f"\n[>>>] Phone Connected ({conn_mode}): {client_ip}:{client_address[1]}", flush=True)

            self._client_by_ip[client_ip] = websocket
            self.connected_clients.add(websocket)
            self._sync_clipboard_watcher_state()
            self.get_or_create_gamepad(silent_if_missing=True)

        # Send welcome/handshake ack + lightweight telemetry, dormant feature state, and fast driver status
        await websocket.send(json.dumps({
            "type": "handshake_ack",
            "server": "KernalLink",
            "status": "ready"
        }))
        await websocket.send(json.dumps(self.build_feature_state_payload()))
        await websocket.send(json.dumps(self.build_driver_status_payload()))
        if not is_panel:
            await websocket.send(json.dumps(self.build_pc_telemetry_payload()))

        msg_type = "unknown"
        try:
            async for raw_message in websocket:
                try:
                    data = json.loads(raw_message)
                    msg_type = data.get("type")
                    self._packet_count += 1

                    if msg_type == "mouse_move":
                        dx = float(data.get("dx", 0.0))
                        dy = float(data.get("dy", 0.0))
                        self.input_handler.mouse_move_relative(dx, dy)

                    elif msg_type == "mouse_click":
                        btn = data.get("button", "left")
                        act = data.get("action", "click")
                        print(f"[*] Mouse click: button={btn}, action={act}", flush=True)
                        if act == "click":
                            self.input_handler.mouse_click(btn)
                        elif act == "down":
                            self.input_handler.mouse_down(btn)
                        elif act == "up":
                            self.input_handler.mouse_up(btn)

                    elif msg_type == "mouse_scroll":
                        dy = int(data.get("dy", 0))
                        self.input_handler.mouse_scroll(dy)

                    elif msg_type == "zoom":
                        direction = data.get("direction", "in")
                        amount = int(data.get("amount", 120))
                        print(f"[*] Zoom: {direction} (amt={amount})", flush=True)
                        self.input_handler.mouse_zoom(direction, amount)

                    elif msg_type == "key":
                        k = data.get("key", "")
                        act = data.get("action", "press")
                        print(f"[*] Keyboard key: {k} ({act})", flush=True)
                        self.input_handler.key_event(k, action=act)

                    elif msg_type == "text":
                        txt = data.get("text", "")
                        print(f"[*] Keyboard text: '{txt}'", flush=True)
                        self.input_handler.send_text(txt)

                    elif msg_type == "gamepad":
                        self.handle_gamepad_update(data)

                    elif msg_type == "media":
                        act = data.get("action", "")
                        print(f"[*] Media action: {act}", flush=True)
                        self.input_handler.trigger_media(act)

                    elif msg_type == "combo":
                        keys = data.get("keys", [])
                        print(f"[*] Keyboard combo: {keys}", flush=True)
                        self.input_handler.key_combo(keys)

                    elif msg_type == "ping":
                        t = data.get("t", 0)
                        await websocket.send(json.dumps({"type": "pong", "t": t}))
                        if not is_panel:
                            await websocket.send(json.dumps(self.build_pc_telemetry_payload()))

                    elif msg_type == "get_pc_telemetry":
                        await websocket.send(json.dumps(self.build_pc_telemetry_payload()))

                    elif msg_type == "set_system_volume":
                        vol_val = data.get("volume")
                        mute_val = data.get("mute")
                        audio_streamer.set_system_volume(
                            percent=int(vol_val) if vol_val is not None else None,
                            mute=bool(mute_val) if mute_val is not None else None,
                        )
                        await websocket.send(json.dumps(self.build_pc_telemetry_payload()))

                    elif msg_type == "set_brightness":
                        bri_val = data.get("brightness")
                        if bri_val is not None:
                            self.brightness_ctrl.set_level(int(bri_val))
                        await websocket.send(json.dumps(self.build_pc_telemetry_payload()))

                    elif msg_type == "power_action":
                        act = str(data.get("action", "")).lower().strip()
                        print(f"[*] Power action requested: {act}", flush=True)
                        try:
                            await websocket.send(json.dumps({
                                "type": "power_action_ack",
                                "action": act,
                                "status": "ok",
                            }))
                        except Exception:
                            pass
                        if act in ("sleep", "restart", "shutdown"):
                            # Give the phone ~150ms to receive ack & switch UI before OS suspends/restarts
                            def _delayed_exec(action_name=act):
                                time.sleep(0.16)
                                self.execute_power_action(action_name)

                            threading.Thread(target=_delayed_exec, daemon=True).start()
                        elif act in ("lock", "wake", "display_off"):
                            threading.Thread(target=self.execute_power_action, args=(act,), daemon=True).start()

                    # --- DUAL MONITOR & SPACEDESK ENGINE (STRICT ON-DEMAND GATED) ---
                    elif msg_type == "monitor_mode_control":
                        action = str(data.get("action", "")).lower()
                        if action in ("start", "on", "enable"):
                            mon = data.get("monitor")
                            await self.enable_screen_mode(websocket, monitor_index=mon, source="panel" if is_panel else "mobile")
                            monitors = screen_streamer.get_all_monitors()
                            sd_status = screen_streamer.get_spacedesk_status()
                            vdd_status = screen_streamer.check_virtual_display_status()
                            await websocket.send(json.dumps({
                                "type": "screen_meta",
                                "monitors": monitors,
                                "spacedesk": sd_status,
                                "vdd": vdd_status,
                            }))
                        elif action in ("stop", "off", "disable"):
                            await self.disable_screen_mode(reason="control_stop")

                    elif msg_type == "get_monitors":
                        if not self.screen_mode_enabled and not (is_panel and data.get("force")):
                            continue
                        monitors = screen_streamer.get_all_monitors()
                        sd_status = screen_streamer.get_spacedesk_status()
                        vdd_status = screen_streamer.check_virtual_display_status()
                        await websocket.send(json.dumps({
                            "type": "screen_meta",
                            "monitors": monitors,
                            "spacedesk": sd_status,
                            "vdd": vdd_status
                        }))

                    elif msg_type == "screen_start":
                        mon_idx = int(data.get("monitor", 0))

                        # Terminate any existing session on this websocket first
                        if websocket in self.screen_sessions:
                            self.screen_sessions[websocket].stop()
                            del self.screen_sessions[websocket]

                        quality = int(data.get("quality", self.current_quality))
                        fps = int(data.get("fps", self.current_fps))
                        scale = float(data.get("scale", self.current_scale))
                        self.current_fps = fps
                        self.current_quality = quality
                        self.current_scale = scale
                        self.current_monitor = mon_idx
                        self.screen_mode_enabled = True
                        self.monitor_mode_enabled = True

                        # If secondary display requested, check optional Virtual Display Driver
                        if mon_idx > 0:
                            drv = driver_manager.detect_driver_status(deep_audio_probe=False)
                            if not drv.get("vdd_installed"):
                                self.prompt_terminal_driver_setup(["vdd"], triggered_by="mobile_display2")
                                await websocket.send(json.dumps(self.build_driver_status_payload(
                                    notice="Virtual Display Driver not installed for Display 2. Confirm [Y] in PC terminal or select Display 1 Mirror.",
                                    triggered_by="screen_start",
                                )))
                            else:
                                screen_streamer.switch_display_mode("extend")

                        await self.broadcast_feature_state()
                        session = screen_streamer.ScreenStreamSession(
                            websocket=websocket,
                            monitor_index=mon_idx,
                            quality=quality,
                            fps=fps,
                            scale=scale,
                        )
                        self.screen_sessions[websocket] = session
                        session.start()

                    elif msg_type == "screen_stop":
                        if websocket in self.screen_sessions:
                            self.screen_sessions[websocket].stop()
                            del self.screen_sessions[websocket]
                        if len(self.screen_sessions) == 0:
                            await self.disable_screen_mode(reason="screen_stop")

                    elif msg_type == "screen_touch":
                        if not self.screen_mode_enabled:
                            continue
                        screen_streamer.handle_screen_touch(data)

                    elif msg_type == "display_switch":
                        mode = data.get("mode", "internal")
                        if not self.screen_mode_enabled and mode != "internal":
                            continue
                        screen_streamer.switch_display_mode(mode)
                        await asyncio.sleep(0.5)
                        if self.screen_mode_enabled:
                            monitors = screen_streamer.get_all_monitors()
                            sd_status = screen_streamer.get_spacedesk_status()
                            vdd_status = screen_streamer.check_virtual_display_status()
                            await websocket.send(json.dumps({
                                "type": "screen_meta",
                                "monitors": monitors,
                                "spacedesk": sd_status,
                                "vdd": vdd_status
                            }))

                    elif msg_type == "spacedesk_action":
                        action = data.get("action", "")
                        if action in ("start", "stop"):
                            screen_streamer.toggle_spacedesk_service(action)
                        elif action == "launch_console":
                            screen_streamer.launch_spacedesk_console()
                        elif action == "open_display_settings":
                            screen_streamer.open_display_settings()

                        await asyncio.sleep(0.8)
                        sd_status = screen_streamer.get_spacedesk_status()
                        monitors = screen_streamer.get_all_monitors()
                        vdd_status = screen_streamer.check_virtual_display_status()
                        await websocket.send(json.dumps({
                            "type": "screen_meta",
                            "monitors": monitors,
                            "spacedesk": sd_status,
                            "vdd": vdd_status
                        }))

                    elif msg_type == "vdd_action":
                        action = data.get("action", "")
                        print(f"[*] Virtual Display Driver (VDD) action requested: {action}", flush=True)
                        if action == "install":
                            self.monitor_mode_enabled = True
                            screen_streamer.install_virtual_display()
                        elif action == "uninstall":
                            self.stop_all_screen_sessions()
                            self.monitor_mode_enabled = False
                            screen_streamer.remove_virtual_display()
                        elif action == "enable":
                            self.monitor_mode_enabled = True
                            screen_streamer.toggle_virtual_display_device(True)
                        elif action == "disable":
                            self.stop_all_screen_sessions()
                            self.monitor_mode_enabled = False
                            screen_streamer.toggle_virtual_display_device(False)

                        await asyncio.sleep(1.0)
                        monitors = screen_streamer.get_all_monitors()
                        sd_status = screen_streamer.get_spacedesk_status()
                        vdd_status = screen_streamer.check_virtual_display_status()
                        await websocket.send(json.dumps({
                            "type": "screen_meta",
                            "monitors": monitors,
                            "spacedesk": sd_status,
                            "vdd": vdd_status
                        }))

                    # --- AUDIO RELAY & VIRTUAL SPEAKER ENGINE (STRICT ON-DEMAND GATED) ---
                    elif msg_type == "get_audio_status":
                        if self.audio_mode_enabled:
                            self.audio_clients.add(websocket)
                            await websocket.send(json.dumps(self.build_audio_status_payload(deep_probe=True)))
                        elif is_panel and data.get("force"):
                            await websocket.send(json.dumps(self.build_audio_status_payload(deep_probe=True)))

                    elif msg_type == "switch_audio_device":
                        if not self.audio_mode_enabled:
                            continue
                        target = data.get("target", "virtual")
                        if target == "virtual" and not driver_manager._has_virtual_audio_registry_fast():
                            self.prompt_terminal_driver_setup(["virtual_audio"], triggered_by="mobile_virtual_speaker")
                            await self.broadcast_driver_status(
                                notice="Virtual Speaker (VB-CABLE) not installed. Confirm [Y] in PC terminal to install.",
                                triggered_by="switch_audio_device",
                            )
                        else:
                            print(f"[*] Switching Windows sound output device to: {target}", flush=True)
                            audio_streamer.set_windows_playback_device(target)
                            await asyncio.sleep(0.2)
                        await self.broadcast_audio_status()

                    elif msg_type == "audio_relay_control":
                        action = str(data.get("action", "")).lower()
                        if action == "start":
                            await self.enable_audio_mode(websocket, source="panel" if is_panel else "mobile")
                        elif action == "stop":
                            await self.disable_audio_mode(reason="control_stop")
                        elif action == "toggle":
                            if self.audio_mode_enabled and self.audio_relay.running:
                                await self.disable_audio_mode(reason="control_toggle")
                            else:
                                await self.enable_audio_mode(websocket, source="panel" if is_panel else "mobile")
                        elif action == "set_mode" and self.audio_mode_enabled:
                            self.audio_relay.set_mode(str(data.get("mode", "auto")))
                            await self.broadcast_audio_status()
                        elif action == "test_chime" and self.audio_mode_enabled:
                            self.play_test_chime()
                            await self.broadcast_audio_status()
                        elif action == "open_win_flyout" and self.audio_mode_enabled:
                            audio_streamer.open_windows_audio_flyout()
                        elif action in ("vol_up", "vol_down", "mute"):
                            self.input_handler.trigger_media(action)

                    elif msg_type == "request_driver_setup":
                        req_targets = data.get("targets") or None
                        st = self.prompt_terminal_driver_setup(req_targets, triggered_by="panel" if is_panel else "mobile")
                        if not st.get("missing"):
                            await websocket.send(json.dumps(self.build_driver_status_payload(
                                notice="All optional drivers are already installed.",
                                triggered_by="request_driver_setup",
                            )))
                        else:
                            await websocket.send(json.dumps(self.build_driver_status_payload(
                                notice="PC terminal prompt open — press [Y] in the PC terminal to download & install missing drivers.",
                                triggered_by="request_driver_setup",
                            )))

                    elif msg_type == "file_mode_control":
                        action = str(data.get("action", "")).lower()
                        src = "panel" if is_panel else "mobile"
                        if action in ("start", "on", "enable"):
                            await self.enable_file_mode(websocket, source=src)
                        elif action in ("stop", "off", "disable"):
                            await self.disable_file_mode(reason="control_stop")
                        elif action == "refresh":
                            self.file_clients.add(websocket)
                            if not self.file_mode_enabled:
                                await self.enable_file_mode(websocket, source=src)
                            else:
                                await self.broadcast_file_list(force=True)
                        elif action == "open_folder":
                            await asyncio.to_thread(file_transfer.open_shared_folder)
                            await websocket.send(json.dumps(self.build_file_list_payload()))
                        elif action == "set_dir":
                            new_dir = str(data.get("path", "")).strip()
                            if new_dir:
                                await asyncio.to_thread(file_transfer.set_shared_dir, new_dir)
                                self._last_file_sig = None
                                await self.broadcast_feature_state()
                                if self.file_mode_enabled:
                                    await self.broadcast_file_list(force=True)
                                else:
                                    await websocket.send(json.dumps(self.build_file_list_payload()))

                    elif msg_type == "get_shared_files":
                        src = "panel" if is_panel else "mobile"
                        self.file_clients.add(websocket)
                        if not self.file_mode_enabled:
                            await self.enable_file_mode(websocket, source=src)
                        else:
                            await websocket.send(json.dumps(self.build_file_list_payload()))

                    elif msg_type == "clipboard_update":
                        if not self.clipboard_sync_enabled:
                            continue
                        text = data.get("text")
                        if isinstance(text, str) and text:
                            ok = await asyncio.to_thread(self.clipboard_watcher.apply_remote_text, text)
                            if ok:
                                print(f"[*] Clipboard synced from Phone -> PC ({len(text)} chars)", flush=True)
                                await self.broadcast_clipboard_history()

                    elif msg_type == "clipboard_get":
                        if not self.clipboard_sync_enabled:
                            continue
                        current_text = await asyncio.to_thread(clipboard_sync.read_clipboard_text)
                        if current_text:
                            self.clipboard_watcher.record_history(current_text, source="pc")
                            await websocket.send(json.dumps({
                                "type": "clipboard_update",
                                "text": current_text,
                                "source": "pc",
                                "ts": int(time.time() * 1000),
                                "history": self.clipboard_watcher.get_history(),
                            }))

                    elif msg_type == "clipboard_history_get":
                        if not self.clipboard_sync_enabled:
                            continue
                        items = await asyncio.to_thread(self.clipboard_watcher.seed_pc_history)
                        await websocket.send(json.dumps({
                            "type": "clipboard_history",
                            "items": items,
                        }))

                    elif msg_type == "clipboard_clear_history":
                        self.clipboard_watcher.clear_history()
                        await self.broadcast_clipboard_history()

                    elif msg_type == "clipboard_sync_control":
                        action = str(data.get("action", "")).lower()
                        if action in ("start", "on", "enable"):
                            self.clipboard_sync_enabled = True
                            self._sync_clipboard_watcher_state()
                            items = await asyncio.to_thread(self.clipboard_watcher.seed_pc_history)
                            await self.broadcast_feature_state()
                            await self.broadcast_clipboard_history()
                            if items:
                                top = items[0].get("text", "")
                                if top:
                                    await websocket.send(json.dumps({
                                        "type": "clipboard_update",
                                        "text": top,
                                        "source": items[0].get("source", "pc"),
                                        "ts": items[0].get("ts", int(time.time() * 1000)),
                                        "history": items,
                                    }))
                        elif action in ("stop", "off", "disable"):
                            self.clipboard_sync_enabled = False
                            self._sync_clipboard_watcher_state()
                            await self.broadcast_feature_state()

                    elif msg_type == "get_server_status":
                        deep = bool(data.get("deep", False))
                        mon_count = len(screen_streamer.get_all_monitors()) if (self.screen_mode_enabled or deep) else 1
                        await websocket.send(json.dumps({
                            "type": "server_status",
                            "clients": len(self.connected_clients),
                            "screen_on": self.screen_mode_enabled,
                            "audio_on": self.audio_mode_enabled and self.audio_relay.running,
                            "file_on": self.file_mode_enabled and self.file_server.running,
                            "clipboard_on": self.clipboard_sync_enabled,
                            "shared_dir": str(file_transfer.get_shared_dir()),
                            "screen_streaming": len(self.screen_sessions) > 0,
                            "screen_sessions": len(self.screen_sessions),
                            "fps": self.current_fps,
                            "quality": self.current_quality,
                            "scale": self.current_scale,
                            "monitor": self.current_monitor,
                            "monitors": mon_count,
                            "audio": self.build_audio_status_payload(deep_probe=(self.audio_mode_enabled or deep)),
                            "file": self.file_server.get_status(),
                            "drivers": driver_manager.detect_driver_status(deep_audio_probe=self.audio_mode_enabled),
                        }))

                    elif msg_type == "screen_stop_all":
                        await self.disable_screen_mode(reason="screen_stop_all")
                        await websocket.send(json.dumps({
                            "type": "server_status",
                            "clients": len(self.connected_clients),
                            "screen_on": False,
                            "audio_on": self.audio_mode_enabled and self.audio_relay.running,
                            "file_on": self.file_mode_enabled and self.file_server.running,
                            "shared_dir": str(file_transfer.get_shared_dir()),
                            "screen_streaming": False,
                            "screen_sessions": 0,
                            "fps": self.current_fps,
                            "quality": self.current_quality,
                            "scale": self.current_scale,
                            "monitor": self.current_monitor,
                            "monitors": 1,
                            "audio": self.build_audio_status_payload(deep_probe=self.audio_mode_enabled),
                            "file": self.file_server.get_status(),
                            "drivers": driver_manager.detect_driver_status(deep_audio_probe=False),
                        }))

                    elif msg_type == "restart_server":
                        print("[*] Server restart requested via WebSocket. Shutting down...", flush=True)
                        os._exit(0)

                except websockets.exceptions.ConnectionClosed:
                    raise
                except Exception as ex:
                    print(f"[!] Error processing message '{msg_type}': {ex}", flush=True)

        except websockets.exceptions.ConnectionClosed:
            pass
        finally:
            if websocket in self.screen_sessions:
                try:
                    self.screen_sessions[websocket].stop()
                    del self.screen_sessions[websocket]
                except Exception:
                    pass
            self.audio_clients.discard(websocket)
            self.file_clients.discard(websocket)
            if is_panel:
                self.panel_clients.discard(websocket)
            else:
                self.connected_clients.discard(websocket)
                # Only clean up IP tracking & reset active feature streams if this websocket is not replaced by same-IP reconnect
                if self._client_by_ip.get(client_ip) is websocket:
                    del self._client_by_ip[client_ip]
                    if not self.connected_clients:
                        was_screen = self.screen_mode_enabled or self.monitor_mode_enabled
                        self.clipboard_sync_enabled = False
                        self.clipboard_watcher.stop()
                        await self.disable_screen_mode(reason="client_disconnected")
                        await self.disable_audio_mode(reason="client_disconnected")
                        await self.disable_file_mode(reason="client_disconnected")
                        self.release_gamepad()
                        if was_screen:
                            print("\n[*] Device disconnected -> Screen/Display Mode reset to OFF.", flush=True)
                        print("KernalLink> ", end="", flush=True)
                print(f"[<<<] Device Disconnected: {client_ip}:{client_address[1]}", flush=True)


def get_network_ips():
    """Detects active IPv4 addresses on this PC, prioritizing real LAN/Wi-Fi adapters over VirtualBox/VPN."""
    preferred = []
    secondary = []
    try:
        hostname = socket.gethostname()
        for ip in socket.gethostbyname_ex(hostname)[2]:
            # Ignore loopback (127.) and APIPA auto-configuration (169.254.)
            if ip.startswith("127.") or ip.startswith("169.254."):
                continue
            # Deprioritize VirtualBox host-only / virtual adapters so real Wi-Fi/hotspot IPs lead
            if ip.startswith("192.168.56.") or ip.startswith("10.2."):
                secondary.append(ip)
            else:
                preferred.append(ip)
    except Exception:
        pass

    ips = preferred + secondary
    # Ensure 127.0.0.1 is always listed for USB ADB
    ips.append("127.0.0.1")
    return list(dict.fromkeys(ips))


def get_adb_binary():
    """Finds the adb executable across system PATH and standard Android SDK locations."""
    import shutil
    adb_path = shutil.which("adb")
    if adb_path:
        return adb_path
    
    candidates = [
        Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk" / "platform-tools" / "adb.exe",
        Path("C:/platform-tools/adb.exe"),
        Path(os.environ.get("PROGRAMFILES", "")) / "Android" / "platform-tools" / "adb.exe",
        Path(os.environ.get("ProgramFiles(x86)", "")) / "Android" / "platform-tools" / "adb.exe",
        Path("C:/flutter_windows_3.41.8-stable/flutter/bin/cache/artifacts/engine/windows-x64/adb.exe"),
    ]
    for candidate in candidates:
        if candidate.exists():
            return str(candidate)
    return None


def check_and_setup_adb(include_audio_port: bool = False, include_file_port: bool = False):
    """Attempts to configure adb reverse for zero-config USB Cable connection.
    Ports 8891 (Audio) and 8892 (File Share) stay omitted until explicitly turned ON."""
    adb_bin = get_adb_binary()
    if not adb_bin:
        return False, "ADB not found"

    flags = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0
    try:
        dev_res = subprocess.run([adb_bin, "devices"], capture_output=True, text=True, timeout=6, creationflags=flags)
        lines = [line.strip() for line in dev_res.stdout.strip().splitlines() if line.strip()]
        device_lines = [l for l in lines[1:] if not l.startswith("*")]

        if any("unauthorized" in l for l in device_lines):
            return False, "unauthorized"

        connected_devices = [l.split()[0] for l in device_lines if "\tdevice" in l or " device" in l]
        if not connected_devices:
            return False, "no_device"

        # Device is connected and authorized: run reverse on control port 8889 only
        rev_res = subprocess.run([adb_bin, "reverse", f"tcp:{PORT}", f"tcp:{PORT}"], capture_output=True, text=True, timeout=6, creationflags=flags)
        if include_audio_port:
            subprocess.run([adb_bin, "reverse", f"tcp:{AUDIO_PORT}", f"tcp:{AUDIO_PORT}"], capture_output=True, text=True, timeout=6, creationflags=flags)
        if include_file_port:
            subprocess.run([adb_bin, "reverse", f"tcp:{FILE_PORT}", f"tcp:{FILE_PORT}"], capture_output=True, text=True, timeout=6, creationflags=flags)
        if rev_res.returncode == 0:
            return True, connected_devices[0]
    except Exception:
        pass
    return False, "no_device"


def ensure_audio_adb_reverse(enable: bool = True):
    """Lazily configures or removes ADB reverse on port 8891 only when Audio Sharing toggles ON/OFF."""
    adb_bin = get_adb_binary()
    if not adb_bin:
        return False
    flags = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0
    try:
        args = (
            [adb_bin, "reverse", f"tcp:{AUDIO_PORT}", f"tcp:{AUDIO_PORT}"]
            if enable
            else [adb_bin, "reverse", "--remove", f"tcp:{AUDIO_PORT}"]
        )
        res = subprocess.run(args, capture_output=True, text=True, timeout=4, creationflags=flags)
        return res.returncode == 0
    except Exception:
        return False


def ensure_file_adb_reverse(enable: bool = True):
    """Lazily configures or removes ADB reverse on port 8892 only when File Share toggles ON/OFF."""
    adb_bin = get_adb_binary()
    if not adb_bin:
        return False
    flags = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0
    try:
        args = (
            [adb_bin, "reverse", f"tcp:{FILE_PORT}", f"tcp:{FILE_PORT}"]
            if enable
            else [adb_bin, "reverse", "--remove", f"tcp:{FILE_PORT}"]
        )
        res = subprocess.run(args, capture_output=True, text=True, timeout=4, creationflags=flags)
        return res.returncode == 0
    except Exception:
        return False


async def run_udp_discovery_beacon(ips):
    """
    Broadcasts UDP discovery packets on port 8890 every 1.5s so mobile apps on Wi-Fi
    can discover this PC automatically without typing IP addresses.
    Also responds immediately to mobile app scan probes.
    """
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setblocking(False)

    try:
        sock.bind(("0.0.0.0", 8890))
    except Exception:
        pass

    loop = asyncio.get_running_loop()

    # Responder for on-demand scan pings from the mobile app
    async def probe_listener():
        while True:
            try:
                data, addr = await loop.sock_recvfrom(sock, 1024)
                text = data.decode("utf-8", errors="ignore")
                if "find_kernallink" in text or "find_touch_pc" in text or "scan" in text.lower():
                    lan_ips = [ip for ip in get_network_ips() if not ip.startswith("127.")]
                    resp = json.dumps({
                        "service": "kernallink_server",
                        "hostname": socket.gethostname(),
                        "port": PORT,
                        "ips": lan_ips,
                    }).encode("utf-8")
                    sock.sendto(resp, addr)
            except Exception:
                await asyncio.sleep(0.5)

    asyncio.create_task(probe_listener())

    # Periodic broadcast beacon
    while True:
        try:
            lan_ips = [ip for ip in get_network_ips() if not ip.startswith("127.")]
            payload = json.dumps({
                "service": "kernallink_server",
                "hostname": socket.gethostname(),
                "port": PORT,
                "ips": lan_ips,
            }).encode("utf-8")
            # Global broadcast
            try:
                sock.sendto(payload, ("255.255.255.255", 8890))
            except Exception:
                pass
            # Specific subnet broadcasts (e.g. 192.168.1.255) for routers that drop 255.255.255.255
            for ip in lan_ips:
                parts = ip.split(".")
                if len(parts) == 4:
                    subnet_bcast = f"{parts[0]}.{parts[1]}.{parts[2]}.255"
                    try:
                        sock.sendto(payload, (subnet_bcast, 8890))
                    except Exception:
                        pass
        except Exception:
            pass
        await asyncio.sleep(1.2)


def force_stop_all():
    """Terminates all running instances of KernalLink and frees ports 8889 and 8890."""
    print("[*] Terminating all KernalLink server processes and freeing network ports...", flush=True)
    try:
        subprocess.run(["taskkill", "/f", "/im", "KernalLink.exe"], capture_output=True)
        subprocess.run(["taskkill", "/f", "/im", "TouchPCServer.exe"], capture_output=True)
        subprocess.run(["taskkill", "/f", "/im", "TouchPCServer_Console.exe"], capture_output=True)
        subprocess.run(["taskkill", "/f", "/im", "TouchPC_Console.exe"], capture_output=True)
        for port in ("8889", "8890", "8891", "8892"):
            res = subprocess.run(f"netstat -aon | findstr :{port}", shell=True, capture_output=True, text=True)
            for l in res.stdout.splitlines():
                parts = l.strip().split()
                if len(parts) >= 5 and parts[-1].isdigit():
                    pid = parts[-1]
                    if pid != str(os.getpid()):
                        subprocess.run(["taskkill", "/f", "/pid", pid], capture_output=True)
        print("[OK] All processes terminated and ports 8889 / 8890 released.", flush=True)
    except Exception as e:
        print(f"[!] Error during force stop: {e}", flush=True)


def launch_gui_panel():
    """Spawns the KernalLink Visual Control Panel GUI as an independent window."""
    try:
        if getattr(sys, "frozen", False):
            subprocess.Popen([sys.executable, "--panel"], cwd=str(Path(sys.executable).parent))
        else:
            panel_script = server_dir / "pc_console.py"
            subprocess.Popen([sys.executable, str(panel_script)], cwd=str(server_dir))
        print("[+] Launched KernalLink Visual Control Panel GUI.", flush=True)
    except Exception as e:
        print(f"[!] Could not launch GUI Control Panel: {e}", flush=True)


def print_console_menu():
    print("\n" + "=" * 66, flush=True)
    print("                 KERNALLINK COMMAND CONSOLE", flush=True)
    print("=" * 66, flush=True)
    print(" SERVER & DISPLAY CONTROLS:", flush=True)
    print("  [0] Stop Server            -> Gracefully shut down KernalLink", flush=True)
    print("  [1] Force Stop Server      -> Terminate all instances & release ports", flush=True)
    print("  [2] Enable Screen Mode     -> Arm External Monitor / Screen Stream Mode", flush=True)
    print("  [3] Uninstall Driver       -> Remove Virtual Display Driver from PC", flush=True)
    print("  [4] Display Settings       -> Open Windows Display Properties", flush=True)
    print("  [setup] Install Drivers    -> One-[Y] auto download & install optional drivers", flush=True)
    print("\n AUDIO STREAM & VIRTUAL SPEAKER CONTROLS (PHONE + LAPTOP):", flush=True)
    print("  [5] Start Audio Stream     -> Start PC -> Phone audio relay (Port 8891)", flush=True)
    print("  [6] Stop Audio Stream      -> Stop PC -> Phone audio relay", flush=True)
    print("  [7] Virtual Speaker Mode   -> Switch output to KernalLink Virtual Speaker", flush=True)
    print("  [8] System Speaker Mode    -> Switch output to Laptop Realtek Speakers", flush=True)
    print("  [9] Win Output Switcher    -> Open Windows Audio Flyout (Win+Ctrl+V)", flush=True)
    print("  [10] Stop Screen Stream    -> Stop active phone screen/display stream", flush=True)
    print("  [files] / [folder]         -> Enable File Share & open PC Shared Folder", flush=True)
    print("  [g] Open PC Panel GUI      -> Launch KernalLink Visual Control Panel", flush=True)
    print("  [vs] / [spk] / [audio]     -> Quick audio switch or status details", flush=True)
    print("\n LIVE DISPLAY & STREAM CONTROLS (Syncs to Mobile App):", flush=True)
    print("  [60] / [90] / [120] / [144] -> Switch Refresh Rate (Hz / FPS)", flush=True)
    print("  [q 60] / [q 80] / [q 90]   -> Change Stream Quality (Balanced/Ultra/Retina)", flush=True)
    print("  [mon 1] / [mon 2]          -> Switch Target Monitor (Display 1 / 2)", flush=True)
    print("  [extend] / [mirror]        -> Switch Windows Display Projection (Win + P)", flush=True)
    print("  [s] Status                 -> Show Live Stream & Device Settings", flush=True)
    print("  [h] Help                   -> Re-display this command list", flush=True)
    print("=" * 66, flush=True)
    print("KernalLink> ", end="", flush=True)


async def _run_interactive_driver_install(server, loop, targets=None):
    if server._setup_running:
        print("\n[*] Driver installer already running...\n", flush=True)
        return
    server._setup_running = True
    try:
        st = driver_manager.detect_driver_status(deep_audio_probe=False)
        missing = [k for k in (targets or st.get("missing", [])) if k in st.get("missing", [])]
        if not missing:
            print("\n[OK] All optional drivers (Virtual Display, Virtual Speaker, ViGEmBus) are already installed!\n", flush=True)
            await server.broadcast_driver_status(notice="All optional drivers ready.", triggered_by="terminal")
            return

        print("\n" + "=" * 66, flush=True)
        print("           KERNALLINK ONE-CLICK OPTIONAL DRIVER SETUP", flush=True)
        print("=" * 66, flush=True)
        print(driver_manager.format_driver_checklist(st), flush=True)
        print("\n Download & install missing required drivers now? [Y/n]: ", end="", flush=True)
        ans = (await loop.run_in_executor(None, sys.stdin.readline)).strip().lower()
        if ans not in ("y", "yes"):
            print("[*] Skipped optional driver install. Core features remain active.\n", flush=True)
            return

        print("\n[*] Starting automated download & installation...", flush=True)
        res = await asyncio.to_thread(driver_manager.install_drivers_bundle, missing, lambda m: print(m, flush=True))
        if res.get("installed"):
            server.get_or_create_gamepad(silent_if_missing=True)

        if res.get("reboot_required"):
            print("\n" + "!" * 66, flush=True)
            print("  [IMPORTANT] WINDOWS RESTART REQUIRED!", flush=True)
            print("  New kernel drivers (Virtual Audio / Display) need a PC reboot", flush=True)
            print("  before Windows can activate them.", flush=True)
            print("!" * 66, flush=True)
            await server.broadcast_driver_status(
                notice="Drivers installed! RESTART YOUR PC to activate the new drivers.",
                triggered_by="terminal_setup",
            )
            print(" Restart Windows PC now? [y/N]: ", end="", flush=True)
            rb = (await loop.run_in_executor(None, sys.stdin.readline)).strip().lower()
            if rb in ("y", "yes"):
                print("[*] Scheduling Windows restart in 5 seconds...", flush=True)
                subprocess.run(["shutdown", "/r", "/t", "5"], creationflags=subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0)
        else:
            print(f"\n[OK] {res.get('message', 'Drivers ready!')}\n", flush=True)
            await server.broadcast_driver_status(notice="Optional drivers installed and ready!", triggered_by="terminal_setup")
    finally:
        server._setup_running = False
        server.awaiting_setup_confirm = False
        server.pending_setup_targets = []


async def run_interactive_console(server):
    """Interactive command-line control loop for managing the server, display drivers, and modes."""
    loop = asyncio.get_running_loop()
    await asyncio.sleep(0.6)
    print_console_menu()

    while True:
        try:
            line = await loop.run_in_executor(None, sys.stdin.readline)
            if not line:
                await asyncio.sleep(1.0)
                continue

            cmd = line.strip().lower()
            if not cmd:
                if server.awaiting_setup_confirm:
                    server.awaiting_setup_confirm = False
                    server.pending_setup_targets = []
                print("KernalLink> ", end="", flush=True)
                continue

            if server.awaiting_setup_confirm and cmd in ("y", "yes", "n", "no"):
                targets = list(server.pending_setup_targets)
                server.awaiting_setup_confirm = False
                server.pending_setup_targets = []
                if cmd in ("y", "yes"):
                    server._setup_running = True
                    try:
                        print("\n[*] Starting automated download & installation...", flush=True)
                        res = await asyncio.to_thread(
                            driver_manager.install_drivers_bundle,
                            targets or None,
                            lambda m: print(m, flush=True),
                        )
                        server.get_or_create_gamepad(silent_if_missing=True)
                        if res.get("reboot_required"):
                            print("\n" + "!" * 66, flush=True)
                            print("  [IMPORTANT] WINDOWS RESTART REQUIRED!", flush=True)
                            print("  Restart your PC to activate newly installed kernel drivers.", flush=True)
                            print("!" * 66, flush=True)
                            await server.broadcast_driver_status(
                                notice="Drivers installed! RESTART YOUR PC to activate the new drivers.",
                                triggered_by="terminal_setup",
                            )
                            print(" Restart Windows PC now? [y/N]: ", end="", flush=True)
                            rb = (await loop.run_in_executor(None, sys.stdin.readline)).strip().lower()
                            if rb in ("y", "yes"):
                                subprocess.run(["shutdown", "/r", "/t", "5"], creationflags=subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0)
                        else:
                            print(f"\n[OK] {res.get('message', 'Drivers ready!')}\n", flush=True)
                            await server.broadcast_driver_status(notice="Optional drivers installed and ready!", triggered_by="terminal_setup")
                    finally:
                        server._setup_running = False
                else:
                    print("[*] Optional driver install skipped.\n", flush=True)
                print("KernalLink> ", end="", flush=True)
                continue

            if cmd in ("setup", "install", "drivers"):
                await _run_interactive_driver_install(server, loop)
                print("KernalLink> ", end="", flush=True)
                continue

            if cmd == "0":
                print("\n[*] Stopping KernalLink Server...", flush=True)
                await server.disable_screen_mode(reason="server_stop")
                await server.disable_audio_mode(reason="server_stop")
                await server.disable_file_mode(reason="server_stop")
                server.release_gamepad()
                print("[OK] KernalLink server stopped. Goodbye!\n", flush=True)
                os._exit(0)

            elif cmd == "1":
                print("\n[!] Force stopping KernalLink...", flush=True)
                await server.disable_screen_mode(reason="force_stop")
                await server.disable_audio_mode(reason="force_stop")
                await server.disable_file_mode(reason="force_stop")
                server.release_gamepad()
                force_stop_all()
                os._exit(0)

            elif cmd == "2":
                await server.enable_screen_mode(source="pc")
                print("\n[OK] Screen / Monitor Mode ON! Mobile External Monitor synced.\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd == "3":
                print("\n[*] Uninstalling Virtual Display Driver from PC...", flush=True)
                await server.disable_screen_mode(reason="uninstall_vdd")
                screen_streamer.remove_virtual_display()
                await server.broadcast_driver_status(notice="Virtual Display Driver removed.", triggered_by="pc")
                print("[OK] Virtual Display Driver completely uninstalled & PC monitor restored to primary display.\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd == "4":
                print("\n[*] Opening Windows Display Settings...", flush=True)
                screen_streamer.open_display_settings()
                print("KernalLink> ", end="", flush=True)

            # --- AUDIO STREAMING & OUTPUT CONTROLS ---
            elif cmd in ("5", "a start", "audio start", "start audio"):
                ok = await server.enable_audio_mode(source="pc")
                print(f"\n[{'OK' if ok else '!'}] Audio Stream {'STARTED (Port 8891)' if ok else 'could not start (check PyAudioWPatch)'}.\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("6", "a stop", "audio stop", "stop audio"):
                await server.disable_audio_mode(reason="pc_stop")
                print("\n[OK] Audio Stream STOPPED.\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("7", "vs", "audio vs", "audio virtual", "phone audio"):
                if not server.audio_mode_enabled:
                    await server.enable_audio_mode(source="pc")
                audio_streamer.set_windows_playback_device("virtual")
                await asyncio.sleep(0.2)
                await server.broadcast_audio_status()
                print("\n[OK] Windows Default Audio -> KernalLink Virtual Speaker (Phone Only).\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("8", "spk", "audio spk", "audio laptop", "laptop audio", "pc audio"):
                if not server.audio_mode_enabled:
                    await server.enable_audio_mode(source="pc")
                audio_streamer.set_windows_playback_device("speakers")
                await asyncio.sleep(0.2)
                await server.broadcast_audio_status()
                print("\n[OK] Windows Default Audio -> System / Laptop Speakers (Mirror).\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("9", "win audio", "flyout"):
                audio_streamer.open_windows_audio_flyout()
                print("\n[*] Triggered Windows Audio Output Switcher (Win+Ctrl+V).\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("10", "stopscreen", "screen stop"):
                await server.disable_screen_mode(reason="pc_stop")
                print("\n[OK] Stopped Screen/Display Mode (both sides reset to OFF).\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("files", "folder", "share"):
                await server.enable_file_mode(source="pc")
                shared_dir, items = await asyncio.to_thread(file_transfer.list_shared_files)
                await asyncio.to_thread(file_transfer.open_shared_folder, shared_dir)
                print(f"\n[OK] File Share ON (Port {FILE_PORT}): {shared_dir}", flush=True)
                print(f"     {len(items)} item(s) currently in shared folder.", flush=True)
                for item in items[:15]:
                    mb = item["size"] / (1024 * 1024)
                    print(f"       - {item['name']} ({mb:.2f} MB)", flush=True)
                print("", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("files stop", "share stop"):
                await server.disable_file_mode(reason="pc_stop")
                print("\n[OK] File Share STOPPED.\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("g", "gui", "panel", "ui"):
                launch_gui_panel()
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("audio", "sound"):
                info = audio_streamer.get_audio_devices_info()
                st = server.audio_relay.get_status()
                print("\n" + "=" * 66, flush=True)
                print("                 KERNALLINK AUDIO RELAY STATUS", flush=True)
                print("=" * 66, flush=True)
                print(f" Windows Default Output: {info.get('default_device', 'Unknown')}", flush=True)
                print(f" KernalLink Speaker:     {'ACTIVE (Routing to Phone Only)' if info.get('is_virtual_default') else 'STANDBY (Playing on Laptop)'}", flush=True)
                print(f" Audio Relay Server:     Port {st['port']} ({'RUNNING' if st['running'] else 'STOPPED'})", flush=True)
                print(f" Active Capture Device:  {st['device']}", flush=True)
                print(f" Connected Phone Audio:  {st['clients']} active client(s)", flush=True)
                print("=" * 66 + "\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            # --- DYNAMIC REFRESH RATE / FPS CONTROLS (LIKE MOBILE APP) ---
            elif cmd in ("120", "120hz", "hz 120", "hz120", "fps 120", "fps120"):
                await server.set_stream_config(fps=120)
                print(f"\n[+] Switched to 120 Hz / 120 FPS (Pro Zero-Latency Gaming Mode)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("90", "90hz", "hz 90", "hz90", "fps 90", "fps90"):
                await server.set_stream_config(fps=90)
                print(f"\n[+] Switched to 90 Hz / 90 FPS (Smooth Refresh Mode)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("60", "60hz", "hz 60", "hz60", "fps 60", "fps60"):
                await server.set_stream_config(fps=60)
                print(f"\n[+] Switched to 60 Hz / 60 FPS (Ultra Native Mode)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("144", "144hz", "hz 144", "hz144", "fps 144", "fps144"):
                await server.set_stream_config(fps=144)
                print(f"\n[+] Switched to 144 Hz / 144 FPS (Maximum Refresh Rate)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("30", "30hz", "hz 30", "hz30", "fps 30", "fps30"):
                await server.set_stream_config(fps=30)
                print(f"\n[+] Switched to 30 Hz / 30 FPS (Power Saver Mode)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            # Custom FPS: e.g. "hz 75" or "fps 75"
            elif cmd.startswith("hz ") or cmd.startswith("fps "):
                try:
                    val = int(cmd.split()[-1])
                    await server.set_stream_config(fps=val)
                    print(f"\n[+] Switched to {val} Hz / {val} FPS!\n", flush=True)
                except ValueError:
                    print(f"[!] Invalid frequency: '{cmd}'. Example: hz 120", flush=True)
                print("KernalLink> ", end="", flush=True)

            # --- QUALITY CONTROLS ---
            elif cmd in ("q 80", "q80", "ultra", "80%"):
                await server.set_stream_config(quality=80)
                print(f"\n[+] Stream Quality switched to Q80 (Ultra Native)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("q 90", "q90", "retina", "90%"):
                await server.set_stream_config(quality=90)
                print(f"\n[+] Stream Quality switched to Q90 (Crisp Text & Retina)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("q 100", "q100", "lossless", "100%"):
                await server.set_stream_config(quality=100)
                print(f"\n[+] Stream Quality switched to Q100 (Uncompressed Lossless)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("q 60", "q60", "balanced", "60%"):
                await server.set_stream_config(quality=60)
                print(f"\n[+] Stream Quality switched to Q60 (Balanced Bandwidth)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd.startswith("q ") or (cmd.startswith("q") and cmd[1:].isdigit()):
                try:
                    val = int(cmd.replace("q", "").strip())
                    await server.set_stream_config(quality=val)
                    print(f"\n[+] Stream Quality switched to Q{val}!\n", flush=True)
                except ValueError:
                    print(f"[!] Invalid quality: '{cmd}'. Example: q 85", flush=True)
                print("KernalLink> ", end="", flush=True)

            # --- TARGET MONITOR SELECTION ---
            elif cmd in ("mon 1", "mon1", "display 1", "screen 1"):
                await server.set_stream_config(monitor=0)
                print(f"\n[+] Streaming target switched to Display 1 (Main PC Screen)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("mon 2", "mon2", "display 2", "screen 2"):
                server.monitor_mode_enabled = True
                if not screen_streamer.is_driver_installed():
                    screen_streamer.install_virtual_display()
                else:
                    screen_streamer.switch_display_mode("extend")
                await server.set_stream_config(monitor=1)
                print(f"\n[+] Streaming target switched to Display 2 (Virtual Extended Screen)!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            # --- WINDOWS PROJECTION MODES ---
            elif cmd in ("extend", "ext"):
                server.monitor_mode_enabled = True
                screen_streamer.switch_display_mode("extend")
                print(f"\n[*] Windows Projection: Extended Desktop active!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("mirror", "duplicate", "clone"):
                screen_streamer.switch_display_mode("clone")
                print(f"\n[*] Windows Projection: Duplicate (Mirror) active!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("internal", "pc"):
                screen_streamer.switch_display_mode("internal")
                print(f"\n[*] Windows Projection: PC screen only active!\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            # --- LIVE STATUS CARD ---
            elif cmd in ("s", "status", "info"):
                monitors = screen_streamer.get_all_monitors()
                curr_mon = server.current_monitor
                mon_name = monitors[curr_mon]["name"] if 0 <= curr_mon < len(monitors) else f"Display {curr_mon + 1}"
                vdd_status = screen_streamer.check_virtual_display_status()
                vdd_str = "ACTIVE (1600x720 Extended)" if vdd_status.get("enabled") else "INACTIVE / STANDBY"

                print("\n" + "=" * 66, flush=True)
                print("                 KERNALLINK LIVE STATUS & SETTINGS", flush=True)
                print("=" * 66, flush=True)
                print(f" Target Stream:    {mon_name}", flush=True)
                print(f" Refresh Rate:     {server.current_fps} Hz / {server.current_fps} FPS", flush=True)
                print(f" Stream Quality:   Q{server.current_quality} (Scale: {server.current_scale}x)", flush=True)
                print(f" Connected Phone:  {len(server.connected_clients)} active connection(s)", flush=True)
                print(f" Virtual Display:  {vdd_str}", flush=True)
                print(f" Total Monitors:   {len(monitors)} monitor(s) detected", flush=True)
                print("=" * 66 + "\n", flush=True)
                print("KernalLink> ", end="", flush=True)

            elif cmd in ("h", "?", "help", "menu"):
                print_console_menu()

            else:
                print(f"[!] Unknown option '{cmd}'. Type 'h' for menu.", flush=True)
                print("KernalLink> ", end="", flush=True)

        except (EOFError, KeyboardInterrupt):
            print("\nExiting KernalLink...", flush=True)
            server.stop_all_screen_sessions()
            if server.monitor_mode_enabled:
                server.monitor_mode_enabled = False
                screen_streamer.switch_display_mode("internal")
            server.release_gamepad()
            os._exit(0)
        except Exception:
            await asyncio.sleep(0.5)


def _start_tray_icon(server):
    """Starts a system tray icon with quick PC audio/stream controls."""
    if not HAS_PYSTRAY:
        return

    def _create_icon_image():
        img = Image.new("RGB", (64, 64), (10, 12, 20))
        d = ImageDraw.Draw(img)
        d.rectangle([8, 8, 56, 56], outline=(59, 130, 246), width=4)
        d.rectangle([20, 20, 44, 44], fill=(255, 255, 255))
        return img

    def _on_start_audio(icon, item):
        if server._loop and not server._loop.is_closed():
            asyncio.run_coroutine_threadsafe(server.enable_audio_mode(source="tray"), server._loop)

    def _on_stop_audio(icon, item):
        if server._loop and not server._loop.is_closed():
            asyncio.run_coroutine_threadsafe(server.disable_audio_mode(reason="tray_stop"), server._loop)

    def _on_start_screen(icon, item):
        if server._loop and not server._loop.is_closed():
            asyncio.run_coroutine_threadsafe(server.enable_screen_mode(source="tray"), server._loop)

    def _on_stop_screen(icon, item):
        if server._loop and not server._loop.is_closed():
            asyncio.run_coroutine_threadsafe(server.disable_screen_mode(reason="tray_stop"), server._loop)

    def _on_open_shared_folder(icon, item):
        if server._loop and not server._loop.is_closed():
            asyncio.run_coroutine_threadsafe(server.enable_file_mode(source="tray"), server._loop)
        threading.Thread(target=file_transfer.open_shared_folder, daemon=True).start()

    def _on_stop_file_share(icon, item):
        if server._loop and not server._loop.is_closed():
            asyncio.run_coroutine_threadsafe(server.disable_file_mode(reason="tray_stop"), server._loop)

    def _on_virt(icon, item):
        if server.audio_mode_enabled:
            audio_streamer.set_windows_playback_device("virtual")
            server._on_external_audio_change()

    def _on_spk(icon, item):
        if server.audio_mode_enabled:
            audio_streamer.set_windows_playback_device("speakers")
            server._on_external_audio_change()

    def _on_win_flyout(icon, item):
        audio_streamer.open_windows_audio_flyout()

    def _on_panel(icon, item):
        launch_gui_panel()

    def _on_quit(icon, item):
        try:
            icon.stop()
        except Exception:
            pass
        server.stop_all_screen_sessions()
        server.audio_relay.stop()
        os._exit(0)

    def _on_disable_and_quit(icon, item):
        try:
            icon.stop()
        except Exception:
            pass
        service_persistence.disable_autostart()
        server.stop_all_screen_sessions()
        server.audio_relay.stop()
        os._exit(0)

    def _run():
        try:
            menu = pystray.Menu(
                pystray.MenuItem("Open KernalLink Control Panel", _on_panel, default=True),
                pystray.Menu.SEPARATOR,
                pystray.MenuItem("Enable External Monitor Mode", _on_start_screen),
                pystray.MenuItem("Disable External Monitor Mode", _on_stop_screen),
                pystray.Menu.SEPARATOR,
                pystray.MenuItem("Open Shared Folder (Enable File Share)", _on_open_shared_folder),
                pystray.MenuItem("Stop File Share Server", _on_stop_file_share),
                pystray.Menu.SEPARATOR,
                pystray.MenuItem("Start Audio Stream (Port 8891)", _on_start_audio),
                pystray.MenuItem("Stop Audio Stream", _on_stop_audio),
                pystray.Menu.SEPARATOR,
                pystray.MenuItem("Output: KernalLink Virtual Speaker", _on_virt),
                pystray.MenuItem("Output: System Laptop Speakers", _on_spk),
                pystray.MenuItem("Open Win Audio Switcher (Win+Ctrl+V)", _on_win_flyout),
                pystray.Menu.SEPARATOR,
                pystray.MenuItem("Stop Server (Auto-Starts on Reboot)", _on_quit),
                pystray.MenuItem("Stop & Disable Auto-Start", _on_disable_and_quit),
            )
            icon = pystray.Icon("KernalLink", _create_icon_image(), "KernalLink PC Server", menu)
            icon.run()
        except Exception:
            pass

    threading.Thread(target=_run, daemon=True).start()


async def main():
    import logging
    # Suppress verbose websockets protocol tracebacks from empty health-check probes
    logging.getLogger("websockets.server").setLevel(logging.CRITICAL)

    # Register Windows startup persistence unless explicitly opted out
    if "--disable-autostart" in sys.argv:
        service_persistence.disable_autostart()
    elif "--no-autostart" not in sys.argv:
        service_persistence.enable_autostart()

    server = TouchServer()
    server._loop = asyncio.get_running_loop()
    ips = get_network_ips()
    adb_ok, adb_info = check_and_setup_adb()

    print("=" * 66, flush=True)
    print("                 KERNALLINK MASTER SERVER (Windows)", flush=True)
    print("=" * 66, flush=True)
    print(f"Status: Listening on port {PORT} (TCP), {AUDIO_PORT} (Audio), {FILE_PORT} (Files on-demand), 8890 (UDP Discovery)", flush=True)
    print("\n--- AVAILABLE CONNECTION ADDRESSES ---", flush=True)

    for ip in ips:
        if ip == "127.0.0.1":
            print(f" -> USB Cable (ADB Reverse): 127.0.0.1:{PORT}   [0.5ms Zero-Latency]", flush=True)
        elif ip.startswith("192.168.42."):
            print(f" -> USB Tethering:          {ip}:{PORT}   [DETECTED]", flush=True)
        else:
            print(f" -> Wi-Fi / LAN Network:     {ip}:{PORT}", flush=True)

    if adb_ok:
        print(f"\n[OK] USB Phone Detected ({adb_info})! ADB Reverse ACTIVE (Port {PORT})!", flush=True)
        print(f"     --> On your mobile app, select: USB Cable (127.0.0.1:{PORT})", flush=True)
    elif adb_info == "unauthorized":
        print("\n[!] USB Phone detected, but status is UNAUTHORIZED!", flush=True)
        print("    --> Unlock phone screen now and tap 'ALLOW USB DEBUGGING'!", flush=True)
    else:
        print("\n[*] USB Cable Tip: Enable USB Debugging in phone Developer Options", flush=True)
        print("    for instant zero-latency (<1ms) connection without Wi-Fi router.", flush=True)

    print("=" * 66, flush=True)
    # Strict On-Demand Isolation: zero PortAudio/display probes on startup
    drv = driver_manager.detect_driver_status(deep_audio_probe=False)
    print("[+] Screen, Audio & File Share Modes: OFF (DORMANT — zero streams until turned ON from Phone or PC)", flush=True)
    print(f"    -> Shared Folder Ready: {file_transfer.get_shared_dir()}", flush=True)
    print(f"    -> Core Control Ready: Mouse, Keyboard, Media, Volume, Brightness, Power, Display 1", flush=True)
    if drv.get("missing"):
        print(f"    -> Optional Drivers Missing: {', '.join(drv['missing'])} (type 'setup' to install in 1 step)", flush=True)
    else:
        print("    -> Optional Drivers Ready: Display 2 (VDD), Virtual Speaker, Xbox ViGEmBus", flush=True)
    if drv.get("reboot_pending"):
        print("    [!] Note: Windows Restart Pending to finish activating installed driver(s).", flush=True)
    print("Ready and waiting for mobile app connection...\n", flush=True)

    # Start Windows system tray quick controls
    _start_tray_icon(server)

    # Start UDP discovery beacon in background
    asyncio.create_task(run_udp_discovery_beacon(ips))

    # Stateful ADB Watchdog: monitors USB connection changes in background thread (port 8889 only unless audio ON)
    last_adb_state = adb_ok
    async def adb_watchdog():
        nonlocal last_adb_state
        while True:
            try:
                ok, info = await asyncio.to_thread(
                    check_and_setup_adb,
                    server.audio_mode_enabled,
                    server.file_mode_enabled,
                )
                if ok and not last_adb_state:
                    print(f"\n[OK] USB Phone Plugged In ({info})! ADB Reverse ACTIVE (Port {PORT})!", flush=True)
                    print(f"     --> Connect mobile app via: 127.0.0.1:{PORT}\n", flush=True)
                    last_adb_state = True
                elif not ok and last_adb_state:
                    print("\n[*] USB Phone disconnected from ADB Reverse.\n", flush=True)
                    last_adb_state = False
            except Exception:
                pass
            await asyncio.sleep(2.5)

    asyncio.create_task(adb_watchdog())

    # Start Interactive Console (skipped in silent background service mode)
    if not IS_BACKGROUND_MODE and sys.stdin is not None:
        asyncio.create_task(run_interactive_console(server))

    try:
        async with websockets.serve(server.handle_client, "0.0.0.0", PORT, ping_interval=None):
            await asyncio.Future()  # Run forever
    except OSError as e:
        if "10048" in str(e) or "already in use" in str(e).lower():
            if IS_BACKGROUND_MODE or sys.stdin is None:
                print(f"[*] Port {PORT} is already active — KernalLink background service is running.", flush=True)
                sys.exit(0)
            print("\n" + "=" * 66, flush=True)
            print(f"[!] PORT {PORT} IS ALREADY IN USE!", flush=True)
            print("    KernalLink is ALREADY RUNNING in the background on this PC.", flush=True)
            print("    Check your Windows system tray near the clock for the icon.", flush=True)
            print("=" * 66, flush=True)
            print("\nOptions:", flush=True)
            print("  [1] Force kill old instance and restart fresh now", flush=True)
            print("  [Enter] Keep background instance running and close this window\n", flush=True)
            try:
                choice = input("Enter choice (1 or Enter): ").strip()
                if choice == "1":
                    import subprocess
                    print("[*] Terminating stale processes on ports 8889 / 8890 / 8891 / 8892...", flush=True)
                    subprocess.run('taskkill /f /im KernalLink.exe >nul 2>&1', shell=True)
                    subprocess.run('powershell -Command "Get-NetTCPConnection -LocalPort 8889,8890,8891,8892 -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }"', shell=True)
                    time.sleep(1.2)
                    print("[OK] Restarting server...\n", flush=True)
                    asyncio.run(main())
                    return
            except Exception:
                pass
            print("[*] Exiting. The background server is still active and listening.", flush=True)
            time.sleep(1.5)
            sys.exit(0)
        else:
            raise e


if __name__ == "__main__":
    if "--panel" in sys.argv or "--gui" in sys.argv:
        import pc_console
        pc_console.main()
        sys.exit(0)
    if "--install-autostart" in sys.argv:
        ok, info = service_persistence.enable_autostart()
        print(f"[{'OK' if ok else 'ERR'}] Auto-start: {info}", flush=True)
        sys.exit(0 if ok else 1)
    if "--disable-autostart" in sys.argv:
        ok, info = service_persistence.disable_autostart()
        print(f"[{'OK' if ok else 'ERR'}] Auto-start disabled: {info}", flush=True)
        sys.exit(0 if ok else 1)
    if "--daemon" in sys.argv and not IS_BACKGROUND_MODE:
        service_persistence.enable_autostart()
        launched = service_persistence.launch_detached_server()
        sys.exit(0 if launched else 1)
    if "--setup" in sys.argv:
        st = driver_manager.detect_driver_status(deep_audio_probe=False)
        print("=" * 66, flush=True)
        print("           KERNALLINK ONE-CLICK OPTIONAL DRIVER SETUP", flush=True)
        print("=" * 66, flush=True)
        print(driver_manager.format_driver_checklist(st), flush=True)
        missing = st.get("missing", [])
        if missing:
            ans = input("\n Download & install missing required drivers now? [Y/n]: ").strip().lower()
            if ans in ("y", "yes"):
                res = driver_manager.install_drivers_bundle(missing, lambda m: print(m, flush=True))
                print(f"\n[{'!' if res.get('reboot_required') else 'OK'}] {res.get('message')}", flush=True)
        else:
            print("\n[OK] All optional drivers are already installed!", flush=True)
        sys.exit(0)
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        print("\nServer terminated by user.", flush=True)
    except Exception as e:
        import traceback
        print("\n" + "=" * 66, flush=True)
        print(f"[ERROR] Server stopped with error: {e}", flush=True)
        traceback.print_exc()
        print("=" * 66, flush=True)
        if not IS_BACKGROUND_MODE and sys.stdin is not None:
            print("\nPress Enter to exit...", flush=True)
            try:
                input()
            except Exception:
                time.sleep(5)

