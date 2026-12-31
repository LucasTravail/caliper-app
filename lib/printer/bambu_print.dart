import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, PlatformException;
import 'package:crypto/crypto.dart';

import 'bambu.dart';
import 'printer_client.dart' show PrinterException;
import 'slicer.dart';

// ---------------------------------------------------------------------------------------------------------------
// The file the printer receives: a sliced 3MF (a zip) with the G-code of the plate inside, as Bambu Studio makes it.

String _xml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// The name of the file on the printer: letters, digits and underscores only.
String printFileName(String title) {
  final base = title
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return 'linea_${base.isEmpty ? 'piece' : (base.length > 40 ? base.substring(0, 40) : base)}.gcode.3mf';
}

/// Packs the G-code of [r] and the model into a `.gcode.3mf` for [model].
Uint8List buildPrintPackage({
  required SliceResult r,
  required Float32List tris,
  required String title,
  required SliceSettings settings,
  required BambuModel model,
  String colorHex = 'FFFFFF',
  String infoIdx = '',
}) {
  // the model: its vertices once each (rounded to a tenth of a micron), then the triangles by index
  final index = <String, int>{};
  final verts = StringBuffer(), faces = StringBuffer();
  int vid(double x, double y, double z) {
    final key =
        '${x.toStringAsFixed(4)} ${y.toStringAsFixed(4)} ${z.toStringAsFixed(4)}';
    return index.putIfAbsent(key, () {
      verts.write(
          '<vertex x="${x.toStringAsFixed(4)}" y="${y.toStringAsFixed(4)}" z="${z.toStringAsFixed(4)}"/>');
      return index.length;
    });
  }

  for (var t = 0; t + 8 < tris.length; t += 9) {
    final a = vid(tris[t], tris[t + 1], tris[t + 2]);
    final b = vid(tris[t + 3], tris[t + 4], tris[t + 5]);
    final c = vid(tris[t + 6], tris[t + 7], tris[t + 8]);
    if (a == b || b == c || a == c) continue;
    faces.write('<triangle v1="$a" v2="$b" v3="$c"/>');
  }
  final modelXml = '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">'
      '<metadata name="Application">Linea Measure</metadata>'
      '<metadata name="Title">${_xml(title)}</metadata>'
      '<resources><object id="1" type="model"><mesh><vertices>$verts</vertices><triangles>$faces</triangles></mesh></object></resources>'
      '<build><item objectid="1" printable="1"/></build></model>';

  final gcode = utf8.encode(r.gcode);
  final md5Hex = md5.convert(gcode).toString().toUpperCase();
  final f = settings.filament;
  final used = r.filamentMeters.toStringAsFixed(2);
  final grams = r.grams.toStringAsFixed(2);

  final a = Archive();
  void add(String name, List<int> data) =>
      a.addFile(ArchiveFile(name, data.length, data));
  add(
      '[Content_Types].xml',
      utf8.encode('<?xml version="1.0" encoding="UTF-8"?>\n'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>'
          '<Default Extension="config" ContentType="text/xml"/>'
          '<Default Extension="gcode" ContentType="text/x.gcode"/>'
          '<Default Extension="md5" ContentType="text/plain"/>'
          '</Types>'));
  add(
      '_rels/.rels',
      utf8.encode('<?xml version="1.0" encoding="UTF-8"?>\n'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Target="/3D/3dmodel.model" Id="rel-1" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>'
          '</Relationships>'));
  add('3D/3dmodel.model', utf8.encode(modelXml));
  add(
      'Metadata/model_settings.config',
      utf8.encode('<?xml version="1.0" encoding="UTF-8"?>\n'
          '<config><plate>'
          '<metadata key="plater_id" value="1"/>'
          '<metadata key="plater_name" value=""/>'
          '<metadata key="locked" value="false"/>'
          '<metadata key="gcode_file" value="Metadata/plate_1.gcode"/>'
          '</plate></config>'));
  add(
      'Metadata/slice_info.config',
      utf8.encode('<?xml version="1.0" encoding="UTF-8"?>\n'
          '<config><header>'
          '<header_item key="X-BBL-Client-Type" value="slicer"/>'
          '<header_item key="X-BBL-Client-Version" value="02.00.00.00"/>'
          '</header><plate>'
          '<metadata key="index" value="1"/>'
          '<metadata key="nozzle_diameters" value="${settings.nozzle}"/>'
          '<metadata key="prediction" value="${r.seconds.round()}"/>'
          '<metadata key="weight" value="$grams"/>'
          '<filament id="1" tray_info_idx="${_xml(infoIdx)}" type="${f.label}" color="#$colorHex" used_m="$used" used_g="$grams"/>'
          '</plate></config>'));
  add(
      'Metadata/project_settings.config',
      utf8.encode(jsonEncode({
        'printer_model': model.label,
        'nozzle_diameter': ['${settings.nozzle}'],
        'filament_type': [f.label],
        'layer_height': settings.layerHeight.toString(),
        'wall_loops': settings.walls.toString(),
        'sparse_infill_density': '${settings.infill}%',
        'from': 'Linea Measure',
      })));
  add('Metadata/plate_1.gcode', gcode);
  add('Metadata/plate_1.gcode.md5', utf8.encode(md5Hex));
  final zip = ZipEncoder().encode(a);
  return Uint8List.fromList(zip);
}

