import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_common.dart' show PlateVisionException;
import 'cad_client.dart' show CadServerStore;

/// The AI of "CAO par IA" has a name and versions ("Vernier 0.2"), like a product: each project keeps the versions that
/// answered it, so that two parts made at different times can be told apart, and compared.
const aiName = 'Vernier';

/// The projects saved before the versions were noted were all made by the first version (in service until 31/12/2026 11 h).
final aiVersionsSince = DateTime(2026, 12, 31, 11);
const aiFirstVersion = 'Vernier 0.0';

/// One version of the AI, as the server lists it.
class AiVersion {
  const AiVersion(
      {required this.id,
      required this.name,
      this.date = '',
      this.note = '',
      this.current = false});

  /// "0.2", and its name "Vernier 0.2".
  final String id, name;
  final String date, note;

  /// The one the server uses when none is asked.
  final bool current;

  factory AiVersion.fromJson(Map<String, dynamic> j) => AiVersion(
        id: '${j['id']}',
        name: '${j['name'] ?? '$aiName ${j['id']}'}',
        date: '${j['date'] ?? ''}',
        note: '${j['note'] ?? ''}',
        current: j['current'] == true,
      );

  /// The versions the server offers, oldest first.
  static Future<List<AiVersion>> fetch({http.Client? client}) async {
    final cfg = await CadServerStore.read();
    if (cfg == null) throw PlateVisionException('Serveur CAO non configure.');
    final c = client ?? http.Client();
    try {
      final r = await c.get(
          Uri.parse('${CadServerStore.normalizeUrl(cfg.url)}/ai/versions'),
          headers: {
            'Authorization': 'Bearer ${cfg.token}'
          }).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) {
        throw PlateVisionException(
            'Le serveur ne donne pas ses versions (${r.statusCode}).');
      }
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      return [
        for (final v in (j['versions'] as List? ?? const []))
          if (v is Map) AiVersion.fromJson(Map<String, dynamic>.from(v))
      ];
    } on PlateVisionException {
      rethrow;
    } catch (_) {
      throw PlateVisionException('Serveur injoignable.');
    } finally {
      if (client == null) c.close();
    }
  }
}

/// What the library and the chat show for the versions that made a project: "Vernier 0.2", or "Vernier 0.1 puis 0.2" when
/// it changed along the way. Empty for a project that never had an answer.
String versionsLabel(List<String> names) {
  if (names.isEmpty) return '';
  if (names.length == 1) return names.first;
  final rest = [
    for (final n in names.skip(1))
      n.startsWith('$aiName ') ? n.substring(aiName.length + 1) : n
  ];
  return '${names.first} puis ${rest.join(', ')}';
}

/// The developer mode: tools that are only for working on the app (doing a project again with another version of the AI).
/// Off by default, switched on in "Mon compte", remembered.
class DevMode {
  static const _key = 'dev_mode';
  static final on = ValueNotifier<bool>(false);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    on.value = (await SharedPreferences.getInstance()).getBool(_key) ?? false;
  }

  static Future<void> set(bool v) async {
    on.value = v;
    await (await SharedPreferences.getInstance()).setBool(_key, v);
  }
}
