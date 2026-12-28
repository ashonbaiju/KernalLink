"""
Two-Way Clipboard Sync Engine & History Manager for KernalLink (Windows PC <-> Mobile Phone).
Uses lightweight Win32 GetClipboardSequenceNumber() change detection, a hidden
HWND_MESSAGE owner window for reliable Windows 11 clipboard writes from background
processes, and optional Windows 11 Clipboard History (Win+V) seeding on activation.
"""

import base64
import ctypes
from ctypes import wintypes
import hashlib
import json
import subprocess
import sys
import threading
import time

CF_UNICODETEXT = 13
GMEM_MOVEABLE = 0x0002
MAX_CLIPBOARD_CHARS = 512 * 1024  # 512K UTF-16 chars (~1 MB cap)
MAX_HISTORY_ITEMS = 30

_IS_WIN32 = (sys.platform == "win32")

if _IS_WIN32:
    _user32 = ctypes.WinDLL("user32", use_last_error=True)
    _kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

    _user32.GetClipboardSequenceNumber.argtypes = []
    _user32.GetClipboardSequenceNumber.restype = wintypes.DWORD

    _user32.IsClipboardFormatAvailable.argtypes = [wintypes.UINT]
    _user32.IsClipboardFormatAvailable.restype = wintypes.BOOL

    _user32.OpenClipboard.argtypes = [wintypes.HWND]
    _user32.OpenClipboard.restype = wintypes.BOOL

    _user32.CloseClipboard.argtypes = []
    _user32.CloseClipboard.restype = wintypes.BOOL

    _user32.EmptyClipboard.argtypes = []
    _user32.EmptyClipboard.restype = wintypes.BOOL

    _user32.GetClipboardData.argtypes = [wintypes.UINT]
    _user32.GetClipboardData.restype = ctypes.c_void_p

    _user32.SetClipboardData.argtypes = [wintypes.UINT, ctypes.c_void_p]
    _user32.SetClipboardData.restype = ctypes.c_void_p

    _user32.CreateWindowExW.argtypes = [
        wintypes.DWORD,
        wintypes.LPCWSTR,
        wintypes.LPCWSTR,
        wintypes.DWORD,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_int,
        wintypes.HWND,
        wintypes.HMENU,
        wintypes.HINSTANCE,
        ctypes.c_void_p,
    ]
    _user32.CreateWindowExW.restype = wintypes.HWND

    _user32.DestroyWindow.argtypes = [wintypes.HWND]
    _user32.DestroyWindow.restype = wintypes.BOOL

    _kernel32.GetModuleHandleW.argtypes = [wintypes.LPCWSTR]
    _kernel32.GetModuleHandleW.restype = wintypes.HINSTANCE

    _kernel32.GlobalAlloc.argtypes = [wintypes.UINT, ctypes.c_size_t]
    _kernel32.GlobalAlloc.restype = ctypes.c_void_p

    _kernel32.GlobalLock.argtypes = [ctypes.c_void_p]
    _kernel32.GlobalLock.restype = ctypes.c_void_p

    _kernel32.GlobalUnlock.argtypes = [ctypes.c_void_p]
    _kernel32.GlobalUnlock.restype = wintypes.BOOL

    _kernel32.GlobalFree.argtypes = [ctypes.c_void_p]
    _kernel32.GlobalFree.restype = ctypes.c_void_p
else:
    _user32 = None
    _kernel32 = None


def _hash_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8", errors="replace")).hexdigest()


def encode_utf16_clipboard_bytes(text: str) -> bytes:
    """Encodes Python text into NUL-terminated UTF-16LE bytes capped safely."""
    if not isinstance(text, str):
        text = str(text)
    if len(text) > MAX_CLIPBOARD_CHARS:
        text = text[:MAX_CLIPBOARD_CHARS]
    return (text + "\x00").encode("utf-16-le")


def _create_message_hwnd():
    """Creates a lightweight HWND_MESSAGE owner window for reliable EmptyClipboard + SetClipboardData."""
    if not _IS_WIN32 or _user32 is None or _kernel32 is None:
        return None
    try:
        h_inst = _kernel32.GetModuleHandleW(None)
        hwnd_message = wintypes.HWND(-3)
        return _user32.CreateWindowExW(
            0,
            "STATIC",
            "KernalLinkClip",
            0,
            0,
            0,
            0,
            0,
            hwnd_message,
            None,
            h_inst,
            None,
        )
    except Exception:
        return None


def get_clipboard_sequence() -> int:
    if not _IS_WIN32 or _user32 is None:
        return 0
    try:
        return int(_user32.GetClipboardSequenceNumber())
    except Exception:
        return 0


