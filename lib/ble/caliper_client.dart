import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../models/measurement.dart';
import 'ota.dart';
import 'caliper_protocol.dart';

enum LinkState { idle, scanning, choosing, connecting, connected, demo }

/// Who the connected caliper says it is: its Bluetooth name, plus the standard Device Information service when the
/// firmware has it (manufacturer, model, firmware version, hardware revision).
class CaliperInfo {
  const CaliperInfo(
      {required this.name,
      this.manufacturer,
      this.model,
      this.firmware,
      this.hardware});

  final String name;
  final String? manufacturer, model, firmware, hardware;
}

/// A caliper found by the scan (several can be around: the user picks one).
class CaliperCandidate {
  const CaliperCandidate(this.device, this.name, this.rssi, [String? id])
      : _id = id;

  /// The Bluetooth device (null when the scan was done by the PC bridge, see [CaliperClient.bridgeUrl]).
  final BluetoothDevice? device;
  final String name;
  final int rssi;
  final String? _id;

  String get id => _id ?? device?.remoteId.str ?? name;
}

/// Connection to the Caliper over Bluetooth LE, plus a demo mode so the UI can be
/// developed without the hardware. Listen to it (it is a [ChangeNotifier]).
class CaliperClient extends ChangeNotifier {
  /// On a PC (the Windows build of the app) there is no Bluetooth plugin: the caliper is reached through the Bluetooth of the PC, via the
  /// hub of the server (`server/caliper_hub.py`, WebSocket). Set at start-up by `main`; null = use the phone's Bluetooth.
  static String? bridgeUrl;
  WebSocket? _ws;
  bool _bridgeGuided = false;

  LinkState state = LinkState.idle;
  Measurement? last;
  String? error;

  /// Identity of the connected caliper (null when not connected).
  CaliperInfo? info;

  /// Calipers found by the last scan, when there is more than one ([LinkState.choosing]).
  List<CaliperCandidate> candidates = const [];

  BluetoothDevice? _device;
  BluetoothCharacteristic? _cmd;
  BluetoothCharacteristic? _capture;
  BluetoothCharacteristic? _otaControl, _otaData;
  StreamSubscription<List<int>>? _captureSub;
  final StreamController<CaptureEvent> _events =
      StreamController<CaptureEvent>.broadcast();

  // demo mode: a pending guided request, answered by demoMainButton()
  String? _demoLabel;
  bool _demoNeedsZero = false;
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<List<int>>? _valueSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  Timer? _demoTimer;

  // demo mode state
  int _demoZero = 0;
  bool _demoInch = false;
  int _demoSeq = 0;

  bool get isLive => state == LinkState.connected || state == LinkState.demo;

  /// Zero / capture events of the guided measurement (button presses on the caliper).
  Stream<CaptureEvent> get captures => _events.stream;

  /// True when the caliper can capture with its own main button (Capture characteristic present, or demo mode).
  bool get guided =>
      state == LinkState.demo ||
      (state == LinkState.connected && (_capture != null || _bridgeGuided));

  /// True when the caliper's firmware can receive a new firmware over Bluetooth (the two update characteristics exist).
  bool get canUpdateFirmware =>
      state == LinkState.connected && _otaControl != null && _otaData != null;

  /// The firmware-update channel (asks for a large Bluetooth packet size first). Null if the firmware has none.
  Future<OtaLink?> openUpdateLink() async {
    final ctl = _otaControl, data = _otaData, dev = _device;
    if (!canUpdateFirmware || ctl == null || data == null || dev == null) {
      return null;
    }
    var mtu = 23;
    try {
      mtu = await dev.requestMtu(247);
    } catch (_) {
      mtu = dev.mtuNow;
    }
    await ctl.setNotifyValue(true);
    return _BleOtaLink(ctl, data, (mtu - 3 - 2).clamp(18, 240));
  }

  void _set(LinkState s, {String? err}) {
    state = s;
    error = err;
    notifyListeners();
  }

