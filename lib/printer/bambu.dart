import 'dart:convert';

import 'package:flutter/painting.dart' show Color;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How a Bambu Lab printer's menus are laid out (the steps to switch the LAN mode on differ a little).
enum BambuFamily { x1, p1, a1, h2, p2 }

class BambuModel {
  const BambuModel(this.id, this.label, this.family,
      {this.bedX = 256,
      this.bedY = 256,
      this.maxZ = 256,
      this.maxNozzle = 300});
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

  Map<String, dynamic> toJson() =>
      {'model': modelId, 'ip': ip, 'serial': serial};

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
bool validAccessCode(String s) =>
    RegExp(r'^[A-Za-z0-9]{8}$').hasMatch(s.trim());

/// A serial number: 15 letters and digits (printed on the printer's label and shown in its settings).
bool validSerial(String s) => RegExp(r'^[A-Za-z0-9]{15}$').hasMatch(s.trim());

// ---- the messages ----

String reportTopic(String serial) => 'device/$serial/report';
String requestTopic(String serial) => 'device/$serial/request';

/// Asks the printer for its whole state (the P1 and A1 only send what changed unless asked).
String pushAllMessage() => jsonEncode({
      'pushing': {
        'sequence_id': '1',
        'command': 'pushall',
        'version': 1,
        'push_target': 1
      }
    });

/// A filament slot of the AMS (or the external spool), as the printer reports it.
class AmsTray {
  const AmsTray({
    required this.amsId,
    required this.slot,
    this.type = '',
    this.brand = '',
    this.colorHex = '',
    this.infoIdx = '',
    this.remain,
    this.tempMin,
    this.tempMax,
  });

  /// Which AMS (0 for the first; 128 and up for an AMS HT) and which slot in it (0 to 3). The external spool is 254 / 254.
  final int amsId, slot;

  /// `PLA`, `PETG`... empty when the slot has no filament.
  final String type, brand;

  /// The colour as `RRGGBB` (empty if unknown), and the printer's reference of the filament (`GFA00`...).
  final String colorHex, infoIdx;

  /// What is left on the spool, in percent, and the temperatures the filament accepts.
  final int? remain;
  final double? tempMin, tempMax;

  bool get empty => type.trim().isEmpty;
  bool get external => amsId == 254;

  /// The number the printer uses for this slot over all the AMS: AMS number x 4 + slot.
  int get globalIndex => external ? 254 : amsId * 4 + slot;

  /// "AMS 1 - emplacement 3", or "Bobine externe".
  String get where => external
      ? 'Bobine externe'
      : 'AMS ${amsId >= 128 ? 'HT' : amsId + 1}  -  emplacement ${slot + 1}';

  Color? get color => colorHex.length == 6
      ? Color(0xFF000000 | int.parse(colorHex, radix: 16))
      : null;

  static AmsTray fromJson(int amsId, Map<String, dynamic> j) {
    double? d(String k) => double.tryParse('${j[k]}');
    final c = '${j['tray_color'] ?? ''}'.toUpperCase();
    return AmsTray(
      amsId: amsId,
      slot: int.tryParse('${j['id']}') ?? 0,
      type: '${j['tray_type'] ?? ''}',
      brand: '${j['tray_sub_brands'] ?? ''}',
      colorHex: c.length >= 6 && RegExp(r'^[0-9A-F]+$').hasMatch(c)
          ? c.substring(0, 6)
          : '',
      infoIdx: '${j['tray_info_idx'] ?? ''}',
      remain: j['remain'] is num
          ? (j['remain'] as num).toInt()
          : int.tryParse('${j['remain']}'),
      tempMin: d('nozzle_temp_min'),
      tempMax: d('nozzle_temp_max'),
    );
  }
}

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
    this.trays = const [],
    this.external,
    this.trayNow,
    this.printError,
    this.sdCard,
    this.subtaskId,
    this.nozzleDiameter,
  });

  /// `IDLE`, `PREPARE`, `RUNNING`, `PAUSE`, `FINISH` or `FAILED`.
  final String? state;
  final int? percent;
  final double? nozzle, nozzleTarget, bed, bedTarget;
  final int? remainingMin, layer, totalLayers;
  final String? job, wifi;

  /// The filament slots of the AMS (empty ones included), the external spool, and the slot in use.
  final List<AmsTray> trays;
  final AmsTray? external;
  final int? trayNow;

  /// The printer's error code, 0 or null when all is well.
  final int? printError;

  /// Whether the printer says it has an SD card (false: none, files cannot be sent to it); null when it did not say.
  final bool? sdCard;

  /// The identifier of the last job (needed to clear an error).
  final String? subtaskId;

  /// The diameter of the nozzle fitted (mm), as the printer reports it (0.4, 0.6, 0.8...).
  final double? nozzleDiameter;

  /// The slots that hold a filament, plus the external spool if it holds one.
  List<AmsTray> get loaded => [
        for (final t in trays)
          if (!t.empty) t,
        if (external != null && !external!.empty) external!,
      ];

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

    // the AMS: units with their slots, kept by (unit, slot) so that a partial report only changes what it names
    var nextTrays = trays;
    var nextNow = trayNow;
    final ams = report['ams'];
    if (ams is Map) {
      final units = ams['ams'];
      if (units is List) {
        final byKey = {for (final t in trays) (t.amsId, t.slot): t};
        for (final u in units) {
          if (u is! Map) continue;
          final id = int.tryParse('${u['id']}') ?? 0;
          final list = u['tray'];
          if (list is! List) continue;
          for (final t in list) {
            if (t is! Map) continue;
            final tray = AmsTray.fromJson(id, Map<String, dynamic>.from(t));
            byKey[(tray.amsId, tray.slot)] = tray;
          }
        }
        nextTrays = byKey.values.toList()
          ..sort((a, b) => a.globalIndex.compareTo(b.globalIndex));
      }
      if (ams.containsKey('tray_now'))
        nextNow = int.tryParse('${ams['tray_now']}');
    }
    var nextExternal = external;
    final vt = report['vt_tray'];
    if (vt is Map) {
      final t = AmsTray.fromJson(254, Map<String, dynamic>.from(vt));
      nextExternal = AmsTray(
          amsId: 254,
          slot: 254,
          type: t.type,
          brand: t.brand,
          colorHex: t.colorHex,
          infoIdx: t.infoIdx,
          remain: t.remain,
          tempMin: t.tempMin,
          tempMax: t.tempMax);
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
      trays: nextTrays,
      external: nextExternal,
      trayNow: nextNow,
      printError:
          report.containsKey('print_error') ? i('print_error') : printError,
      sdCard: report['sdcard'] is bool ? report['sdcard'] as bool : sdCard,
      subtaskId: s('subtask_id') ?? subtaskId,
      nozzleDiameter: d('nozzle_diameter') ?? nozzleDiameter,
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
    await (await SharedPreferences.getInstance())
        .setString(_key, jsonEncode(p.toJson()));
    await _secure.write(key: _codeKey, value: code.trim());
  }

  static Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(_key);
    await _secure.delete(key: _codeKey);
  }
}
