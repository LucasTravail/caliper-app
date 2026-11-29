import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How a Bambu Lab printer's menus are laid out (the steps to switch the LAN mode on differ a little).
enum BambuFamily { x1, p1, a1, h2, p2 }

class BambuModel {
  const BambuModel(this.id, this.label, this.family,
      {this.bedX = 256, this.bedY = 256, this.maxZ = 256, this.maxNozzle = 300});
  final String id, label;
  final BambuFamily family;

  /// Size of the build plate (mm) and the hottest nozzle temperature the printer takes.
  final double bedX, bedY, maxZ, maxNozzle;

  /// P1 printers have a small screen driven with buttons, the others a touch screen.
  bool get touch => family != BambuFamily.p1;
}

const List<BambuModel> bambuModels = [
  BambuModel('x1c', 'X1 Carbon', BambuFamily.x1),
  BambuModel('x1e', 'X1E', BambuFamily.x1, maxNozzle: 320),
  BambuModel('p1s', 'P1S', BambuFamily.p1),
  BambuModel('p1p', 'P1P', BambuFamily.p1),
  BambuModel('a1', 'A1', BambuFamily.a1),
  BambuModel('a1m', 'A1 mini', BambuFamily.a1, bedX: 180, bedY: 180, maxZ: 180),
  BambuModel('h2s', 'H2S', BambuFamily.h2,
      bedX: 340, bedY: 320, maxZ: 340, maxNozzle: 350),
  BambuModel('h2d', 'H2D', BambuFamily.h2,
      bedX: 350, bedY: 320, maxZ: 325, maxNozzle: 350),
  BambuModel('p2s', 'P2S', BambuFamily.p2),
];
BambuModel bambuModelById(String? id) =>
    bambuModels.firstWhere((m) => m.id == id, orElse: () => bambuModels.first);

/// What the user typed to reach the printer (the access code is kept apart, in the secure storage).
class BambuPrinter {
  const BambuPrinter(
      {required this.modelId, required this.ip, required this.serial});

  final String modelId, ip, serial;

  BambuModel get model => bambuModelById(modelId);

  Map<String, dynamic> toJson() => {'model': modelId, 'ip': ip, 'serial': serial};

  factory BambuPrinter.fromJson(Map<String, dynamic> j) => BambuPrinter(
        modelId: (j['model'] ?? 'x1c').toString(),
        ip: (j['ip'] ?? '').toString(),
        serial: (j['serial'] ?? '').toString(),
      );
}

// ---- checks on what is typed ----

/// An IPv4 address like 192.168.1.42.
bool validIp(String s) {
  final p = s.trim().split('.');
  if (p.length != 4) return false;
  for (final x in p) {
    final n = int.tryParse(x);
    if (n == null || n < 0 || n > 255 || x.length > 3) return false;
  }
  return true;
}

/// The access code shown on the printer: 8 letters and digits.
bool validAccessCode(String s) => RegExp(r'^[A-Za-z0-9]{8}$').hasMatch(s.trim());

/// A serial number: 15 letters and digits (printed on the printer's label and shown in its settings).
bool validSerial(String s) => RegExp(r'^[A-Za-z0-9]{15}$').hasMatch(s.trim());

// ---- the messages ----

String reportTopic(String serial) => 'device/$serial/report';
String requestTopic(String serial) => 'device/$serial/request';

/// Asks the printer for its whole state (the P1 and A1 only send what changed unless asked).
String pushAllMessage() => jsonEncode({
      'pushing': {'sequence_id': '1', 'command': 'pushall', 'version': 1, 'push_target': 1}
    });

/// What the printer says it is doing, merged from its reports (a report holds only what changed).
class PrinterStatus {
  const PrinterStatus({
    this.state,
    this.percent,
    this.nozzle,
    this.nozzleTarget,
    this.bed,
    this.bedTarget,
    this.remainingMin,
    this.job,
    this.layer,
    this.totalLayers,
    this.wifi,
  });

  /// `IDLE`, `PREPARE`, `RUNNING`, `PAUSE`, `FINISH` or `FAILED`.
  final String? state;
  final int? percent;
  final double? nozzle, nozzleTarget, bed, bedTarget;
  final int? remainingMin, layer, totalLayers;
  final String? job, wifi;

  /// In French, for the screen.
  String get stateText => switch (state) {
        'IDLE' => 'Au repos',
        'PREPARE' => 'Prepare l\'impression',
        'RUNNING' => 'Imprime',
        'PAUSE' => 'En pause',
        'FINISH' => 'Termine',
        'FAILED' => 'Echec',
        null => 'En attente',
        _ => state!,
      };

  bool get printing => state == 'RUNNING' || state == 'PREPARE';

  /// This status with the fields of [report] (the `print` object of a message) replacing the old ones.
  PrinterStatus merged(Map<String, dynamic> report) {
    // numbers come as numbers or as text depending on the printer and its firmware
    double? d(String k) {
      final v = report[k];
      return v is num ? v.toDouble() : double.tryParse('$v');
    }

    int? i(String k) {
      final v = report[k];
      return v is num ? v.toInt() : int.tryParse('$v');
    }
    String? s(String k) {
      final v = report[k];
      return v is String && v.isNotEmpty ? v : null;
    }

    return PrinterStatus(
      state: s('gcode_state') ?? state,
      percent: report.containsKey('mc_percent') ? i('mc_percent') : percent,
      nozzle: report.containsKey('nozzle_temper') ? d('nozzle_temper') : nozzle,
      nozzleTarget: report.containsKey('nozzle_target_temper')
          ? d('nozzle_target_temper')
          : nozzleTarget,
      bed: report.containsKey('bed_temper') ? d('bed_temper') : bed,
      bedTarget: report.containsKey('bed_target_temper')
          ? d('bed_target_temper')
          : bedTarget,
      remainingMin: report.containsKey('mc_remaining_time')
          ? i('mc_remaining_time')
          : remainingMin,
      job: s('subtask_name') ?? job,
      layer: report.containsKey('layer_num') ? i('layer_num') : layer,
      totalLayers: report.containsKey('total_layer_num')
          ? i('total_layer_num')
          : totalLayers,
      wifi: s('wifi_signal') ?? wifi,
    );
  }

  /// The `print` object of a raw message, or null if it is another kind of message.
  static Map<String, dynamic>? printPart(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is Map && j['print'] is Map) {
        return Map<String, dynamic>.from(j['print'] as Map);
      }
    } catch (_) {}
    return null;
  }
}

// ---- keeping the printer ----

/// The printer the user set up: its details in the preferences, its access code in the phone's secure storage.
class PrinterStore {
  static const _key = 'bambu_printer';
  static const _codeKey = 'bambu_access_code';
  static const _secure = FlutterSecureStorage();

  static Future<BambuPrinter?> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return null;
    try {
      return BambuPrinter.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> code() async {
    final v = await _secure.read(key: _codeKey);
    return (v == null || v.isEmpty) ? null : v;
  }

  static Future<void> save(BambuPrinter p, String code) async {
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(p.toJson()));
    await _secure.write(key: _codeKey, value: code.trim());
  }

  static Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(_key);
    await _secure.delete(key: _codeKey);
  }
}
