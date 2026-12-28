"""
KernalLink High-Throughput Two-Way File Transfer & Shared Folder Engine.
Supports unlimited-size ("heavy") files via chunked binary TCP streaming on port 8892
with constant memory usage (~256 KB buffer), atomic .klpart writes, path-traversal
protection, and live directory change detection.
"""

import asyncio
import json
import os
import re
import socket
import subprocess
import sys
import uuid
from pathlib import Path
from typing import Callable, Optional

FILE_PORT = 8892
CHUNK_SIZE = 256 * 1024  # 256 KB streaming chunks
MAX_HEADER_BYTES = 16384

STATE_DIR = Path(os.environ.get("LOCALAPPDATA") or (Path.home() / "AppData" / "Local")) / "KernalLink"
CONFIG_FILE = STATE_DIR / "file_share_config.json"

_ILLEGAL_WIN_CHARS = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
_IGNORED_NAMES = {"desktop.ini", "thumbs.db", ".ds_store"}


def get_default_shared_dir() -> Path:
    docs = Path.home() / "Documents"
    base = docs if docs.exists() else Path.home()
    return base / "KernalLink Shared"


def get_shared_dir() -> Path:
    """Returns the configured PC Shared Folder, creating it if needed."""
    target: Optional[Path] = None
    try:
        if CONFIG_FILE.exists():
            data = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
            raw = str(data.get("shared_dir", "")).strip()
            if raw:
                target = Path(raw).expanduser()
    except Exception:
        target = None

    if target is None:
        target = get_default_shared_dir()

    try:
        target.mkdir(parents=True, exist_ok=True)
    except OSError:
        target = get_default_shared_dir()
        target.mkdir(parents=True, exist_ok=True)
    return target


def set_shared_dir(new_dir: str) -> Path:
    """Updates and persists the PC Shared Folder path cleanly."""
    p = Path(new_dir).expanduser().resolve()
    p.mkdir(parents=True, exist_ok=True)
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    CONFIG_FILE.write_text(json.dumps({"shared_dir": str(p)}, indent=2), encoding="utf-8")
    return p


def open_shared_folder(shared_dir: Path = None) -> Path:
    """Opens the PC Shared Folder in Windows File Explorer."""
    folder = shared_dir or get_shared_dir()
    folder.mkdir(parents=True, exist_ok=True)
    if sys.platform == "win32":
        try:
            os.startfile(str(folder))
        except Exception:
            subprocess.Popen(["explorer", str(folder)])
    return folder


def sanitize_filename(raw_name: str) -> str:
    """Strips directory components & illegal characters while preserving extension."""
    name = str(raw_name or "").replace("\\", "/").split("/")[-1].strip()
    name = _ILLEGAL_WIN_CHARS.sub("_", name).strip(". ")
    if not name or name in (".", ".."):
        return "shared_file"
    # Truncate overly long names while keeping extension intact
    if len(name) > 180:
        stem, ext = os.path.splitext(name)
        name = stem[: 180 - len(ext)] + ext
    return name


def resolve_unique_dest(shared_dir: Path, filename: str) -> Path:
    """Returns a non-colliding destination path guaranteed inside shared_dir."""
    base_dir = shared_dir.resolve()
    clean = sanitize_filename(filename)
    candidate = (base_dir / clean).resolve()
    candidate.relative_to(base_dir)  # Guard containment
    if not candidate.exists():
        return candidate

    stem, ext = os.path.splitext(clean)
    idx = 1
    while True:
        alt = (base_dir / f"{stem} ({idx}){ext}").resolve()
        alt.relative_to(base_dir)
        if not alt.exists():
            return alt
        idx += 1


def resolve_existing_file(shared_dir: Path, filename: str) -> Optional[Path]:
    """Resolves an existing regular file strictly inside shared_dir (blocks traversal)."""
    if not filename or "/" in filename or "\\" in filename or filename in (".", ".."):
        return None
    base_dir = shared_dir.resolve()
    try:
        candidate = (base_dir / filename).resolve()
        candidate.relative_to(base_dir)
    except Exception:
        return None
    if candidate.is_file() and not candidate.name.endswith(".klpart"):
        return candidate
    return None


def list_shared_files(shared_dir: Path = None) -> tuple:
    """Lists regular files inside the shared folder, sorted newest-first."""
    folder = shared_dir or get_shared_dir()
    items = []
    try:
        for entry in folder.iterdir():
            name_low = entry.name.lower()
            if name_low.endswith(".klpart") or name_low in _IGNORED_NAMES:
                continue
            try:
                if not entry.is_file():
                    continue
                st = entry.stat()
                items.append({
                    "name": entry.name,
                    "size": int(st.st_size),
                    "modified_ms": int(st.st_mtime * 1000),
                })
            except OSError:
                continue
    except OSError:
        pass
    items.sort(key=lambda x: (-x["modified_ms"], x["name"].lower()))
    return folder, items


def folder_signature(items: list) -> tuple:
    """Compact immutable snapshot used by watcher to detect adds/updates/deletes."""
    return tuple((it["name"], it["size"], it["modified_ms"]) for it in items)