// ---------------------------------------------------------------------------------------------------------------
// The commands

/// The addresses to try, in order, for a file that was sent to the root of the printer's storage.
List<String> fileUrls(String fileName) =>
    ['ftp:///$fileName', 'file:///sdcard/$fileName', 'file:///usb/$fileName'];

/// The MQTT message that starts the print of a `.gcode.3mf` that is on the printer's SD card, on the filament [tray]
/// (a slot of the AMS, the external spool, or null when nothing was chosen).
/// The calibrations before the print (bed levelling, vibrations, flow) are off unless asked: the start is much faster.
///
/// The printer pauses instead of starting when this mapping is wrong, so it follows what the printer reports: the global
/// number of the slot is `AMS number x 4 + slot`; the H2 series also wants the same thing as `{ams_id, slot_id}`.
String projectFileCommand({
  required String fileName,
  required String title,
  required BambuModel model,
  AmsTray? tray,
  String md5 = '',
  bool bedLevelling = false,
  bool vibration = false,
  bool flowCali = false,
  String? url,
}) {
  final external = tray == null || tray.external;
  final useAms = tray != null && !tray.external;
  final global = tray?.globalIndex ?? 254;
  final mapping = model.family == BambuFamily.h2
      // one entry for the one filament of the file
      ? [global]
      // the older printers want 5 entries, filled from the end
      : [-1, -1, -1, -1, global];
  final mapping2 = [
    external
        ? {'ams_id': 255, 'slot_id': 255}
        : {'ams_id': tray.amsId, 'slot_id': tray.slot}
  ];
  // the H2 series ignores, without a word, a start whose task has no number or no file name (seen on an H2S, firmware 01.02)
  final h2 = model.family == BambuFamily.h2;
  final id = '${DateTime.now().millisecondsSinceEpoch & 0x7fffffff}';
  return jsonEncode({
    'print': {
      'sequence_id': '${DateTime.now().millisecondsSinceEpoch % 100000}',
      'command': 'project_file',
      'param': 'Metadata/plate_1.gcode',
      'project_id': h2 ? id : '0',
      'profile_id': '0',
      'task_id': h2 ? id : '0',
      'subtask_id': h2 ? id : '0',
      'subtask_name': title,
      'file': h2 ? fileName : '',
      // "ftp:///name" is relative to the root of the file server: the SD card, or the USB drive of the H2 series
      'url': url ?? 'ftp:///$fileName',
      'md5': md5,
      'timelapse': false,
      'bed_type': 'auto',
      'bed_levelling': bedLevelling,
      'bed_leveling': bedLevelling, // the spelling of the newer firmwares
      'flow_cali': flowCali,
      'vibration_cali': vibration,
      'layer_inspect': false,
      'use_ams': useAms,
      'ams_mapping': mapping,
      'ams_mapping2': mapping2,
    }
  });
}

