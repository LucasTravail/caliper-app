import 'dart:async';
import 'dart:convert';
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

/// The bytes of an MQTT message, in UTF-8. (`addString` writes one byte per character: a name with an accent, "poignée",
/// then makes an invalid JSON that the printer drops without a word.)
MqttClientPayloadBuilder mqttPayload(String message) =>
    MqttClientPayloadBuilder()..addUTF8String(message);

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
      {required String host,
      required String serial,
      required String code}) async {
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
          _reports
              .add(MqttPublishPayload.bytesToStringAsString(m.payload.message));
        }
      }
    });
    c.subscribe(reportTopic(serial), MqttQos.atMostOnce);
  }

  @override
  void publish(String topic, String message) {
    final c = _c;
    if (c == null) return;
    c.publishMessage(topic, MqttQos.atMostOnce, mqttPayload(message).payload!);
  }

  @override
  Future<void> disconnect() async {
    _up = false;
    _c?.disconnect();
    _c = null;
  }
}

enum PrinterLink { none, connecting, connected, failed }

/// The printer refuses commands that are not signed by Bambu unless the developer mode is on: it answers "mqtt message verify failed".
/// Returns the words to tell the user, or null for any other reason.
String? errorStateHint(String? reason) {
  if ((reason ?? '').toUpperCase().contains('ERROR STATE')) {
    return 'L\'imprimante est en etat d\'erreur et refuse de demarrer : validez le message sur son ecran, ou effacez l\'erreur ici.';
  }
  return null;
}

String? developerModeHint(String? reason) {
  final r = (reason ?? '').toLowerCase();
  if (r.contains('verify failed') || r.contains('84033543')) {
    return 'L\'imprimante refuse les ordres venant d\'une application : le mode developpeur n\'est pas active. '
        'Sur son ecran : Reglages > Reseau > Mode LAN uniquement > Mode developpeur.';
  }
  return null;
}

