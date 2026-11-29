import 'dart:convert';
import 'dart:ui' show Offset;

import 'package:shared_preferences/shared_preferences.dart';

/// One thing seen on the flat view of a circuit board: a mounting hole, a connector, a component.
class BoardPart {
  const BoardPart(this.id, this.label, this.kind, this.round, this.x0, this.y0,
      this.x1, this.y1);

  final String id, label;

  /// `hole`, `connector`, `component` or `outline`.
  final String kind;
  final bool round;

  /// Corners in the board's frame, 0..1: x from the left edge to the right, y from the BACK edge (0) to the FRONT edge (1),
  /// the board seen from above with the front toward the bottom of the drawing.
  final double x0, y0, x1, y1;

  factory BoardPart.fromJson(Map<String, dynamic> j) {
    double d(String k) => ((j[k] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0);
    return BoardPart(
      (j['id'] ?? '').toString(),
      (j['label'] ?? '').toString(),
      (j['kind'] ?? 'component').toString(),
      j['shape'] == 'circle',
      d('x0'),
      d('y0'),
      d('x1'),
      d('y1'),
    );
  }
}

/// What a dimension is, so that a picture of it can be drawn when it cannot be shown on the flat view of the board: the kind of
/// dimension (`diameter`, `width`, `length`, `height`, `thickness`, `depth`, `distance`), what it is the dimension of (`hole`,
/// `connector`, `board`, `slot`, `wall`, `box`) and which jaws of the caliper to use (`outer`, `inner`, `depth`).
class MeasureFigure {
  const MeasureFigure(this.kind, this.shape, this.jaws);
  final String kind, shape, jaws;

  static MeasureFigure? tryParse(Object? j) {
    if (j is! Map) return null;
    final k = '${j['kind'] ?? ''}', s = '${j['shape'] ?? ''}', w = '${j['jaws'] ?? ''}';
    if (k.isEmpty) return null;
    return MeasureFigure(k, s.isEmpty ? 'box' : s, w.isEmpty ? 'outer' : w);
  }
}

/// A dimension to measure, drawn as an arrow on the flat view.
class MeasureArrow {
  const MeasureArrow(this.a, this.b);
  final Offset a, b;
}

/// The flat view of the board the assistant draws before asking for measures: its proportions and what is on it.
class BoardLayout {
  const BoardLayout(this.aspect, this.parts);

  /// Depth divided by width of the board (taller than wide > 1).
  final double aspect;
  final List<BoardPart> parts;

  static BoardLayout? tryParse(Object? j) {
    if (j is! Map<String, dynamic>) return null;
    final a = (j['aspect'] as num?)?.toDouble();
    if (a == null || a <= 0.05 || a > 20) return null;
    return BoardLayout(a, [
      for (final p in (j['parts'] as List? ?? const []))
        if (p is Map<String, dynamic>) BoardPart.fromJson(p)
    ]);
  }
}

/// A box project kept on the phone: its name, the whole conversation and the plan so far.
class BoxProject {
  BoxProject({
    required this.id,
    required this.name,
    required this.updatedAt,
    this.history = const [],
    this.log = const [],
    this.lastReply,
    this.spec,
    this.model,
    this.spent = 0,
  });

  final String id;
  String name;
  DateTime updatedAt;

  /// The turns sent back to the model each time ({role, content}).
  List<Map<String, dynamic>> history;

  /// The bubbles of the chat: {u: from the user, t: text, p: number of photos}.
  List<Map<String, dynamic>> log;

  /// The last answer of the model (JSON text), to bring back its questions and the flat view.
  String? lastReply;
  Map<String, dynamic>? spec;
  String? model;
  double spent;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'updatedAt': updatedAt.toIso8601String(),
        'history': history,
        'log': log,
        if (lastReply != null) 'last': lastReply,
        if (spec != null) 'spec': spec,
        if (model != null) 'model': model,
        'spent': spent,
      };

  factory BoxProject.fromJson(Map<String, dynamic> j) => BoxProject(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? 'Boite',
        updatedAt:
            DateTime.tryParse(j['updatedAt'] as String? ?? '') ?? DateTime.now(),
        history: [
          for (final h in (j['history'] as List? ?? const []))
            Map<String, dynamic>.from(h as Map)
        ],
        log: [
          for (final l in (j['log'] as List? ?? const []))
            Map<String, dynamic>.from(l as Map)
        ],
        lastReply: j['last'] as String?,
        spec: j['spec'] == null
            ? null
            : Map<String, dynamic>.from(j['spec'] as Map),
        model: j['model'] as String?,
        spent: (j['spent'] as num?)?.toDouble() ?? 0,
      );
}

/// The saved box projects, newest first (SharedPreferences).
class BoxProjectStore {
  static const _key = 'box_projects';

  static Future<List<BoxProject>> load() async {
    final raw =
        (await SharedPreferences.getInstance()).getStringList(_key) ?? const [];
    final out = <BoxProject>[];
    for (final s in raw) {
      try {
        out.add(BoxProject.fromJson(jsonDecode(s) as Map<String, dynamic>));
      } catch (_) {
        // a damaged entry must not hide the others
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  /// Adds the project, or replaces the one with the same id.
  static Future<void> save(BoxProject p) async {
    p.updatedAt = DateTime.now();
    final all = await load();
    final next = [p, ...all.where((e) => e.id != p.id)];
    await (await SharedPreferences.getInstance()).setStringList(
        _key, [for (final e in next) jsonEncode(e.toJson())]);
  }

  static Future<void> delete(String id) async {
    final all = await load();
    await (await SharedPreferences.getInstance()).setStringList(_key, [
      for (final e in all)
        if (e.id != id) jsonEncode(e.toJson())
    ]);
  }

  /// A name made from the first thing the user said: "Une boite pour un ESP32 DevKit" -> "ESP32 DevKit".
  static String autoName(String firstMessage) {
    var t = firstMessage.trim().split('\n').first;
    // take off, one after the other, the words that only say "I want a box for": the rest is the name
    final lead = [
      RegExp(r'^(je veux|je voudrais|j\x27aimerais|fais[- ]moi|fabrique[- ]moi|fabrique|fais|faire)\s+',
          caseSensitive: false),
      RegExp(r'^(une|un|des|la|le)\s+', caseSensitive: false),
      RegExp(r'^(bo[iî]te|bo[iî]tier|boitier|bo[iî]te)\s+(pour|de|d\x27|a|à)\s*',
          caseSensitive: false),
      RegExp(r'^(un|une|mon|ma|mes|le|la|l\x27|les)\s*', caseSensitive: false),
    ];
    for (final r in lead) {
      t = t.replaceFirst(r, '');
    }    t = t.trim();
    if (t.isEmpty) return 'Boite';
    if (t.length > 28) t = '${t.substring(0, 28).trim()}...';
    return t[0].toUpperCase() + t.substring(1);
  }
}

/// A title for the caliper's screen: plain ASCII, 16 characters at most ("Boite ESP32").
String caliperTitle(String name) {
  const from = 'àâäéèêëîïôöùûüçÀÂÄÉÈÊËÎÏÔÖÙÛÜÇ';
  const to = 'aaaeeeeiioouuucAAAEEEEIIOOUUUC';
  final b = StringBuffer();
  for (final r in name.runes) {
    final ch = String.fromCharCode(r);
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  final t = b.toString().replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
  return t.isEmpty ? 'Boite' : (t.length > 16 ? t.substring(0, 16) : t);
}
