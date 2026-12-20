"""python -m unittest test_hub : the Bluetooth hub with a fake caliper (no radio)."""
import asyncio
import os
import unittest

os.environ["CAD_TOKENS"] = "tok"
from fastapi.testclient import TestClient  # noqa: E402

import app as appmod  # noqa: E402
import caliper_hub as ch  # noqa: E402


class Char:
    def __init__(self, uuid):
        self.uuid = uuid


class Svc:
    def __init__(self, chars):
        self.characteristics = chars


class FakeClient:
    def __init__(self, device, on_disconnect, with_capture=True):
        self.on_disconnect = on_disconnect
        chars = [Char(ch.MEASURE), Char(ch.COMMAND), Char("00002a26-0000-1000-8000-00805f9b34fb")]
        if with_capture:
            chars.append(Char(ch.CAPTURE))
        self.services = [Svc(chars)]
        self.writes, self.notify = [], {}
        self.connected = False

    async def connect(self):
        self.connected = True

    async def disconnect(self):
        self.connected = False

    async def read_gatt_char(self, c):
        return bytearray(b"1.2.3")

    async def start_notify(self, c, cb):
        self.notify[c.uuid] = cb

    async def write_gatt_char(self, c, data, response=False):
        self.writes.append((c.uuid, bytes(data), response))


class Sink:
    def __init__(self):
        self.msgs = []

    async def send_text(self, t):
        import json
        self.msgs.append(json.loads(t))


def make(n=1):
    clients = []

    async def scan(_):
        return [{"id": f"AA:0{i}", "name": f"Caliper{i}", "rssi": -60 - i, "device": f"dev{i}"} for i in range(n)]

    def factory(dev, cb):
        c = FakeClient(dev, cb)
        clients.append(c)
        return c

    return ch.CaliperHub(scan, factory), clients


class Hub(unittest.IsolatedAsyncioTestCase):
    async def test_one_caliper_connects_and_relays(self):
        hub, clients = make(1)
        sink = Sink()
        hub.listeners.add(sink)
        await hub.handle({"t": "connect"})
        states = [m["state"] for m in sink.msgs if m["t"] == "state"]
        self.assertEqual(states, ["scanning", "connecting", "connected"])
        last = sink.msgs[-1]
        self.assertTrue(last["guided"])
        self.assertEqual(last["info"], {"name": "Caliper0", "firmware": "1.2.3"})
        await clients[0].notify[ch.MEASURE](None, bytearray([1, 2, 3]))
        await clients[0].notify[ch.CAPTURE](None, bytearray([1]))
        self.assertIn({"t": "measure", "hex": "010203"}, sink.msgs)
        self.assertIn({"t": "capture", "hex": "01"}, sink.msgs)
        await hub.handle({"t": "write", "hex": "01"})
        self.assertEqual(clients[0].writes, [(ch.COMMAND, b"\x01", False)])
        await hub.handle({"t": "disconnect"})
        self.assertEqual(hub.state, "idle")
        self.assertFalse(clients[0].connected)

    async def test_several_calipers_the_user_picks_one(self):
        hub, clients = make(2)
        sink = Sink()
        hub.listeners.add(sink)
        await hub.handle({"t": "connect"})
        self.assertEqual(hub.state, "choosing")
        self.assertEqual([c["id"] for c in sink.msgs[-1]["candidates"]], ["AA:00", "AA:01"])  # the closest first
        self.assertNotIn("device", sink.msgs[-1]["candidates"][0])
        await hub.handle({"t": "connectTo", "id": "AA:01"})
        self.assertEqual(hub.state, "connected")
        self.assertEqual(sink.msgs[-1]["info"]["name"], "Caliper1")

    async def test_nothing_found_and_bluetooth_errors_are_said(self):
        async def none(_):
            return []

        hub = ch.CaliperHub(none)
        await hub.handle({"t": "connect"})
        self.assertEqual(hub.state, "idle")
        self.assertIn("introuvable", hub.error)

        async def boom(_):
            raise RuntimeError("pas de radio")

        hub = ch.CaliperHub(boom)
        await hub.handle({"t": "connect"})
        self.assertIn("pas de radio", hub.error)

    async def test_connection_lost(self):
        hub, clients = make(1)
        await hub.handle({"t": "connect"})
        clients[0].on_disconnect(clients[0])
        await asyncio.sleep(0.05)
        self.assertEqual(hub.state, "idle")
        self.assertEqual(hub.error, "Connexion perdue")


class Socket(unittest.TestCase):
    def test_websocket_needs_a_token_and_talks(self):
        c = TestClient(appmod.app)
        with self.assertRaises(Exception):
            with c.websocket_connect("/caliper?token=nope"):
                pass
        appmod.hub = make(1)[0]  # the endpoint uses the module-level hub
        with c.websocket_connect("/caliper?token=tok") as ws:
            self.assertEqual(ws.receive_json()["state"], "idle")
            ws.send_json({"t": "connect"})
            seen = []
            for _ in range(3):
                seen.append(ws.receive_json()["state"])
            self.assertEqual(seen, ["scanning", "connecting", "connected"])


if __name__ == "__main__":
    unittest.main()
