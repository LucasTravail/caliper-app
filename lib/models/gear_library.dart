import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'gear.dart';

/// A gear the user kept: its name, its geometry and when it was saved.
class SavedGear {
  const SavedGear(
      {required this.id,
      required this.name,
      required this.spec,
      required this.savedAt,
      this.source = ''});

  final String id;
  final String name;
  final GearSpec spec;
  final DateTime savedAt;

  /// "photo" (recognised by the AI) or "classification".
  final String source;

  SavedGear renamed(String n) =>
      SavedGear(id: id, name: n, spec: spec, savedAt: savedAt, source: source);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'spec': spec.toJson(),
        'savedAt': savedAt.toIso8601String(),
        'source': source,
      };

  factory SavedGear.fromJson(Map<String, dynamic> j) => SavedGear(
        id: j['id'] as String,
        name: j['name'] as String,
        spec: GearSpec.fromJson(j['spec'] as Map<String, dynamic>),
        savedAt:
            DateTime.tryParse(j['savedAt'] as String? ?? '') ?? DateTime.now(),
        source: (j['source'] as String?) ?? '',
      );

  /// A name made from the gear itself, for when the user did not type one: "Helicoidal Z25 m2".
  static String autoName(GearSpec s) {
    final m = s.mn == s.mn.roundToDouble()
        ? s.mn.toStringAsFixed(0)
        : s.mn.toString();
    return '${s.beta == 0 ? 'Droit' : 'Helicoidal'} Z${s.z} m$m';
  }
}

/// The user's saved gears, kept on the phone (SharedPreferences), newest first.
class GearStore {
  static const _key = 'saved_gears';

  static Future<List<SavedGear>> load() async {
    final raw =
        (await SharedPreferences.getInstance()).getStringList(_key) ?? const [];
    final out = <SavedGear>[];
    for (final s in raw) {
      try {
        out.add(SavedGear.fromJson(jsonDecode(s) as Map<String, dynamic>));
      } catch (_) {
        // a damaged entry is skipped rather than blocking the whole list
      }
    }
    out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return out;
  }

  static Future<void> _write(List<SavedGear> all) async {
    await (await SharedPreferences.getInstance())
        .setStringList(_key, [for (final g in all) jsonEncode(g.toJson())]);
  }

  /// Saves a new gear (or replaces the one with the same id) and returns it.
  static Future<SavedGear> save(String name, GearSpec spec,
      {String source = '', String? id}) async {
    final all = await load();
    final g = SavedGear(
      id: id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim().isEmpty ? SavedGear.autoName(spec) : name.trim(),
      spec: spec,
      savedAt: DateTime.now(),
      source: source,
    );
    all.removeWhere((e) => e.id == g.id);
    await _write([g, ...all]);
    return g;
  }

  static Future<void> rename(String id, String name) async {
    final all = await load();
    await _write([
      for (final g in all)
        g.id == id && name.trim().isNotEmpty ? g.renamed(name.trim()) : g
    ]);
  }

  static Future<void> delete(String id) async {
    final all = await load();
    await _write([
      for (final g in all)
        if (g.id != id) g
    ]);
  }
}