/// `pause`, `resume` or `stop`.
String controlCommand(String what) => jsonEncode({
      'print': {
        'sequence_id': '${DateTime.now().millisecondsSinceEpoch % 100000}',
        'command': what,
        'param': ''
      }
    });

// ---------------------------------------------------------------------------------------------------------------
// Sending the file: FTPS on port 990 (TLS from the first byte), user `bblp`, the access code as password.

/// An open FTP conversation with the printer: connected, logged in, in binary mode.
class _FtpSession {
  _FtpSession._(
      this.control, this.reader, this.host, this.secure, this.timeout);

  final Socket control;
  final _Replies reader;
  final String host;
  final bool secure;
  final Duration timeout;

  static Future<_FtpSession> open({
    required String host,
    required int port,
    required bool secure,
    required Duration timeout,
    required String user,
    required String password,
  }) async {
    final control = secure
        ? await SecureSocket.connect(host, port,
            onBadCertificate: (_) => true, timeout: timeout)
        : await Socket.connect(host, port, timeout: timeout);
    final s = _FtpSession._(control, _Replies(control), host, secure, timeout);
    try {
      var r = await s.reader.next(timeout);
      _log('<- ${r.$1} ${r.$2}');
      if (r.$1 != 220)
        throw PrinterException(FtpsUploader._explain(r.$1, r.$2, 'connexion'));
      r = await s.cmd('USER $user');
      if (r.$1 != 331 && r.$1 != 230)
        throw PrinterException(
            FtpsUploader._explain(r.$1, r.$2, 'identification'));
      if (r.$1 == 331) {
        r = await s.cmd('PASS $password', shown: 'PASS ********');
        if (r.$1 != 230)
          throw PrinterException(
              FtpsUploader._explain(r.$1, r.$2, 'identification'));
      }
      if (secure) {
        r = await s.cmd('PBSZ 0');
        if (r.$1 != 200)
          throw PrinterException(
              FtpsUploader._explain(r.$1, r.$2, 'securisation'));
        r = await s.cmd('PROT P');
        if (r.$1 != 200)
          throw PrinterException(
              FtpsUploader._explain(r.$1, r.$2, 'securisation'));
      }
      r = await s.cmd('TYPE I');
      if (r.$1 != 200)
        throw PrinterException(
            FtpsUploader._explain(r.$1, r.$2, 'preparation'));
    } catch (_) {
      control.destroy();
      rethrow;
    }
    return s;
  }

  static void _log(String m) {
    if (kDebugMode) debugPrint('[ftp] $m');
  }

  Future<(int, String)> cmd(String line, {String? shown}) async {
    _log('-> ${shown ?? line}');
    control.write('$line\r\n');
    final r = await reader.next(timeout);
    _log('<- ${r.$1} ${r.$2}');
    return r;
  }

  /// Opens the passive data connection, as a plain socket (the address in the reply is not trusted: the printer's own is used).
  ///
  /// With FTPS the secure handshake of the data connection only starts once the transfer command (STOR, LIST) has been sent and
  /// answered: starting it earlier waits for ever. So the socket is opened plain, the command goes out, and then [secureData]
  /// turns it into a secure one.
  Future<Socket> openData() async {
    final r = await cmd('PASV');
    if (r.$1 != 227)
      throw PrinterException(FtpsUploader._explain(r.$1, r.$2, 'preparation'));
    final m = RegExp(r'(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)').firstMatch(r.$2);
    if (m == null)
      throw PrinterException(FtpsUploader._explain(r.$1, r.$2, 'preparation'));
    final port = int.parse(m.group(5)!) * 256 + int.parse(m.group(6)!);
    return Socket.connect(host, port, timeout: timeout);
  }