def read_clipboard_text(retries: int = 4) -> str:
    """Reads current CF_UNICODETEXT string from the Windows clipboard safely."""
    if not _IS_WIN32 or _user32 is None or _kernel32 is None:
        return ""
    if not _user32.IsClipboardFormatAvailable(CF_UNICODETEXT):
        return ""

    for attempt in range(max(1, retries)):
        if _user32.OpenClipboard(None):
            try:
                if not _user32.IsClipboardFormatAvailable(CF_UNICODETEXT):
                    return ""
                handle = _user32.GetClipboardData(CF_UNICODETEXT)
                if not handle:
                    return ""
                ptr = _kernel32.GlobalLock(handle)
                if not ptr:
                    return ""
                try:
                    raw_text = ctypes.wstring_at(ptr)
                    if len(raw_text) > MAX_CLIPBOARD_CHARS:
                        raw_text = raw_text[:MAX_CLIPBOARD_CHARS]
                    return raw_text
                finally:
                    _kernel32.GlobalUnlock(handle)
            except Exception:
                return ""
            finally:
                _user32.CloseClipboard()
        if attempt + 1 < retries:
            time.sleep(0.015)
    return ""


def write_clipboard_text(text: str, retries: int = 5) -> bool:
    """Writes Unicode text cleanly to the Windows clipboard with a message-only owner HWND."""
    if not _IS_WIN32 or _user32 is None or _kernel32 is None:
        return False
    if not isinstance(text, str) or len(text) == 0:
        return False

    data = encode_utf16_clipboard_bytes(text)
    owner_hwnd = _create_message_hwnd()
    try:
        for attempt in range(max(1, retries)):
            if _user32.OpenClipboard(owner_hwnd):
                h_mem = None
                transferred = False
                try:
                    _user32.EmptyClipboard()
                    h_mem = _kernel32.GlobalAlloc(GMEM_MOVEABLE, len(data))
                    if not h_mem:
                        return False
                    ptr = _kernel32.GlobalLock(h_mem)
                    if not ptr:
                        return False
                    try:
                        ctypes.memmove(ptr, data, len(data))
                    finally:
                        _kernel32.GlobalUnlock(h_mem)

                    if _user32.SetClipboardData(CF_UNICODETEXT, h_mem):
                        transferred = True
                        return True
                    return False
                except Exception:
                    return False
                finally:
                    if h_mem and not transferred:
                        try:
                            _kernel32.GlobalFree(h_mem)
                        except Exception:
                            pass
                    _user32.CloseClipboard()
            if attempt + 1 < retries:
                time.sleep(0.018)
        return False
    finally:
        if owner_hwnd:
            try:
                _user32.DestroyWindow(owner_hwnd)
            except Exception:
                pass


def read_windows_clipboard_history(limit: int = 25) -> list:
    """
    Reads recent Windows 10/11 Clipboard History (Win+V) text items (newest first).
    Returns [] cleanly if Win+V Clipboard History is disabled or unavailable.
    """
    if not _IS_WIN32:
        return []
    max_items = max(1, min(30, int(limit)))
    ps_script = (
        "$ErrorActionPreference='SilentlyContinue';"
        "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8;"
        "Add-Type -AssemblyName System.Runtime.WindowsRuntime;"
        "$asTask=([System.WindowsRuntimeSystemExtensions].GetMethods()|Where-Object{"
        "$_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and "
        "$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'})[0];"
        "function Await($op,$type){$asTask.MakeGenericMethod($type).Invoke($null,@($op)).GetAwaiter().GetResult()};"
        "$res=Await ([Windows.ApplicationModel.DataTransfer.Clipboard,Windows.ApplicationModel.DataTransfer,ContentType=WindowsRuntime]::GetHistoryItemsAsync()) "
        "([Windows.ApplicationModel.DataTransfer.ClipboardHistoryItemsResult]);"
        "$out=@();"
        "if($res -and $res.Status -eq 'Success'){"
        f"foreach($it in ($res.Items|Select-Object -First {max_items}))"
        "{if($it.Content.Contains([Windows.ApplicationModel.DataTransfer.StandardDataFormats,Windows.ApplicationModel.DataTransfer,ContentType=WindowsRuntime]::Text)){"
        "$t=Await ($it.Content.GetTextAsync()) ([string]);if($t){$out+=$t}}}}"
        "ConvertTo-Json -InputObject $out -Compress"
    )
    encoded = base64.b64encode(ps_script.encode("utf-16-le")).decode("ascii")
    try:
        res = subprocess.run(
            ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=5,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )
        raw = (res.stdout or "").strip()
        if not raw:
            return []
        parsed = json.loads(raw)
        if isinstance(parsed, str):
            parsed = [parsed]
        if not isinstance(parsed, list):
            return []
        seen = set()
        items = []
        for entry in parsed:
            if isinstance(entry, str) and entry:
                clipped = entry[:MAX_CLIPBOARD_CHARS]
                if clipped not in seen:
                    seen.add(clipped)
                    items.append(clipped)
        return items
    except Exception:
        return []


