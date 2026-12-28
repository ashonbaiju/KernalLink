"""
Two-Way Clipboard Sync Engine for KernalLink (Windows PC <-> Mobile Phone).
Uses lightweight Win32 GetClipboardSequenceNumber() change detection so the
Windows clipboard is never locked or polled needlessly, plus 64-bit safe ctypes
CF_UNICODETEXT read/write with loop/echo prevention.
"""

import ctypes
from ctypes import wintypes
import hashlib
import sys
import threading
import time

CF_UNICODETEXT = 13
GMEM_MOVEABLE = 0x0002
MAX_CLIPBOARD_CHARS = 512 * 1024  # 512K UTF-16 chars (~1 MB cap)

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
    """Writes Unicode text cleanly to the Windows clipboard."""
    if not _IS_WIN32 or _user32 is None or _kernel32 is None:
        return False
    if not isinstance(text, str) or len(text) == 0:
        return False

    data = encode_utf16_clipboard_bytes(text)
    for attempt in range(max(1, retries)):
        if _user32.OpenClipboard(None):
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


class ClipboardWatcher:
    """
    Watches Windows clipboard sequence changes cleanly in a background thread and
    prevents echo loops whenever remote text from the phone is written locally.
    """

    def __init__(
        self,
        on_local_copy=None,
        seq_fn=None,
        read_fn=None,
        write_fn=None,
        poll_interval: float = 0.45,
    ):
        self.on_local_copy = on_local_copy
        self._seq_fn = seq_fn or get_clipboard_sequence
        self._read_fn = read_fn or read_clipboard_text
        self._write_fn = write_fn or write_clipboard_text
        self.poll_interval = max(0.2, float(poll_interval))

        self._lock = threading.Lock()
        self._running = False
        self._thread = None
        self._stop_event = threading.Event()

        self._last_seq = -1
        self._last_emitted_hash = ""
        self._suppressed_remote_hash = ""
        self._suppressed_until = 0.0

    @property
    def running(self) -> bool:
        return self._running

    def start(self) -> bool:
        with self._lock:
            if self._running:
                return True
            self._running = True
            self._stop_event.clear()
            # Baseline sequence number on start so existing clipboard isn't spuriously re-sent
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

    def apply_remote_text(self, text: str) -> bool:
        """Writes phone-copied text to Windows clipboard and marks its hash to prevent echo."""
        if not isinstance(text, str) or len(text) == 0:
            return False
        if len(text) > MAX_CLIPBOARD_CHARS:
            text = text[:MAX_CLIPBOARD_CHARS]
        digest = _hash_text(text)
        with self._lock:
            self._suppressed_remote_hash = digest
            self._last_emitted_hash = digest
            self._suppressed_until = time.monotonic() + 2.5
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