  /// The secure handshake of the data connection, after the printer has answered the transfer command.
  Future<Socket> secureData(Socket raw) async {
    if (!secure) return raw;
    try {
      _log('data: TLS handshake');
      final s = await SecureSocket.secure(raw,
          host: host, onBadCertificate: (_) => true).timeout(timeout);
      _log('data: TLS ok');
      return s;
    } on HandshakeException {
      raw.destroy();
      throw PrinterException(FtpsUploader._sessionReuse);
    } on TimeoutException {
      raw.destroy();
      throw PrinterException(
          'L\'imprimante n\'a pas termine la connexion securisee du transfert (delai depasse).');
    }
  }

  void close() => control.destroy();
}

/// A file transfer to the printer's SD card. The printer's certificate is its own, so it is accepted as is (the link stays
/// on the home network). Set [secure] to false only to test against a plain FTP server.
class FtpsUploader {
  FtpsUploader(
      {this.secure = true,
      this.port = 990,
      this.timeout = const Duration(seconds: 15),
      this.useNative});

  final bool secure;
  final int port;
  final Duration timeout;

  /// Whether the transfer goes through the Android module (which can reuse the TLS session, as the printer demands). By default:
  /// yes on Android for a secure transfer. The Dart code is used elsewhere and in the tests against a plain server.
  final bool? useNative;

  bool get _native => useNative ?? (Platform.isAndroid && secure);

  Future<T> _session<T>(String host, String user, String password,
      Future<T> Function(_FtpSession) body) async {
    _FtpSession? s;
    try {
      s = await _FtpSession.open(
          host: host,
          port: port,
          secure: secure,
          timeout: timeout,
          user: user,
          password: password);
      return await body(s);
    } on PrinterException {
      rethrow;
    } on SocketException {
      throw PrinterException(
          'Transfert impossible : l\'imprimante ne repond pas sur le port 990. Verifiez le mode LAN et le Wi-Fi.');
    } on HandshakeException {
      throw PrinterException(_sessionReuse);
    } on TimeoutException {
      throw PrinterException(
          'L\'imprimante ne repond plus pendant le transfert.');
    } finally {
      s?.close();
    }
  }

  Future<void> upload({
    required String host,
    required String password,
    required String remoteName,
    required Uint8List bytes,
    String user = 'bblp',
    void Function(int sent, int total)? onProgress,
  }) {
    if (_native) {
      return _NativeFtp.upload(
          host: host,
          port: port,
          user: user,
          password: password,
          name: remoteName,
          bytes: bytes,
          onProgress: onProgress);
    }
    return _session(host, user, password, (s) async {
      final raw = await s.openData();
      Socket? data;
      try {
        s.control.write('STOR $remoteName\r\n');
        _FtpSession._log('-> STOR $remoteName');
        var r = await s.reader.next(timeout);
        _FtpSession._log('<- ${r.$1} ${r.$2}');
        if (r.$1 != 150 && r.$1 != 125)
          throw PrinterException(_explain(r.$1, r.$2, 'envoi'));
        data = await s.secureData(raw);
        const chunk = 16384;
        for (var i = 0; i < bytes.length; i += chunk) {
          final end = i + chunk > bytes.length ? bytes.length : i + chunk;
          data.add(Uint8List.sublistView(bytes, i, end));
          await data.flush();
          onProgress?.call(end, bytes.length);
        }
        await data.close();
        r = await s.reader.next(const Duration(seconds: 30));
        _FtpSession._log('<- ${r.$1} ${r.$2}');
        if (r.$1 != 226 && r.$1 != 250)
          throw PrinterException(_explain(r.$1, r.$2, 'envoi'));
        try {
          await s.cmd('QUIT');
        } catch (_) {}
      } finally {
        data?.destroy();
        raw.destroy();
      }
    });
  }