class ClipboardWatcher:
    """
    Watches Windows clipboard sequence changes cleanly in a background thread,
    tracks shared two-way copy history, and prevents echo loops.
    """

    def __init__(
        self,
        on_local_copy=None,
        seq_fn=None,
        read_fn=None,
        write_fn=None,
        history_fn=None,
        poll_interval: float = 0.45,
        max_history: int = MAX_HISTORY_ITEMS,
    ):
        self.on_local_copy = on_local_copy
        self._seq_fn = seq_fn or get_clipboard_sequence
        self._read_fn = read_fn or read_clipboard_text
        self._write_fn = write_fn or write_clipboard_text
        self._history_fn = history_fn or read_windows_clipboard_history
        self.poll_interval = max(0.2, float(poll_interval))
        self.max_history = max(5, int(max_history))

        self._lock = threading.Lock()
        self._running = False
        self._thread = None
        self._stop_event = threading.Event()

        self._last_seq = -1
        self._last_emitted_hash = ""
        self._suppressed_remote_hash = ""
        self._suppressed_until = 0.0
        self._history = []  # newest first: [{"text": ..., "source": "pc"|"phone", "ts": int}]

    @property
    def running(self) -> bool:
        return self._running

    def start(self) -> bool:
        with self._lock:
            if self._running:
                return True
            self._running = True
            self._stop_event.clear()
            try:
                self._last_seq = self._seq_fn()
            except Exception:
                self._last_seq = 0
            self._thread = threading.Thread(
                target=self._watch_loop,
                name="KernalLinkClipboardWatcher",
                daemon=True,
            )
            self._thread.start()
            return True

    def stop(self):
        with self._lock:
            if not self._running:
                return
            self._running = False
            self._stop_event.set()
            th = self._thread
            self._thread = None
        if th is not None and th is not threading.current_thread():
            try:
                th.join(timeout=1.0)
            except Exception:
                pass

    def record_history(self, text: str, source: str = "pc", ts_ms: int = None):
        if not isinstance(text, str) or len(text) == 0:
            return
        if len(text) > MAX_CLIPBOARD_CHARS:
            text = text[:MAX_CLIPBOARD_CHARS]
        stamp = int(ts_ms if ts_ms is not None else time.time() * 1000)
        src = "phone" if source == "phone" else "pc"
        with self._lock:
            self._history = [item for item in self._history if item.get("text") != text]
            self._history.insert(0, {"text": text, "source": src, "ts": stamp})
            if len(self._history) > self.max_history:
                self._history = self._history[: self.max_history]

    def get_history(self) -> list:
        with self._lock:
            return [dict(item) for item in self._history]

    def clear_history(self):
        with self._lock:
            self._history.clear()

    def seed_pc_history(self) -> list:
        """
        Seeds recent Windows clipboard + Win+V history into the shared list (newest first)
        without triggering an immediate echo loop.
        """
        win_items = []
        try:
            win_items = list(self._history_fn(self.max_history) or [])
        except Exception:
            win_items = []
        cur_text = ""
        try:
            cur_text = self._read_fn() or ""
        except Exception:
            cur_text = ""

        # Build newest-first order with current live clipboard at index 0
        ordered = []
        if cur_text:
            ordered.append(cur_text[:MAX_CLIPBOARD_CHARS])
        for item in win_items:
            if isinstance(item, str) and item and item not in ordered:
                ordered.append(item[:MAX_CLIPBOARD_CHARS])

        now_ms = int(time.time() * 1000)
        # Insert oldest-to-newest so newest ends at index 0 cleanly
        for offset_rev, txt in enumerate(reversed(ordered[: self.max_history])):
            self.record_history(txt, source="pc", ts_ms=now_ms - (len(ordered) - offset_rev))

        if cur_text:
            with self._lock:
                self._last_emitted_hash = _hash_text(cur_text[:MAX_CLIPBOARD_CHARS])
                try:
                    self._last_seq = self._seq_fn()
                except Exception:
                    pass

        return self.get_history()

    def apply_remote_text(self, text: str) -> bool:
        """Writes phone-copied text to Windows clipboard, records history, and blocks echo."""
        if not isinstance(text, str) or len(text) == 0:
            return False
        if len(text) > MAX_CLIPBOARD_CHARS:
            text = text[:MAX_CLIPBOARD_CHARS]
        digest = _hash_text(text)
        with self._lock:
            self._suppressed_remote_hash = digest
            self._last_emitted_hash = digest
            self._suppressed_until = time.monotonic() + 2.5
        self.record_history(text, source="phone")
        ok = self._write_fn(text)
        if ok:
            with self._lock:
                try:
                    self._last_seq = self._seq_fn()
                except Exception:
                    pass
        return bool(ok)

    def poll_once(self) -> str:
        """Checks once if local clipboard sequence changed; returns newly copied text or ''."""
        seq = self._seq_fn()
        with self._lock:
            if seq == self._last_seq:
                return ""
            self._last_seq = seq

        text = self._read_fn()
        if not text:
            return ""
        if len(text) > MAX_CLIPBOARD_CHARS:
            text = text[:MAX_CLIPBOARD_CHARS]
        digest = _hash_text(text)

        now = time.monotonic()
        with self._lock:
            if digest == self._suppressed_remote_hash and now <= self._suppressed_until:
                return ""
            if digest == self._last_emitted_hash and now <= self._suppressed_until:
                return ""
            self._last_emitted_hash = digest
        self.record_history(text, source="pc")
        return text

    def _watch_loop(self):
        while not self._stop_event.is_set():
            try:
                text = self.poll_once()
                if text and self.on_local_copy:
                    self.on_local_copy(text)
            except Exception:
                pass
            self._stop_event.wait(self.poll_interval)
