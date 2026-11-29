import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import 'bambu.dart';

/// Why a connection to the printer did not work, in words the user can act on.
class PrinterException implements Exception {
  PrinterException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The network side, apart so that the tests can play a fake printer.
abstract class PrinterTransport {
  /// Connects (throws [PrinterException] with a useful message) and starts listening to the printer's reports.
  Future<void> connect(
      {required String host, required String serial, required String code});

  /// The raw messages of the printer (JSON text).
  Stream<String> get reports;

  /// Fires when the link drops after it was up.
  Stream<void> get closed;

  void publish(String topic, String message);
  Future<void> disconnect();
}

/// The printer's own MQTT server: port 8883 over TLS, user `bblp`, the access code as password. The printer's certificate is
/// signed by Bambu Lab's own authority, so it is accepted as is (the link stays on the home network).
class MqttTransport implements PrinterTransport {
  MqttServerClient? _c;
  final _reports = StreamController<String>.broadcast();
  final _closed = StreamController<void>.broadcast();
  bool _up = false;

  @override
  Stream<String> get reports => _reports.stream;
  @override
  Stream<void> get closed => _closed.stream;

  @override
  Future<void> connect(
      {required String host, required String serial, required String code}) async {
    final c = MqttServerClient.withPort(
        host, 'linea_${DateTime.now().millisecondsSinceEpoch}', 8883)
      ..secure = true
      ..onBadCertificate = ((Object _) => true)
      ..keepAlivePeriod = 30
      ..connectTimeoutPeriod = 8000
      ..logging(on: false)
      ..setProtocolV311();
    _c = c;
    c.onDisconnected = () {
      if (_up) {
        _up = false;
        _closed.add(null);
      }
    };
    try {
      final res = await c.connect('bblp', code);
      final rc = res?.returnCode;
      if (rc == MqttConnectReturnCode.badUsernameOrPassword ||
          rc == MqttConnectReturnCode.notAuthorized) {
        throw PrinterException(
            'Code d\'acces refuse : verifiez les 8 caracteres affiches sur l\'imprimante.');
      }
      if (rc != MqttConnectReturnCode.connectionAccepted) {
        throw PrinterException('Connexion refusee par l\'imprimante ($rc).');
      }
    } on PrinterException {
      c.disconnect();
      rethrow;
    } on SocketException {
      c.disconnect();
      throw PrinterException(
          'Imprimante introuvable : verifiez l\'adresse IP, que le telephone est sur le meme Wi-Fi et que le mode LAN est active.');
    } on NoConnectionException {
      c.disconnect();
      throw PrinterException(
          'Imprimante introuvable : verifiez l\'adresse IP, que le telephone est sur le meme Wi-Fi et que le mode LAN est active.');
    } on HandshakeException {
      c.disconnect();
      throw PrinterException(
          'Connexion securisee impossible : est-ce bien une imprimante Bambu Lab en mode LAN ?');
    } on TimeoutException {
      c.disconnect();
      throw PrinterException('L\'imprimante ne repond pas (delai depasse).');
    } catch (e) {
      c.disconnect();
      throw PrinterException('Connexion impossible : $e');
    }
    _up = true;
    c.updates?.listen((events) {
      for (final e in events) {
        final m = e.payload;
        if (m is MqttPublishMessage) {
          _reports.add(MqttPublishPayload.bytesToStringAsString(m.payload.message));
        }
      }
    });
    c.subscribe(reportTopic(serial), MqttQos.atMostOnce);
  }

  @override
  void publish(String topic, String message) {
    final c = _c;
    if (c == null) return;
    final b = MqttClientPayloadBuilder()..addString(message);
    c.publishMessage(topic, MqttQos.atMostOnce, b.payload!);
  }

