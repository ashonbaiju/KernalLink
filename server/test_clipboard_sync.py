import asyncio
import json
import sys
import unittest
from pathlib import Path
from unittest import mock

SERVER_DIR = Path(__file__).parent.resolve()
sys.path.insert(0, str(SERVER_DIR))

import clipboard_sync  # noqa: E402
import server as srv  # noqa: E402


class _FakeWebSocket:
    def __init__(self, messages=None, ip="192.168.1.77", port=55555, path="/"):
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


class ClipboardHelperTests(unittest.TestCase):
    def test_utf16_encoding_and_length_cap(self):
        raw = clipboard_sync.encode_utf16_clipboard_bytes("KernalLink Sync — OK")
        self.assertTrue(raw.endswith(b"\x00\x00"))
        self.assertEqual(raw[:-2].decode("utf-16-le"), "KernalLink Sync — OK")

        oversized = "A" * (clipboard_sync.MAX_CLIPBOARD_CHARS + 500)
        capped = clipboard_sync.encode_utf16_clipboard_bytes(oversized)
        self.assertEqual(len(capped[:-2].decode("utf-16-le")), clipboard_sync.MAX_CLIPBOARD_CHARS)

    def test_watcher_loop_prevention_and_history_tracking(self):
        state = {"seq": 10, "text": "initial"}

        def fake_seq():
            return state["seq"]

        def fake_read():
            return state["text"]

        def fake_write(txt):
            state["text"] = txt
            state["seq"] += 1
            return True

        watcher = clipboard_sync.ClipboardWatcher(
            seq_fn=fake_seq,
            read_fn=fake_read,
            write_fn=fake_write,
            history_fn=lambda limit: ["win_v_older", "win_v_oldest"],
        )
        watcher._last_seq = state["seq"]

        seeded = watcher.seed_pc_history()
        self.assertEqual([x["text"] for x in seeded], ["initial", "win_v_older", "win_v_oldest"])
        self.assertEqual(watcher.poll_once(), "")

        # 1. Remote phone copy updates PC clipboard, adds to history, and does NOT echo
        self.assertTrue(watcher.apply_remote_text("phone snippet"))
        self.assertEqual(state["text"], "phone snippet")
        self.assertEqual(watcher.poll_once(), "")
        self.assertEqual(watcher.get_history()[0]["text"], "phone snippet")
        self.assertEqual(watcher.get_history()[0]["source"], "phone")

        # 2. Even if OS increments sequence briefly on the same remote text, still suppressed
        state["seq"] += 1
        self.assertEqual(watcher.poll_once(), "")

        # 3. Genuine new PC copy emits once cleanly & tops history
        state["text"] = "copied on windows"
        state["seq"] += 1
        self.assertEqual(watcher.poll_once(), "copied on windows")
        self.assertEqual(watcher.get_history()[0]["text"], "copied on windows")
        self.assertEqual(watcher.get_history()[0]["source"], "pc")
        self.assertEqual(watcher.poll_once(), "")


class ServerClipboardRelayTests(unittest.IsolatedAsyncioTestCase):
    def _make_server(self):
        with mock.patch("input_handler.attach_interactive_desktop"), mock.patch(
            "driver_manager._has_vigembus_fast", return_value=False
        ):
            return srv.TouchServer()

    async def test_server_clipboard_toggle_and_history_sharing(self):
        s = self._make_server()
        self.assertFalse(s.clipboard_sync_enabled)
        self.assertFalse(s.clipboard_watcher.running)

        written = []
        s.clipboard_watcher = clipboard_sync.ClipboardWatcher(
            on_local_copy=s._on_pc_clipboard_copied,
            seq_fn=lambda: 1,
            read_fn=lambda: "pc current text",
            write_fn=lambda txt: (written.append(txt) or True),
            history_fn=lambda limit: ["pc current text", "older pc entry"],
            poll_interval=0.25,
        )

        ws = _FakeWebSocket(
            messages=[
                {"type": "clipboard_sync_control", "action": "start"},
                {"type": "clipboard_update", "text": "hello from android"},
                {"type": "clipboard_get"},
                {"type": "clipboard_sync_control", "action": "stop"},
            ]
        )

        with mock.patch("driver_manager._has_vigembus_fast", return_value=False), mock.patch.object(
            clipboard_sync, "read_clipboard_text", return_value="pc current text"
        ):
            await s.handle_client(ws)

        self.assertEqual(written, ["hello from android"])
        hist_msgs = [m for m in ws.sent if isinstance(m, dict) and m.get("type") == "clipboard_history"]
        self.assertGreaterEqual(len(hist_msgs), 2)
        seeded_texts = [x["text"] for x in hist_msgs[0]["items"]]
        self.assertEqual(seeded_texts, ["pc current text", "older pc entry"])
        updated_texts = [x["text"] for x in hist_msgs[-1]["items"]]
        self.assertEqual(updated_texts[0], "hello from android")

        clip_replies = [m for m in ws.sent if isinstance(m, dict) and m.get("type") == "clipboard_update"]
        self.assertGreaterEqual(len(clip_replies), 1)
        self.assertFalse(s.clipboard_sync_enabled)
        self.assertFalse(s.clipboard_watcher.running)


if __name__ == "__main__":
    unittest.main()