/// What happened when a print was asked to start.
enum StartOutcome { started, refused, silent }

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
  Completer<StartOutcome>? _starting;

  /// Why the printer refused the last command, if it said (its own words).
  String? lastRefusal;

  /// Every field name this printer has sent in its reports (what it knows how to say).
  final Set<String> reportKeys = {};

  /// The last exchanges about a command (what was sent, what the printer answered), for the technical details.
  final List<String> exchanges = [];

  void _note(String s) {
    exchanges.add(s);
    if (exchanges.length > 12) exchanges.removeAt(0);
  }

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
      await t.connect(
          host: p.ip.trim(), serial: p.serial.trim(), code: code.trim());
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
          err:
              'Connecte, mais l\'imprimante ne repond pas : verifiez le numero de serie (15 caracteres) et que le mode developpeur est active.');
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

  var _logged = 0;
  String _lastSummary = '';

  /// What the printer is doing, in one line, each time one of the fields that matter changes: the raw reports are long, and cut.
  void _logStatusChange(Map<String, dynamic> part) {
    const keys = [
      'gcode_state',
      'stg_cur',
      'mc_print_stage',
      'print_error',
      'gcode_file_prepare_percent',
      'subtask_name',
      'lan_task_id',
      'print_type',
      'nozzle_diameter',
      'mc_percent',
      'err',
      'fail_reason'
    ];
    final sub = <String, dynamic>{
      for (final k in keys)
        if (part.containsKey(k)) k: part[k]
    };
    final hms = part['hms'];
    if (hms is List && hms.isNotEmpty) sub['hms'] = hms;
    if (sub.isEmpty) return;
    final line = jsonEncode(sub);
    if (line == _lastSummary) return;
    _lastSummary = line;
    debugPrint('[status] $line');
  }

  Completer<Map<String, dynamic>?>? _versionWait;
  List<String> moduleVersions = const [];

  void _onReport(String raw) {
    // the answer to the version request: "info", not "print"
    try {
      final j = jsonDecode(raw);
      if (j is Map &&
          j['info'] is Map &&
          j['info']['command'] == 'get_version') {
        final info = Map<String, dynamic>.from(j['info'] as Map);
        moduleVersions = [
          for (final m in (info['module'] as List? ?? const []))
            if (m is Map && m['sw_ver'] != null) '${m['name']} ${m['sw_ver']}'
        ];
        _note(
            'recu : version ${moduleVersions.length} modules, resultat ${info['result']}');
        final w = _versionWait;
        if (w != null && !w.isCompleted) w.complete(info);
      }
    } catch (_) {}
    if (kDebugMode) {
      // the first full state is logged whole (it shows what this printer reports), the next ones shortened
      final limit = _logged++ < 2 ? 30000 : 500;
      debugPrint(
          '[printer] <- ${raw.length > limit ? '${raw.substring(0, limit)}...' : raw}');
    }
    final part = PrinterStatus.printPart(raw);
    if (part == null) return;
    reportKeys.addAll(part.keys);
    // the answer to a command is logged whole: it tells what the printer thinks of it
    final c0 = part['command'];
    if (kDebugMode && c0 is String && c0 != 'push_status' && c0 != 'pushall') {
      debugPrint('[printer] answer: ${jsonEncode(part)}');
    }
    status = status.merged(part);
    if (kDebugMode) _logStatusChange(part);
    // answers to commands, and errors, are kept to be shown if a print does not start
    final cmd = part['command'];
    final err = part['print_error'];
    if ((cmd is String && cmd != 'push_status' && cmd != 'pushall') ||
        (err is num && err != 0)) {
      const keys = [
        'command',
        'result',
        'reason',
        'err_code',
        'print_error',
        'gcode_state',
        'mc_print_stage',
        'sequence_id'
      ];
      _note('recu : ${jsonEncode({
            for (final k in keys)
              if (part.containsKey(k)) k: part[k]
          })}');
    }
    // the answer to a command: "result": "fail" with a reason, or the state turning to preparing / printing
    final st = _starting;
    if (st != null && !st.isCompleted) {
      // the printer says "fail", "failed" or "FAIL" depending on the firmware
      if ('${part['result']}'.toLowerCase().startsWith('fail')) {
        lastRefusal = '${part['reason'] ?? part['err_code'] ?? ''}'.trim();
        st.complete(StartOutcome.refused);
      } else if (status.state == 'PREPARE' || status.state == 'RUNNING') {
        st.complete(StartOutcome.started);
      }
    }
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

  /// Sends a raw command to the printer (JSON text).
  void send(String message) {
    final p = printer;
    if (p == null || !connected) return;
    if (kDebugMode)
      debugPrint(
          '[printer] -> ${message.length > 900 ? message.substring(0, 900) : message}');
    _t?.publish(requestTopic(p.serial.trim()), message);
  }

  /// Sends the start command and waits for the printer to show it: started, refused (with its reason), or no sign of life.
  Future<StartOutcome> sendStart(String message,
      {Duration wait = const Duration(seconds: 12)}) async {
    lastRefusal = null;
    _note(
        'envoye : ${message.length > 700 ? message.substring(0, 700) : message}');
    final c = _starting = Completer<StartOutcome>();
    send(message);
    try {
      return await c.future.timeout(wait);
    } on TimeoutException {
      return StartOutcome.silent;
    } finally {
      _starting = null;
    }
  }

  /// Asks for the versions of the printer's modules: harmless, and it shows that commands are accepted. Null if it says nothing.
  Future<Map<String, dynamic>?> queryVersion(
      {Duration wait = const Duration(seconds: 6)}) async {
    final c = _versionWait = Completer<Map<String, dynamic>?>();
    send(jsonEncode({
      'info': {
        'sequence_id': '${DateTime.now().millisecondsSinceEpoch % 100000}',
        'command': 'get_version'
      }
    }));
    try {
      return await c.future.timeout(wait);
    } on TimeoutException {
      return null;
    } finally {
      _versionWait = null;
    }
  }

  /// Dismisses the error the printer holds from a failed job (its message on the screen).
  void clearError() {
    send(jsonEncode({
      'print': {
        'sequence_id': '${DateTime.now().millisecondsSinceEpoch % 100000}',
        'command': 'clean_print_error',
        'subtask_id': status.subtaskId ?? '',
        'print_error': status.printError ?? 0,
      }
    }));
  }

  void pause() => send(jsonEncode({
        'print': {'sequence_id': '1', 'command': 'pause', 'param': ''}
      }));
  void resume() => send(jsonEncode({
        'print': {'sequence_id': '1', 'command': 'resume', 'param': ''}
      }));
  void stop() => send(jsonEncode({
        'print': {'sequence_id': '1', 'command': 'stop', 'param': ''}
      }));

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