  @override
  Future<void> disconnect() async {
    _up = false;
    _c?.disconnect();
    _c = null;
  }
}

enum PrinterLink { none, connecting, connected, failed }

/// The link to the user's Bambu Lab printer: connect, keep its status up to date, say why when it fails.
class PrinterClient extends ChangeNotifier {
  PrinterClient({
    PrinterTransport Function()? transport,
    this.firstReportTimeout = const Duration(seconds: 7),
    this.refresh = const Duration(seconds: 20),
  }) : _makeTransport = transport ?? MqttTransport.new;

  final PrinterTransport Function() _makeTransport;

  /// How long to wait for the printer to answer once the link is up before blaming the serial number.
  final Duration firstReportTimeout;

  /// How often the whole state is asked again (the P1 and A1 only send what changed).
  final Duration refresh;

  PrinterLink link = PrinterLink.none;
  BambuPrinter? printer;
  PrinterStatus status = const PrinterStatus();
  String? error;

  PrinterTransport? _t;
  StreamSubscription<String>? _reportSub;
  StreamSubscription<void>? _closedSub;
  Timer? _timer;
  Completer<void>? _firstReport;

  bool get connected => link == PrinterLink.connected;

  void _set(PrinterLink l, {String? err}) {
    link = l;
    error = err;
    notifyListeners();
  }

  /// Connects to [p] with [code]. Ends in [PrinterLink.connected], or [PrinterLink.failed] with [error] saying why.
  Future<void> connect(BambuPrinter p, String code) async {
    await _drop();
    printer = p;
    status = const PrinterStatus();
    _set(PrinterLink.connecting);
    final t = _makeTransport();
    _t = t;
    final first = Completer<void>();
    _firstReport = first;
    try {
      await t.connect(host: p.ip.trim(), serial: p.serial.trim(), code: code.trim());
      _reportSub = t.reports.listen(_onReport);
      _closedSub = t.closed.listen((_) {
        if (link == PrinterLink.connected) {
          _stopTimer();
          _set(PrinterLink.failed, err: 'Connexion a l\'imprimante perdue.');
        }
      });
      t.publish(requestTopic(p.serial.trim()), pushAllMessage());
      // the link is up (the code is right): if the printer then says nothing, the serial number is the likely culprit
      await first.future.timeout(firstReportTimeout);
    } on TimeoutException {
      await _drop();
      _set(PrinterLink.failed,
          err: 'Connecte, mais l\'imprimante ne repond pas : verifiez le numero de serie (15 caracteres) et que le mode developpeur est active.');
      return;
    } on PrinterException catch (e) {
      await _drop();
      _set(PrinterLink.failed, err: e.message);
      return;
    } catch (e) {
      await _drop();
      _set(PrinterLink.failed, err: 'Connexion impossible : $e');
      return;
    }
    _timer = Timer.periodic(refresh, (_) {
      final pr = printer;
      if (pr != null && connected) {
        _t?.publish(requestTopic(pr.serial.trim()), pushAllMessage());
      }
    });
    _set(PrinterLink.connected);
  }

  void _onReport(String raw) {
    final part = PrinterStatus.printPart(raw);
    if (part == null) return;
    status = status.merged(part);
    final f = _firstReport;
    if (f != null && !f.isCompleted) f.complete();
    if (connected) notifyListeners();
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _drop() async {
    _stopTimer();
    await _reportSub?.cancel();
    await _closedSub?.cancel();
    _reportSub = _closedSub = null;
    final t = _t;
    _t = null;
    if (t != null) {
      try {
        await t.disconnect();
      } catch (_) {}
    }
  }

  /// Leaves the printer (the details stay saved).
  Future<void> disconnect() async {
    await _drop();
    status = const PrinterStatus();
    _set(PrinterLink.none);
  }

  /// Connects to the printer saved by the user, if there is one (called when the app starts).
  Future<void> connectSaved() async {
    final p = await PrinterStore.load();
    final code = await PrinterStore.code();
    if (p == null || code == null) return;
    await connect(p, code);
  }

  /// Forgets the printer: disconnects and erases what was saved.
  Future<void> forget() async {
    await disconnect();
    await PrinterStore.clear();
    printer = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }
}
