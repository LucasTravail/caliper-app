import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../models/measurement.dart';
import 'caliper_protocol.dart';

enum LinkState { idle, scanning, connecting, connected, demo }

/// Connection to the Caliper over Bluetooth LE, plus a demo mode so the UI can be
/// developed without the hardware. Listen to it (it is a [ChangeNotifier]).
class CaliperClient extends ChangeNotifier {
  LinkState state = LinkState.idle;
  Measurement? last;
  String? error;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _cmd;
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<List<int>>? _valueSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  Timer? _demoTimer;

  // demo mode state
  int _demoZero = 0;
  bool _demoInch = false;
  int _demoSeq = 0;

  bool get isLive => state == LinkState.connected || state == LinkState.demo;

  void _set(LinkState s, {String? err}) {
    state = s;
    error = err;
    notifyListeners();
  }

  /// Scans for a Caliper (by its service UUID), connects and subscribes to the Measure notifications.
  Future<void> connect() async {
    _stopDemo();
    await _cleanup();
    try {
      if (!await FlutterBluePlus.isSupported) {
        _set(LinkState.idle, err: 'Bluetooth non disponible sur cet appareil');
        return;
      }
      _set(LinkState.scanning);
      final found = Completer<BluetoothDevice?>();
      _scanSub = FlutterBluePlus.scanResults.listen((results) {
        if (results.isNotEmpty && !found.isCompleted) found.complete(results.first.device);
      });
      await FlutterBluePlus.startScan(
        withServices: [CaliperProtocol.service],
        timeout: const Duration(seconds: 10),
      );
      final dev = await found.future.timeout(const Duration(seconds: 11), onTimeout: () => null);
      await FlutterBluePlus.stopScan();
      await _scanSub?.cancel();
      _scanSub = null;
      if (dev == null) {
        _set(LinkState.idle, err: 'Caliper introuvable (allume ? a portee ?)');
        return;
      }

      _set(LinkState.connecting);
      await dev.connect(timeout: const Duration(seconds: 15));
      _device = dev;
      _connSub = dev.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected && state == LinkState.connected) {
          _cmd = null;
          _set(LinkState.idle, err: 'Connexion perdue');
        }
      });

      final services = await dev.discoverServices();
      BluetoothCharacteristic? meas;
      for (final s in services) {
        if (s.uuid != CaliperProtocol.service) continue;
        for (final c in s.characteristics) {
          if (c.uuid == CaliperProtocol.measure) meas = c;
          if (c.uuid == CaliperProtocol.command) _cmd = c;
        }
      }
      if (meas == null || _cmd == null) {
        await dev.disconnect();
        _set(LinkState.idle, err: 'Service Caliper incomplet (firmware trop ancien ?)');
        return;
      }
      _valueSub = meas.lastValueStream.listen((v) {
        final m = Measurement.tryParse(v);
        if (m != null) {
          last = m;
          notifyListeners();
        }
      });
      await meas.setNotifyValue(true);
      _set(LinkState.connected);
    } catch (e) {
      await _cleanup();
      _set(LinkState.idle, err: 'Erreur Bluetooth : $e');
    }
  }

  Future<void> disconnect() async {
    _stopDemo();
    await _cleanup();
    last = null;
    _set(LinkState.idle);
  }

  Future<void> _cleanup() async {
    await _valueSub?.cancel();
    await _connSub?.cancel();
    await _scanSub?.cancel();
    _valueSub = _connSub = null;
    _scanSub = null;
    _cmd = null;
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

  // ---- demo mode: a fake caliper sliding between 0 and 100 mm ----
  int _demoRaw() => (math.sin(DateTime.now().millisecondsSinceEpoch / 2500.0) * 5000 + 5000).round();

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
    super.dispose();
  }
}