class FileTransferServer:
    """
    Asyncio TCP streaming file server on port 8892.
    Framing:
      1) Client sends 1 UTF-8 JSON line terminated by '\n'.
      2) Server sends 1 UTF-8 JSON line terminated by '\n' ("ready"/"ok"/"error").
      3) Raw byte stream follows for up to exact 'size' bytes (or EOF when size < 0).
    """

    def __init__(
        self,
        port: int = FILE_PORT,
        shared_dir_provider: Callable[[], Path] = get_shared_dir,
        on_files_changed: Optional[Callable[[], None]] = None,
    ):
        self.port = port
        self._get_shared_dir = shared_dir_provider
        self.on_files_changed = on_files_changed
        self._server: Optional[asyncio.AbstractServer] = None
        self.running = False
        self.active_transfers: dict = {}

    async def start(self) -> bool:
        if self.running and self._server is not None:
            return True
        try:
            self._get_shared_dir()
            self._server = await asyncio.start_server(self._handle_client, "0.0.0.0", self.port)
            self.running = True
            return True
        except Exception as e:
            print(f"[!] FileTransferServer could not bind port {self.port}: {e}", flush=True)
            self.running = False
            self._server = None
            return False

    async def stop(self):
        self.running = False
        if self._server is not None:
            try:
                self._server.close()
                await self._server.wait_closed()
            except Exception:
                pass
            self._server = None

    def get_status(self) -> dict:
        folder, items = list_shared_files(self._get_shared_dir())
        return {
            "running": self.running,
            "port": self.port,
            "shared_dir": str(folder),
            "file_count": len(items),
            "active_transfers": list(self.active_transfers.values()),
        }

    async def _send_json_line(self, writer: asyncio.StreamWriter, payload: dict):
        writer.write((json.dumps(payload) + "\n").encode("utf-8"))
        await writer.drain()

    def _notify_changed(self):
        if self.on_files_changed:
            try:
                self.on_files_changed()
            except Exception:
                pass

    async def _handle_client(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter):
        sock = writer.get_extra_info("socket")
        if sock is not None:
            try:
                sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            except Exception:
                pass

        transfer_id = uuid.uuid4().hex[:10]
        try:
            raw_line = await asyncio.wait_for(reader.readline(), timeout=15.0)
            if not raw_line or len(raw_line) > MAX_HEADER_BYTES:
                return
            req = json.loads(raw_line.decode("utf-8"))
            op = str(req.get("op", "")).lower().strip()

            if op == "upload":
                await self._handle_upload(transfer_id, req, reader, writer)
            elif op == "download":
                await self._handle_download(transfer_id, req, writer)
            else:
                await self._send_json_line(writer, {"status": "error", "error": f"Unknown op '{op}'"})
        except Exception as e:
            try:
                await self._send_json_line(writer, {"status": "error", "error": str(e)})
            except Exception:
                pass
        finally:
            self.active_transfers.pop(transfer_id, None)
            try:
                writer.close()
                await writer.wait_closed()
            except Exception:
                pass

    async def _handle_upload(
        self,
        transfer_id: str,
        req: dict,
        reader: asyncio.StreamReader,
        writer: asyncio.StreamWriter,
    ):
        shared_dir = self._get_shared_dir()
        shared_dir.mkdir(parents=True, exist_ok=True)
        final_path = resolve_unique_dest(shared_dir, str(req.get("name", "shared_file")))
        expected_size = int(req.get("size", -1))
        tmp_path = final_path.with_name(f"{final_path.name}.{transfer_id}.klpart")

        self.active_transfers[transfer_id] = {
            "id": transfer_id,
            "direction": "upload",
            "name": final_path.name,
            "bytes": 0,
            "total": expected_size,
        }

        await self._send_json_line(
            writer,
            {"status": "ready", "target_name": final_path.name, "shared_dir": str(shared_dir)},
        )

        received = 0
        completed = False
        f = await asyncio.to_thread(open, tmp_path, "wb")
        try:
            while True:
                if expected_size >= 0:
                    rem = expected_size - received
                    if rem <= 0:
                        completed = True
                        break
                    to_read = min(CHUNK_SIZE, rem)
                else:
                    to_read = CHUNK_SIZE

                chunk = await asyncio.wait_for(reader.read(to_read), timeout=60.0)
                if not chunk:
                    completed = expected_size < 0
                    break

                await asyncio.to_thread(f.write, chunk)
                received += len(chunk)
                self.active_transfers[transfer_id]["bytes"] = received
        finally:
            await asyncio.to_thread(f.close)

        if completed:
            # Re-verify non-collision right before final rename in case parallel transfer finished
            target_path = resolve_unique_dest(shared_dir, final_path.name) if final_path.exists() else final_path
            await asyncio.to_thread(os.replace, tmp_path, target_path)
            await self._send_json_line(
                writer,
                {"status": "ok", "name": target_path.name, "size": received},
            )
            self._notify_changed()
        else:
            try:
                if tmp_path.exists():
                    tmp_path.unlink()
            except OSError:
                pass
            await self._send_json_line(
                writer,
                {"status": "error", "error": "Upload interrupted before completion", "bytes": received},
            )

    async def _handle_download(
        self,
        transfer_id: str,
        req: dict,
        writer: asyncio.StreamWriter,
    ):
        shared_dir = self._get_shared_dir()
        target = resolve_existing_file(shared_dir, str(req.get("name", "")))
        if target is None:
            await self._send_json_line(writer, {"status": "error", "error": "File not found"})
            return

        total_size = int(target.stat().st_size)
        offset = max(0, min(int(req.get("offset", 0) or 0), total_size))
        self.active_transfers[transfer_id] = {
            "id": transfer_id,
            "direction": "download",
            "name": target.name,
            "bytes": offset,
            "total": total_size,
        }

        await self._send_json_line(
            writer,
            {"status": "ok", "name": target.name, "size": total_size, "offset": offset},
        )

        sent = offset
        f = await asyncio.to_thread(open, target, "rb")
        try:
            if offset > 0:
                await asyncio.to_thread(f.seek, offset)
            while self.running:
                chunk = await asyncio.to_thread(f.read, CHUNK_SIZE)
                if not chunk:
                    break
                writer.write(chunk)
                await writer.drain()
                sent += len(chunk)
                self.active_transfers[transfer_id]["bytes"] = sent
        finally:
            await asyncio.to_thread(f.close)