  /// Scans for Calipers (by their service UUID, so the Bluetooth name can be anything). One found: connects to it.
  /// Several found: [state] becomes [LinkState.choosing] and the user picks one ([connectTo]).
  Future<void> connect() async {
    _stopDemo();
    await _cleanup();
    if (bridgeUrl != null) return _bridgeConnect();
    try {
      if (!await FlutterBluePlus.isSupported) {
        _set(LinkState.idle, err: 'Bluetooth non disponible sur cet appareil');
        return;
      }
      _set(LinkState.scanning);
      final found = <String, CaliperCandidate>{};
      final first = Completer<void>();
      _scanSub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          final name = r.advertisementData.advName.isNotEmpty
              ? r.advertisementData.advName
              : r.device.platformName;
          found[r.device.remoteId.str] = CaliperCandidate(
              r.device, name.isEmpty ? 'Caliper' : name, r.rssi);
        }
        if (results.isNotEmpty && !first.isCompleted) first.complete();
      });
      await FlutterBluePlus.startScan(
        withServices: [CaliperProtocol.service],
        timeout: const Duration(seconds: 10),
      );
      await first.future.timeout(const Duration(seconds: 11), onTimeout: () {});
      // a short extra wait so that a second caliper has time to show up
      if (found.isNotEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
      await FlutterBluePlus.stopScan();
      await _scanSub?.cancel();
      _scanSub = null;
      if (found.isEmpty) {
        _set(LinkState.idle, err: 'Caliper introuvable (allume ? a portee ?)');
        return;
      }
      if (found.length == 1) {
        await _connectDevice(
            found.values.first.device!, found.values.first.name);
        return;
      }
      candidates = found.values.toList()
        ..sort((a, b) => b.rssi.compareTo(a.rssi)); // the closest first
      _set(LinkState.choosing);
    } catch (e) {
      await _cleanup();
      _set(LinkState.idle, err: 'Erreur Bluetooth : $e');
    }
  }

  /// Connects to the caliper picked in the list of [candidates].
  Future<void> connectTo(CaliperCandidate c) async {
    if (_ws != null) {
      _bridgeSend({'t': 'connectTo', 'id': c.id});
      return;
    }
    try {
      await _connectDevice(c.device!, c.name);
    } catch (e) {
      await _cleanup();
      _set(LinkState.idle, err: 'Erreur Bluetooth : $e');
    }
  }

  Future<void> _connectDevice(BluetoothDevice dev, String name) async {
    _set(LinkState.connecting);
    await dev.connect(timeout: const Duration(seconds: 15));
    _device = dev;
    _connSub = dev.connectionState.listen((s) {
      if (s == BluetoothConnectionState.disconnected &&
          state == LinkState.connected) {
        _cmd = null;
        _set(LinkState.idle, err: 'Connexion perdue');
      }
    });

    final services = await dev.discoverServices();
    BluetoothCharacteristic? meas;
    String? manufacturer, model, firmware, hardware;
    for (final s in services) {
      if (s.uuid == CaliperProtocol.deviceInfoService) {
        // standard Device Information service: the firmware may or may not have it yet
        for (final c in s.characteristics) {
          if (c.uuid == CaliperProtocol.manufacturerName) {
            manufacturer = await _readText(c);
          }
          if (c.uuid == CaliperProtocol.modelNumber) model = await _readText(c);
          if (c.uuid == CaliperProtocol.firmwareRevision) {
            firmware = await _readText(c);
          }
          if (c.uuid == CaliperProtocol.hardwareRevision) {
            hardware = await _readText(c);
          }
        }
      }
      if (s.uuid != CaliperProtocol.service) continue;
      for (final c in s.characteristics) {
        if (c.uuid == CaliperProtocol.measure) meas = c;
        if (c.uuid == CaliperProtocol.command) _cmd = c;
        if (c.uuid == CaliperProtocol.capture) _capture = c;
        if (c.uuid == CaliperProtocol.otaControl) _otaControl = c;
        if (c.uuid == CaliperProtocol.otaData) _otaData = c;
      }
    }
    if (meas == null || _cmd == null) {
      await dev.disconnect();
      _set(LinkState.idle,
          err: 'Service Caliper incomplet (firmware trop ancien ?)');
      return;
    }
    info = CaliperInfo(
        name: name,
        manufacturer: manufacturer,
        model: model,
        firmware: firmware,
        hardware: hardware);
    _valueSub = meas.lastValueStream.listen((v) {
      final m = Measurement.tryParse(v);
      if (m != null) {
        last = m;
        notifyListeners();
      }
    });
    await meas.setNotifyValue(true);
    final cap = _capture;
    if (cap != null) {
      _captureSub = cap.lastValueStream.listen((v) {
        final e = CaptureEvent.tryParse(v);
        if (e != null) _events.add(e);
      });
      await cap.setNotifyValue(true);
    }
    candidates = const [];
    _set(LinkState.connected);
  }

  Future<String?> _readText(BluetoothCharacteristic c) async {
    try {
      final t = utf8.decode(await c.read(), allowMalformed: true).trim();
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }

  Future<void> disconnect() async {
    _stopDemo();
    await _cleanup();
    last = null;
    _set(LinkState.idle);
  }

  // ---- the caliper through the PC bridge ----

  void _bridgeSend(Map<String, dynamic> m) {
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {}
  }

  Future<void> _bridgeConnect() async {
    _set(LinkState.scanning);
    try {
      final ws = await WebSocket.connect(bridgeUrl!)
          .timeout(const Duration(seconds: 5));
      _ws = ws;
      ws.listen(_bridgeMessage, onDone: () {
        if (identical(_ws, ws)) {
          _ws = null;
          _bridgeGuided = false;
          info = null;
          _set(LinkState.idle, err: 'Liaison avec le serveur du PC perdue');
        }
      }, onError: (_) {});
      _bridgeSend({'t': 'connect'});
    } catch (_) {
      _ws = null;
      _set(LinkState.idle,
          err: 'Serveur du PC injoignable : lancez server\\start.ps1');
    }
  }

  void _bridgeMessage(dynamic raw) {
    if (raw is! String) return;
    final Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'state':
        const states = {
          'scanning': LinkState.scanning,
          'choosing': LinkState.choosing,
          'connecting': LinkState.connecting,
          'connected': LinkState.connected,
        };
        final next = states[m['state']] ?? LinkState.idle;
        _bridgeGuided = m['guided'] == true;
        final i = m['info'];
        info = i is Map
            ? CaliperInfo(
                name: (i['name'] ?? 'Caliper').toString(),
                manufacturer: i['manufacturer'] as String?,
                model: i['model'] as String?,
                firmware: i['firmware'] as String?,
                hardware: i['hardware'] as String?)
            : null;
        candidates = [
          for (final c in (m['candidates'] as List? ?? const []))
            if (c is Map)
              CaliperCandidate(null, (c['name'] ?? 'Caliper').toString(),
                  (c['rssi'] as num?)?.toInt() ?? 0, c['id'].toString())
        ];
        if (next == LinkState.idle) last = null;
        _set(next, err: m['error'] as String?);
      case 'measure':
        final mm = Measurement.tryParse(_hex(m['hex']));
        if (mm != null) {
          last = mm;
          notifyListeners();
        }
      case 'capture':
        final e = CaptureEvent.tryParse(_hex(m['hex']));
        if (e != null) _events.add(e);
    }
  }

  static List<int> _hex(Object? h) {
    final s = (h ?? '').toString();
    return [
      for (var i = 0; i + 1 < s.length; i += 2)
        int.tryParse(s.substring(i, i + 2), radix: 16) ?? 0
    ];
  }

  Future<void> _cleanup() async {
    final ws = _ws;
    _ws = null;
    _bridgeGuided = false;
    if (ws != null) {
      try {
        ws.add(jsonEncode({'t': 'disconnect'}));
        await ws.close();
      } catch (_) {}
    }
    await _valueSub?.cancel();
    await _captureSub?.cancel();
    await _connSub?.cancel();
    await _scanSub?.cancel();
    _valueSub = _connSub = _captureSub = null;
    _scanSub = null;
    _cmd = null;
    _capture = null;
    _otaControl = _otaData = null;
    info = null;
    candidates = const [];
    final dev = _device;
    _device = null;
    if (dev != null) {
      try {
        await dev.disconnect();
      } catch (_) {}
    }
  }

  // ---- commands ----
  Future<void> _send(int opcode) async {
    if (_ws != null) {
      _bridgeSend(
          {'t': 'write', 'hex': opcode.toRadixString(16).padLeft(2, '0')});
      return;
    }
    final c = _cmd;
    if (c == null) return;
    try {
      await c.write([opcode], withoutResponse: true);
    } catch (e) {
      _set(state, err: 'Commande refusee : $e');
    }
  }

  Future<void> zero() async {
    if (state == LinkState.demo) {
      _demoZero = _demoRaw();
      return;
    }
    await _send(CaliperCommand.zero);
  }

  Future<void> toggleUnit() async {
    if (state == LinkState.demo) {
      _demoInch = !_demoInch;
      return;
    }
    await _send(CaliperCommand.toggleUnit);
  }

  Future<void> beep() async {
    if (state == LinkState.demo) return;
    await _send(CaliperCommand.beep);
  }

  // ---- guided measurement (needs the Capture characteristic; see docs/PROTOCOL_CHANGES.md) ----

  /// Sets the title the caliper shows on its guided screens.
  Future<void> setContext(String title) async {
    if (state == LinkState.demo || !guided) return;
    await _write(CaliperProtocol.encodeContext(title));
  }

  /// Asks the user to measure dimension [label]; the caliper zeroes (if [zeroFirst]) and captures with its main button.
  Future<void> requestMeasure(
      {required String label,
      required int step,
      required int total,
      bool zeroFirst = true}) async {
    if (state == LinkState.demo) {
      _demoLabel = label;
      _demoNeedsZero = zeroFirst;
      return;
    }
    if (!guided) return;
    await _write(CaliperProtocol.encodeRequest(
        label: label, step: step, total: total, zeroFirst: zeroFirst));
  }

  /// Ends the guided session: the caliper goes back to its normal screen.
  Future<void> cancelRequest() async {
    if (state == LinkState.demo) {
      _demoLabel = null;
      return;
    }
    if (!guided) return;
    await _write([CaliperCommand.cancel]);
  }

  Future<void> _write(List<int> bytes) async {
    if (_ws != null) {
      _bridgeSend({
        't': 'write',
        'hex':
            [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join()
      });
      return;
    }
    final c = _cmd;
    if (c == null) return;
    try {
      await c.write(bytes, withoutResponse: true);
    } catch (e) {
      _set(state, err: 'Commande refusee : $e');
    }
  }

  /// Demo mode only: plays the main button of the caliper (first press zeroes if asked, then each press captures).
  void demoMainButton() {
    final label = _demoLabel;
    if (state != LinkState.demo || label == null) return;
    if (_demoNeedsZero) {
      _demoNeedsZero = false;
      _demoZero = _demoRaw();
      _events.add(CaptureEvent(CaptureKind.zeroDone, 0, label));
      return;
    }
    _demoLabel = null;
    _events.add(CaptureEvent(CaptureKind.captured, last?.mm100 ?? 0, label));
  }

  // ---- demo mode: a fake caliper sliding between 0 and 100 mm ----
  int _demoRaw() =>
      (math.sin(DateTime.now().millisecondsSinceEpoch / 2500.0) * 5000 + 5000)
          .round();

  void startDemo() {
    _cleanup();
    _demoZero = 0;
    _demoInch = false;
    _set(LinkState.demo);
    _demoTimer?.cancel();
    _demoTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      last = Measurement(
        mm100: _demoRaw() - _demoZero,
        inch: _demoInch,
        charging: false,
        battery: 87,
        seq: _demoSeq++ & 0xFFFF,
      );
      notifyListeners();
    });
  }

  void _stopDemo() {
    _demoTimer?.cancel();
    _demoTimer = null;
  }

  @override
  void dispose() {
    _stopDemo();
    _cleanup();
    _events.close();
    super.dispose();
  }
}

/// The update characteristics on the real Bluetooth link.
class _BleOtaLink implements OtaLink {
  _BleOtaLink(this._ctl, this._data, this.chunkPayload);

  final BluetoothCharacteristic _ctl, _data;

  @override
  final int chunkPayload;

  @override
  Stream<List<int>> get notifications => _ctl.onValueReceived;

  @override
  Future<void> writeControl(List<int> bytes) => _ctl.write(bytes);

  @override
  Future<void> writeData(List<int> bytes) =>
      _data.write(bytes, withoutResponse: true);
}
