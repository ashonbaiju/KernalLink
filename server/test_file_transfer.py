import asyncio
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SERVER_DIR = Path(__file__).parent.resolve()
sys.path.insert(0, str(SERVER_DIR))

import file_transfer  # noqa: E402
import server as srv  # noqa: E402


class _FakeWebSocket:
    def __init__(self, messages=None, ip="192.168.1.55", port=54321, path="/"):
        self.remote_address = (ip, port)
        self.path = path
        self.sent = []
        self._messages = list(messages or [])

    async def send(self, payload):
        self.sent.append(json.loads(payload) if isinstance(payload, str) else payload)

    async def close(self):
        return None

    def __aiter__(self):
        return self

    async def __anext__(self):
        if not self._messages:
            raise StopAsyncIteration
        return json.dumps(self._messages.pop(0))


class FileTransferHelperTests(unittest.TestCase):
    def test_sanitize_and_traversal_blocking(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertEqual(file_transfer.sanitize_filename("../../Windows/System32/cmd.exe"), "cmd.exe")
            self.assertEqual(file_transfer.sanitize_filename("a<b>c:d/..\\notes.txt"), "notes.txt")
            self.assertEqual(file_transfer.sanitize_filename("..\\..\\"), "shared_file")
            self.assertIsNone(file_transfer.resolve_existing_file(root, "../secret.txt"))

            sample = root / "report.pdf"
            sample.write_bytes(b"hello")
            resolved = file_transfer.resolve_existing_file(root, "report.pdf")
            self.assertEqual(resolved, sample.resolve())

    def test_unique_destination_and_listing_ignores_partials(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "video.mp4").write_bytes(b"123")
            (root / "video (1).mp4").write_bytes(b"456")
            (root / ".uploading.klpart").write_bytes(b"partial")

            next_dest = file_transfer.resolve_unique_dest(root, "video.mp4")
            self.assertEqual(next_dest.name, "video (2).mp4")

            folder, items = file_transfer.list_shared_files(root)
            self.assertEqual(folder, root)
            names = [item["name"] for item in items]
            self.assertEqual(sorted(names), ["video (1).mp4", "video.mp4"])
            self.assertNotIn(".uploading.klpart", names)
            sig1 = file_transfer.folder_signature(items)
            self.assertEqual(len(sig1), 2)


class FileTransferTcpTests(unittest.IsolatedAsyncioTestCase):
    async def test_streaming_upload_and_download_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            shared = Path(tmp)
            changed_hits = 0

            def _on_change():
                nonlocal changed_hits
                changed_hits += 1

            transfer_srv = file_transfer.FileTransferServer(
                port=0,
                shared_dir_provider=lambda: shared,
                on_files_changed=_on_change,
            )
            ok = await transfer_srv.start()
            self.assertTrue(ok)
            port = transfer_srv._server.sockets[0].getsockname()[1]

            try:
                # 1. Phone -> PC multi-chunk streaming upload (>1 MB)
                payload = (b"KERNALLINK_HEAVY_FILE_BLOCK_" * 45000)  # ~1.26 MB
                reader, writer = await asyncio.open_connection("127.0.0.1", port)
                writer.write(
                    (json.dumps({"op": "upload", "name": "heavy_backup.bin", "size": len(payload)}) + "\n").encode("utf-8")
                )
                await writer.drain()

                ready = json.loads((await reader.readline()).decode("utf-8"))
                self.assertEqual(ready["status"], "ready")
                self.assertEqual(ready["target_name"], "heavy_backup.bin")

                writer.write(payload)
                await writer.drain()

                ack = json.loads((await reader.readline()).decode("utf-8"))
                self.assertEqual(ack["status"], "ok")
                self.assertEqual(ack["size"], len(payload))
                writer.close()
                await writer.wait_closed()

                saved_file = shared / "heavy_backup.bin"
                self.assertTrue(saved_file.exists())
                self.assertEqual(saved_file.read_bytes(), payload)
                self.assertGreaterEqual(changed_hits, 1)

                # 2. PC -> Phone reverse file added locally on PC, then streamed down
                pc_doc = shared / "pc_dropped_manual.txt"
                pc_doc_bytes = b"Reverse share from Windows folder!\n" * 5000
                pc_doc.write_bytes(pc_doc_bytes)

                _, listed = file_transfer.list_shared_files(shared)
                self.assertIn("pc_dropped_manual.txt", [x["name"] for x in listed])

                d_reader, d_writer = await asyncio.open_connection("127.0.0.1", port)
                d_writer.write(
                    (json.dumps({"op": "download", "name": "pc_dropped_manual.txt", "offset": 0}) + "\n").encode("utf-8")
                )
                await d_writer.drain()

                d_hdr = json.loads((await d_reader.readline()).decode("utf-8"))
                self.assertEqual(d_hdr["status"], "ok")
                self.assertEqual(d_hdr["size"], len(pc_doc_bytes))
                received = await d_reader.readexactly(d_hdr["size"])
                self.assertEqual(received, pc_doc_bytes)
                d_writer.close()
                await d_writer.wait_closed()
            finally:
                await transfer_srv.stop()


class ServerFileShareGateTests(unittest.IsolatedAsyncioTestCase):
    def _make_server(self):
        with mock.patch("input_handler.attach_interactive_desktop"), mock.patch(
            "driver_manager._has_vigembus_fast", return_value=False
        ):
            s = srv.TouchServer()
        return s

    async def test_file_mode_is_dormant_by_default_and_cleans_up_on_disconnect(self):
        s = self._make_server()
        self.assertFalse(s.file_mode_enabled)
        self.assertFalse(s.file_server.running)

        with tempfile.TemporaryDirectory() as tmp:
            shared = Path(tmp)
            (shared / "pc_report.pdf").write_bytes(b"%PDF-1.4")
            s.file_server = file_transfer.FileTransferServer(
                port=0,
                shared_dir_provider=lambda: shared,
                on_files_changed=s._on_external_file_change,
            )

            ws = _FakeWebSocket(messages=[{"type": "get_shared_files"}])
            with mock.patch("driver_manager._has_vigembus_fast", return_value=False), mock.patch(
                "file_transfer.get_shared_dir", return_value=shared
            ), mock.patch.object(srv, "ensure_file_adb_reverse") as m_adb, mock.patch.object(
                srv.audio_streamer, "get_audio_devices_info"
            ):
                await s.handle_client(ws)

            self.assertFalse(s.file_mode_enabled)
            self.assertFalse(s.file_server.running)
            self.assertEqual(len(s.file_clients), 0)
            m_adb.assert_any_call(True)
            m_adb.assert_any_call(False)

            fs_msgs = [m for m in ws.sent if isinstance(m, dict) and m.get("type") == "feature_state"]
            self.assertTrue(any(m.get("file_on") is True for m in fs_msgs))

            file_msgs = [m for m in ws.sent if isinstance(m, dict) and m.get("type") == "file_list"]
            self.assertGreaterEqual(len(file_msgs), 1)
            self.assertEqual([f["name"] for f in file_msgs[-1]["files"]], ["pc_report.pdf"])


if __name__ == "__main__":
    unittest.main()