  /// The lines of a directory listing of [path] on the SD card ("" for the top).
  Future<List<String>> list({
    required String host,
    required String password,
    String path = '',
    String user = 'bblp',
  }) {
    if (_native)
      return _NativeFtp.list(
          host: host, port: port, user: user, password: password, path: path);
    return _session(host, user, password, (s) async {
      final raw = await s.openData();
      Socket? data;
      try {
        s.control.write(path.isEmpty ? 'LIST\r\n' : 'LIST $path\r\n');
        _FtpSession._log('-> LIST $path');
        var r = await s.reader.next(timeout);
        _FtpSession._log('<- ${r.$1} ${r.$2}');
        if (r.$1 != 150 && r.$1 != 125)
          throw PrinterException(_explain(r.$1, r.$2, 'liste'));
        data = await s.secureData(raw);
        final collected = BytesBuilder();
        final dataDone = data
            .listen(collected.add, onError: (Object _) {})
            .asFuture<void>()
            .catchError((Object _) {});
        // the printer says it is done on the control connection (226); the data connection may or may not be closed by then.
        // Neither is waited for long: an empty or silent answer means the card does not answer.
        var controlDone = false;
        unawaited(s.reader.next(const Duration(seconds: 6)).then((r) {
          controlDone = true;
          _FtpSession._log('<- ${r.$1} ${r.$2}');
        }).catchError((Object _) {}));
        await Future.any(
            [dataDone, Future<void>.delayed(const Duration(seconds: 6))]);
        if (!controlDone)
          await Future<void>.delayed(const Duration(milliseconds: 400));
        final text = utf8.decode(collected.takeBytes(), allowMalformed: true);
        _FtpSession._log(
            'listing: ${text.replaceAll('\r', '').replaceAll('\n', ' | ')}');
        if (text.trim().isEmpty && !controlDone) {
          throw PrinterException(
              'La carte SD ne repond pas a la liste des fichiers (absente, illisible ou occupee ?).');
        }
        return text
            .split(RegExp(r'\r?\n'))
            .where((l) => l.trim().isNotEmpty)
            .toList();
      } finally {
        data?.destroy();
        raw.destroy();
      }
    });
  }

  /// Removes a file from the SD card; false if it was not there.
  Future<bool> delete({
    required String host,
    required String password,
    required String remoteName,
    String user = 'bblp',
  }) {
    if (_native) {
      return _NativeFtp.delete(
          host: host,
          port: port,
          user: user,
          password: password,
          name: remoteName);
    }
    return _session(host, user, password, (s) async {
      final r = await s.cmd('DELE $remoteName');
      return r.$1 == 250;
    });
  }

  static const _sessionReuse =
      'L\'imprimante a refuse la connexion de transfert (elle exige de reutiliser la session securisee, ce que ce telephone ne sait pas encore faire). '
      'Le fichier peut s\'exporter pour Bambu Studio.';

  static String _explain(int code, String text, String doing) {
    if (code == 530)
      return 'Code d\'acces refuse pendant le transfert : verifiez-le dans « Mon compte ».';
    if (code == 550 || code == 553 || code == 552 || code == 452) {
      return 'L\'imprimante refuse d\'ecrire le fichier ($code) : carte SD absente, pleine ou protegee, ou mode developpeur non active ?';
    }
    if (code == 522 ||
        code == 425 ||
        code == 421 && text.toLowerCase().contains('ssl')) {
      return _sessionReuse;
    }
    return 'Transfert refuse a l\'etape « $doing » ($code ${text.trim()}).';
  }
}

/// The server's replies: three digits and a text, possibly over several lines ("226-..." until "226 ...").
class _Replies {
  _Replies(Stream<List<int>> s) {
    _sub = s.listen((d) {
      _buf += utf8.decode(d, allowMalformed: true);
      _pump();
    }, onDone: () {
      _closed = true;
      _pump();
    }, onError: (Object e) {
      _closed = true;
      _error = e;
      _pump();
    });
  }

  late final StreamSubscription<List<int>> _sub;
  String _buf = '';
  bool _closed = false;
  Object? _error;
  final _ready = <(int, String)>[];
  Completer<void>? _wait;

