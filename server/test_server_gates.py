import asyncio
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SERVER_DIR = Path(__file__).parent.resolve()
sys.path.insert(0, str(SERVER_DIR))

import driver_manager  # noqa: E402
import service_persistence  # noqa: E402
import server as srv  # noqa: E402


class _FakeWebSocket:
    def __init__(self, messages=None, ip="192.168.1.50", port=51234, path="/"):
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


class StrictOnDemandServerTests(unittest.TestCase):
    def _make_server(self):
        with mock.patch("input_handler.attach_interactive_desktop"), mock.patch(
            "driver_manager._has_vigembus_fast", return_value=False
        ):
            s = srv.TouchServer()
        return s

    def test_defaults_strictly_dormant_and_zero_audio_probe(self):
        s = self._make_server()
        self.assertFalse(s.screen_mode_enabled)
        self.assertFalse(s.monitor_mode_enabled)
        self.assertFalse(s.audio_mode_enabled)
        self.assertFalse(s.audio_relay.running)
        self.assertEqual(len(s.screen_sessions), 0)
        self.assertEqual(len(s.audio_clients), 0)

        with mock.patch.object(
            srv.audio_streamer, "get_audio_devices_info", side_effect=AssertionError("Must not probe audio while dormant")
        ):
            payload = s.build_audio_status_payload()
        self.assertTrue(payload["dormant"])
        self.assertFalse(payload["relay"]["running"])

    def test_handshake_sends_only_lightweight_state_and_rejects_unsolicited_probes(self):
        s = self._make_server()

        async def _run():
            ws = _FakeWebSocket(
                messages=[
                    {"type": "get_audio_status"},
                    {"type": "get_monitors"},
                    {"type": "screen_touch", "action": "tap", "x": 0.5, "y": 0.5},
                ]
            )
            with mock.patch.object(
                srv.audio_streamer, "get_audio_devices_info", side_effect=AssertionError("Must not probe audio while OFF")
            ), mock.patch.object(
                srv.screen_streamer, "get_all_monitors", side_effect=AssertionError("Must not probe monitors while OFF")
            ):
                await s.handle_client(ws)
            return ws.sent

        sent = asyncio.run(_run())
        types = [m["type"] for m in sent if isinstance(m, dict)]
        self.assertEqual(types, ["handshake_ack", "feature_state", "driver_status", "pc_telemetry"])
        fs = next(m for m in sent if m["type"] == "feature_state")
        self.assertFalse(fs["screen_on"])
        self.assertFalse(fs["audio_on"])

    def test_two_way_activation_and_disconnect_reset(self):
        s = self._make_server()

        async def _run():
            ws = _FakeWebSocket(messages=[])
            s.connected_clients.add(ws)
            s._client_by_ip[ws.remote_address[0]] = ws

            with mock.patch.object(s.audio_relay, "start", return_value=True) as m_start, mock.patch.object(
                s.audio_relay, "stop"
            ) as m_stop, mock.patch.object(srv, "ensure_audio_adb_reverse") as m_adb, mock.patch.object(
                srv.audio_streamer,
                "get_audio_devices_info",
                return_value={
                    "default_device": "Speakers",
                    "is_virtual_default": False,
                    "virtual_available": False,
                    "devices": [],
                },
            ), mock.patch.object(srv.driver_manager, "detect_driver_status", return_value={
                "vdd_installed": False,
                "vdd_bundle_ready": True,
                "virtual_audio_installed": False,
                "pyaudio_available": True,
                "vigembus_installed": False,
                "reboot_pending": False,
                "missing": ["vdd", "virtual_audio", "vigembus"],
            }):
                # PC enables audio mode -> reflects True and notifies
                await s.enable_audio_mode(source="pc")
                self.assertTrue(s.audio_mode_enabled)
                m_start.assert_called_once()
                m_adb.assert_called_with(True)

                # Simulate relay running for feature_state payload
                s.audio_relay.running = True
                # Now disable cleanly -> stops relay and resets strictly to False
                await s.disable_audio_mode(reason="pc_stop")
                self.assertFalse(s.audio_mode_enabled)
                m_stop.assert_called_once()
                m_adb.assert_called_with(False)

                # Enable Screen mode -> disconnect resets strictly back to False
                await s.enable_screen_mode(source="pc")
                self.assertTrue(s.screen_mode_enabled)
                ws2 = _FakeWebSocket(messages=[{"type": "monitor_mode_control", "action": "stop"}], ip="192.168.1.51")
                with mock.patch.object(srv.screen_streamer, "check_virtual_display_status", return_value={"enabled": False}):
                    await s.handle_client(ws2)
                self.assertFalse(s.screen_mode_enabled)
                self.assertFalse(s.monitor_mode_enabled)

        asyncio.run(_run())

    def test_adb_skips_audio_port_unless_audio_active(self):
        calls = []

        def _fake_run(args, **kwargs):
            calls.append(args)
            res = mock.MagicMock()
            if "devices" in args:
                res.stdout = "List of devices attached\nABC123\tdevice\n"
                res.returncode = 0
            else:
                res.stdout = ""
                res.returncode = 0
            return res

        with mock.patch.object(srv, "get_adb_binary", return_value="adb.exe"), mock.patch.object(
            srv.subprocess, "run", side_effect=_fake_run
        ):
            ok, dev = srv.check_and_setup_adb(include_audio_port=False)
        self.assertTrue(ok)
        self.assertEqual(dev, "ABC123")
        joined = [" ".join(c) for c in calls]
        self.assertTrue(any("tcp:8889" in j for j in joined))
        self.assertFalse(any("tcp:8891" in j for j in joined))

    def test_driver_checklist_mentions_fallback_features(self):
        text = driver_manager.format_driver_checklist({
            "vdd_installed": False,
            "virtual_audio_installed": False,
            "vigembus_installed": False,
        })
        self.assertIn("Display 1 Mirror needs 0 drivers", text)
        self.assertIn("System Audio Mirror works without it", text)
        self.assertIn("Mouse/KB/Media work without it", text)

    def test_persistence_autostart_enable_and_disable_cycle(self):
        cmd = service_persistence.build_background_command(SERVER_DIR)
        argv = service_persistence.build_background_argv(SERVER_DIR)
        self.assertIn("--background", cmd)
        self.assertIn("--background", argv)

        fake_reg = {}

        class _FakeKey:
            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

        def _set_val(key, name, _res, _type, val):
            fake_reg[name] = val

        def _query_val(key, name):
            if name not in fake_reg:
                raise FileNotFoundError(name)
            return fake_reg[name], 1

        def _del_val(key, name):
            if name not in fake_reg:
                raise FileNotFoundError(name)
            del fake_reg[name]

        with tempfile.TemporaryDirectory() as td:
            td_path = Path(td)
            fake_winreg = mock.MagicMock()
            fake_winreg.HKEY_CURRENT_USER = object()
            fake_winreg.KEY_SET_VALUE = 1
            fake_winreg.KEY_READ = 2
            fake_winreg.REG_SZ = 1
            fake_winreg.CreateKeyEx.return_value = _FakeKey()
            fake_winreg.OpenKey.return_value = _FakeKey()
            fake_winreg.SetValueEx.side_effect = _set_val
            fake_winreg.QueryValueEx.side_effect = _query_val
            fake_winreg.DeleteValue.side_effect = _del_val

            with mock.patch.object(service_persistence, "winreg", fake_winreg), mock.patch.object(
                service_persistence, "STATE_DIR", td_path
            ), mock.patch.object(
                service_persistence, "FLAG_FILE", td_path / "autostart.enabled"
            ), mock.patch.object(
                service_persistence, "_startup_folder", return_value=td_path / "Startup"
            ):
                ok, registered_cmd = service_persistence.enable_autostart(cmd)
                self.assertTrue(ok)
                self.assertEqual(registered_cmd, cmd)
                self.assertTrue(service_persistence.is_autostart_enabled())
                self.assertTrue((td_path / "autostart.enabled").exists())

                ok_dis, _ = service_persistence.disable_autostart()
                self.assertTrue(ok_dis)
                self.assertFalse(service_persistence.is_autostart_enabled())
                self.assertFalse((td_path / "autostart.enabled").exists())

    def test_get_network_ips_prioritizes_real_lan_over_virtual_adapters(self):
        fake_addrs = ["192.168.56.1", "10.2.0.2", "192.168.62.60", "169.254.1.2", "127.0.0.1"]
        with mock.patch.object(srv.socket, "gethostname", return_value="PC"), mock.patch.object(
            srv.socket, "gethostbyname_ex", return_value=("PC", [], fake_addrs)
        ):
            ips = srv.get_network_ips()
        self.assertEqual(ips, ["192.168.62.60", "192.168.56.1", "10.2.0.2", "127.0.0.1"])


if __name__ == "__main__":
    unittest.main()
