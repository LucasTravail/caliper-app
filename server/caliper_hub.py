"""Bluetooth link to the Caliper from this PC (bleak), shared with every app connected to /caliper (WebSocket).

The app on the PC (Windows build of the phone app) has no Bluetooth of its own: it asks this hub, which scans, connects and relays the
raw bytes of the protocol (docs/BLE_PROTOCOL.md). The messages are JSON, bytes in hexadecimal:
  hub -> app : {"t":"state","state":"idle|scanning|choosing|connecting|connected","error":str|null,"info":{...},"guided":bool,
                "candidates":[{"id","name","rssi"}]}  {"t":"measure","hex":..}  {"t":"capture","hex":..}
  app -> hub : {"t":"connect"}  {"t":"connectTo","id":..}  {"t":"disconnect"}  {"t":"write","hex":..}
"""
import asyncio
import json
from typing import Any

SERVICE = "7f3b0001-9c2e-4a52-8f1e-5b1c0a7d11e0"
MEASURE = "7f3b0002-9c2e-4a52-8f1e-5b1c0a7d11e0"
COMMAND = "7f3b0003-9c2e-4a52-8f1e-5b1c0a7d11e0"
CAPTURE = "7f3b0004-9c2e-4a52-8f1e-5b1c0a7d11e0"
INFO = {"manufacturer": "2a29", "model": "2a24", "firmware": "2a26", "hardware": "2a27"}


def _full(u: str) -> str:
    return u.lower() if len(u) > 8 else f"0000{u.lower()}-0000-1000-8000-00805f9b34fb"


class CaliperHub:
    """One Bluetooth connection, any number of listeners. [scanner] and [client_factory] can be replaced for the tests."""

    def __init__(self, scanner=None, client_factory=None):
        self._scanner = scanner or self._bleak_scan
        self._client_factory = client_factory or self._bleak_client
        self.listeners: set[Any] = set()
        self.state = "idle"
        self.error: str | None = None
        self.info: dict | None = None
        self.guided = False
        self.candidates: list[dict] = []
        self._client = None
        self._found: dict[str, Any] = {}
        self._cmd_char = None
        self._busy = asyncio.Lock()

    # ---- bleak ----
    @staticmethod
    async def _bleak_scan(timeout: float):
        from bleak import BleakScanner

        res = await BleakScanner.discover(timeout=timeout, return_adv=True)
        out = []
        for addr, (dev, adv) in res.items():
            uuids = [u.lower() for u in adv.service_uuids]
            name = adv.local_name or dev.name or ""
            if SERVICE in uuids or name.lower().startswith("caliper"):
                out.append({"id": addr, "name": name or "Caliper", "rssi": adv.rssi, "device": dev})
        return out

    @staticmethod
    def _bleak_client(device, on_disconnect):
        from bleak import BleakClient

        return BleakClient(device, disconnected_callback=on_disconnect)

    # ---- broadcast ----
    def snapshot(self) -> dict:
        return {"t": "state", "state": self.state, "error": self.error, "info": self.info, "guided": self.guided,
                "candidates": [{k: c[k] for k in ("id", "name", "rssi")} for c in self.candidates]}

    async def _emit(self, msg: dict):
        text = json.dumps(msg)
        for ws in list(self.listeners):
            try:
                await ws.send_text(text)
            except Exception:  # noqa: BLE001 - a listener that went away
                self.listeners.discard(ws)

    async def _set(self, state: str, error: str | None = None):
        self.state, self.error = state, error
        await self._emit(self.snapshot())

    # ---- commands from the apps ----
    async def handle(self, msg: dict):
        t = msg.get("t")
        if t == "connect":
            await self.connect()
        elif t == "connectTo":
            await self.connect_to(str(msg.get("id", "")))
        elif t == "disconnect":
            await self.disconnect()
        elif t == "write":
            await self.write(bytes.fromhex(str(msg.get("hex", ""))))

    async def connect(self):
        async with self._busy:
            await self._drop()
            await self._set("scanning")
            try:
                found = await self._scanner(8.0)
            except Exception as e:  # noqa: BLE001
                await self._set("idle", f"Bluetooth du PC indisponible : {e}")
                return
            if not found:
                await self._set("idle", "Caliper introuvable (allume ? a portee ? deja connecte au telephone ?)")
                return
            found.sort(key=lambda c: -(c.get("rssi") or -999))
            self._found = {c["id"]: c for c in found}
            if len(found) == 1:
                await self._connect_device(found[0])
            else:
                self.candidates = found
                await self._set("choosing")

    async def connect_to(self, cid: str):
        async with self._busy:
            c = self._found.get(cid)
            if c is None:
                await self._set("idle", "Caliper inconnu : relancez la recherche")
                return
            await self._connect_device(c)

    async def _connect_device(self, c: dict):
        await self._set("connecting")
        try:
            client = self._client_factory(c.get("device") or c["id"], self._on_disconnect)
            await client.connect()
            self._client = client
            chars = {ch.uuid.lower(): ch for s in client.services for ch in s.characteristics}
            if MEASURE not in chars or COMMAND not in chars:
                await self._drop()
                await self._set("idle", "Service Caliper incomplet (firmware trop ancien ?)")
                return
            info = {"name": c["name"]}
            for key, u in INFO.items():
                ch = chars.get(_full(u))
                if ch is not None:
                    try:
                        text = bytes(await client.read_gatt_char(ch)).decode("utf-8", "replace").strip()
                        if text:
                            info[key] = text
                    except Exception:  # noqa: BLE001
                        pass
            self.info = info
            self._cmd_char = chars[COMMAND]
            self.guided = CAPTURE in chars

            async def on_measure(_, data: bytearray):
                await self._emit({"t": "measure", "hex": bytes(data).hex()})

            async def on_capture(_, data: bytearray):
                await self._emit({"t": "capture", "hex": bytes(data).hex()})

            await client.start_notify(chars[MEASURE], on_measure)
            if self.guided:
                await client.start_notify(chars[CAPTURE], on_capture)
            self.candidates = []
            await self._set("connected")
        except Exception as e:  # noqa: BLE001
            await self._drop()
            await self._set("idle", f"Erreur Bluetooth : {e}")

    def _on_disconnect(self, _client):
        if self.state == "connected":
            asyncio.get_event_loop().create_task(self._lost())

    async def _lost(self):
        self._client = None
        self.info, self.guided, self._cmd_char = None, False, None
        await self._set("idle", "Connexion perdue")

    async def write(self, data: bytes):
        if self._client is None or self._cmd_char is None or not data:
            return
        try:
            await self._client.write_gatt_char(self._cmd_char, data, response=False)
        except Exception as e:  # noqa: BLE001
            await self._set(self.state, f"Commande refusee : {e}")

    async def disconnect(self):
        async with self._busy:
            await self._drop()
            await self._set("idle")

    async def _drop(self):
        c, self._client = self._client, None
        self.info, self.guided, self._cmd_char, self.candidates = None, False, None, []
        if c is not None:
            try:
                await c.disconnect()
            except Exception:  # noqa: BLE001
                pass