  void _pump() {
    while (true) {
      final nl = _buf.indexOf('\n');
      if (nl < 0) break;
      final line = _buf.substring(0, nl).replaceAll('\r', '');
      _buf = _buf.substring(nl + 1);
      final m = RegExp(r'^(\d{3})([ -])(.*)$').firstMatch(line);
      if (m == null) continue;
      // "226-..." starts a reply of several lines, the last one has a space: "226 ..."
      if (m.group(2) == ' ') _ready.add((int.parse(m.group(1)!), m.group(3)!));
    }
    final w = _wait;
    if (w != null && !w.isCompleted && (_ready.isNotEmpty || _closed))
      w.complete();
  }

  Future<(int, String)> next(Duration timeout) async {
    if (_ready.isEmpty && !_closed) {
      _wait = Completer<void>();
      await _wait!.future.timeout(timeout);
    }
    if (_ready.isNotEmpty) return _ready.removeAt(0);
    if (_error != null) throw _error!;
    throw const SocketException('connexion fermee');
  }

  void dispose() => _sub.cancel();
}

/// The Android module (android/.../FtpsClient.kt): FTPS that reuses the TLS session of the control connection, which the printer
/// requires and Dart's sockets cannot do.
class _NativeFtp {
  static const _channel = MethodChannel('linea/ftps');
  static void Function(int, int)? _progress;
  static bool _ready = false;

  static void _setup() {
    if (_ready) return;
    _ready = true;
    _channel.setMethodCallHandler((MethodCall c) async {
      if (c.method == 'progress') {
        final a = c.arguments as Map;
        _progress?.call(
            (a['sent'] as num).toInt(), (a['total'] as num).toInt());
      }
    });
  }

  static Map<String, Object?> _args(
          String host, int port, String user, String password,
          [Map<String, Object?> more = const {}]) =>
      {'host': host, 'port': port, 'user': user, 'password': password, ...more};

  static PrinterException _error(PlatformException e) {
    final code = e.code, msg = e.message ?? '';
    if (kDebugMode) debugPrint('[ftp] native error: $code $msg');
    if (code.startsWith('ftp_')) {
      return PrinterException(FtpsUploader._explain(
          int.tryParse(code.substring(4)) ?? 0, msg, 'transfert'));
    }
    final m = msg.toLowerCase();
    if (m.contains('timeout') || m.contains('timed out')) {
      return PrinterException(
          'L\'imprimante ne repond plus pendant le transfert.');
    }
    if (m.contains('handshake') || m.contains('ssl')) {
      return PrinterException(
          'Connexion securisee impossible avec l\'imprimante ($msg).');
    }
    return PrinterException(
        'Transfert impossible : l\'imprimante ne repond pas sur le port 990. Verifiez le mode LAN et le Wi-Fi. ($msg)');
  }

  static Future<void> upload({
    required String host,
    required int port,
    required String user,
    required String password,
    required String name,
    required Uint8List bytes,
    void Function(int, int)? onProgress,
  }) async {
    _setup();
    _progress = onProgress;
    try {
      await _channel.invokeMethod('upload',
          _args(host, port, user, password, {'name': name, 'bytes': bytes}));
    } on PlatformException catch (e) {
      throw _error(e);
    } finally {
      _progress = null;
    }
  }

  static Future<List<String>> list({
    required String host,
    required int port,
    required String user,
    required String password,
    required String path,
  }) async {
    _setup();
    try {
      final r = await _channel.invokeMethod<List<Object?>>(
          'list', _args(host, port, user, password, {'path': path}));
      return [for (final l in r ?? const []) '$l'];
    } on PlatformException catch (e) {
      throw _error(e);
    }
  }

  static Future<bool> delete({
    required String host,
    required int port,
    required String user,
    required String password,
    required String name,
  }) async {
    _setup();
    try {
      return await _channel.invokeMethod<bool>(
              'delete', _args(host, port, user, password, {'name': name})) ??
          false;
    } on PlatformException catch (e) {
      throw _error(e);
    }
  }
}
