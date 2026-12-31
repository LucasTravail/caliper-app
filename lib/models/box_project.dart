import 'dart:convert';
import 'dart:ui' show Offset;

import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_versions.dart' show aiFirstVersion, aiVersionsSince, versionsLabel;
import 'jetons.dart' show jetonsFor;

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

/// A shape of a drawing the assistant makes of the thing to measure, on a canvas 200 wide and 100 high (y down):
/// `rect` and `ellipse` fill the box (x1,y1)-(x2,y2) (`round`: rounded corners), `line` goes from (x1,y1) to (x2,y2).
class DrawnShape {
  const DrawnShape(this.type, this.x1, this.y1, this.x2, this.y2,
      {this.round = false, this.fill = false});
  final String type;
  final double x1, y1, x2, y2;
  final bool round, fill;
}

/// What the assistant draws for one dimension: the object seen from the side that shows it, and the dimension arrow.
class FigureDrawing {
  const FigureDrawing(this.shapes, this.dim, this.caption);
  final List<DrawnShape> shapes;

  /// The arrow of the dimension, (x1,y1) to (x2,y2).
  final DrawnShape dim;
  final String caption;

  /// "ellipse 60 5 140 95; ellipse 90 35 110 65 fill; dim 60 50 140 50; cap vu du bout"
  static FigureDrawing? tryParse(Object? j) {
    if (j is! String || j.trim().isEmpty) return null;
    double? n(String v) {
      final x = double.tryParse(v);
      return x != null && x.isFinite ? x.clamp(-20, 220).toDouble() : null;
    }

    final shapes = <DrawnShape>[];
    DrawnShape? dim;
    var caption = '';
    for (final part in j.split(';')) {
      final w = part.trim().split(RegExp(r'[\s,]+'));
      final t = w.removeAt(0);
      if (t == 'cap') {
        caption = w.join(' ');
        continue;
      }
      if (!const ['rect', 'ellipse', 'line', 'dim'].contains(t) || w.length < 4)
        continue;
      final a = [for (final v in w.take(4)) n(v)];
      if (a.contains(null)) continue;
      final flags = w.skip(4);
      final h = DrawnShape(t == 'dim' ? 'line' : t, a[0]!, a[1]!, a[2]!, a[3]!,
          round: flags.contains('round'), fill: flags.contains('fill'));
      if (t == 'dim') {
        dim = h;
      } else if (shapes.length < 30) {
        shapes.add(h);
      }
    }
    if (dim == null || shapes.isEmpty) return null;
    return FigureDrawing(shapes, dim, caption);
  }
}

/// What a dimension is, so that a picture of it can be drawn when it cannot be shown on the flat view of the board: the kind of
/// dimension (`diameter`, `width`, `length`, `height`, `thickness`, `depth`, `distance`), what it is the dimension of (`hole`,
/// `connector`, `board`, `slot`, `wall`, `box`) and which jaws of the caliper to use (`outer`, `inner`, `depth`). The assistant can
/// also make its own [drawing] of the object (a pen seen end-on for its diameter, from the side for its length...).
class MeasureFigure {
  const MeasureFigure(this.kind, this.shape, this.jaws,
      [this.drawing, this.ctx = '']);
  final String kind, shape, jaws;

  /// What the dimension belongs to when it matters for the picture (`motor`).
  final String ctx;
  final FigureDrawing? drawing;

  /// A map (older saved conversations) or "diameter hole outer | ellipse ...; dim ...; cap ..." as the assistant writes it.
  static MeasureFigure? tryParse(Object? j) {
    if (j is String) {
      final bar = j.indexOf('|');
      final head =
          (bar < 0 ? j : j.substring(0, bar)).trim().split(RegExp(r'\s+'));
      if (head.isEmpty || head.first.isEmpty) return null;
      return MeasureFigure(
          head.first,
          head.length > 1 ? head[1] : 'box',
          head.length > 2 ? head[2] : 'outer',
          bar < 0 ? null : FigureDrawing.tryParse(j.substring(bar + 1)),
          head.length > 3 ? head[3] : '');
    }
    if (j is! Map) return null;
    final k = '${j['kind'] ?? ''}',
        s = '${j['shape'] ?? ''}',
        w = '${j['jaws'] ?? ''}';
    if (k.isEmpty) return null;
    return MeasureFigure(k, s.isEmpty ? 'box' : s, w.isEmpty ? 'outer' : w,
        FigureDrawing.tryParse(j['drawing']));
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
    this.solid,
    this.model,
    this.spent = 0,
    this.thumb,
    this.cadCode,
    this.partNames = const [],
    this.partTris = const [],
    this.colors = const [],
    this.partRef = const [],
    this.aiVersions = const [],
    this.aiPinned,
    this.redoOf,
  });

  /// CAO par IA: the versions of the AI that answered ("Vernier 0.2"), in the order they first did. Empty for a project
  /// saved before they were noted: see [aiLabel].
  List<String> aiVersions;

  /// The version of the AI this project always asks for ("0.1"), when it was made again with another version to compare
  /// (developer mode); null: the one in service.
  String? aiPinned;

  /// The name of the project this one was made again from.
  String? redoOf;

  /// What the AI cost on this project, in jetons: the sum of its answers (as each one was counted).
  int get jetons {
    var n = 0;
    for (final l in log) {
      if (l['u'] != true) n += jetonsFor((l['c'] as num?)?.toDouble() ?? 0);
    }
    return n == 0 ? jetonsFor(spent) : n;
  }

  /// What to show: "Vernier 0.2", "Vernier 0.1 puis 0.2"; for an AI project from before the versions were noted, the first
  /// version; empty when it is not an AI project.
  String get aiLabel {
    if (aiVersions.isNotEmpty) return versionsLabel(aiVersions);
    if (cadCode != null && updatedAt.isBefore(aiVersionsSince)) return aiFirstVersion;
    return '';
  }

  /// CAO par IA: the colours of the elements, as runs (number of triangles, 0xAARRGGBB or 0), in the order of the STL.
  List<int> colors;

  /// Which pieces are the real object the part is built on (shown, not exported).
  List<bool> partRef;

  /// CAO par IA: the names of the pieces and how many triangles each has in the STL (in order).
  List<String> partNames;
  List<int> partTris;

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

  /// The free-form part (text of shapes), when the project is not a box.
  String? solid;
  String? model;
  double spent;

  /// A small picture (PNG, base64) of the 3D part, for the library.
  String? thumb;

  /// The CadQuery code of the part when the project comes from "CAO par IA" (its STL and STEP are files, see CadFiles).
  String? cadCode;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'updatedAt': updatedAt.toIso8601String(),
        'history': history,
        'log': log,
        if (lastReply != null) 'last': lastReply,
        if (spec != null) 'spec': spec,
        if (solid != null) 'solid': solid,
        if (model != null) 'model': model,
        'spent': spent,
        if (thumb != null) 'thumb': thumb,
        if (cadCode != null) 'cad': cadCode,
        if (partNames.isNotEmpty) 'pn': partNames,
        if (partTris.isNotEmpty) 'pt': partTris,
        if (colors.isNotEmpty) 'pc': colors,
        if (partRef.contains(true)) 'pf': partRef,
        if (aiVersions.isNotEmpty) 'av': aiVersions,
        if (aiPinned != null) 'ap': aiPinned,
        if (redoOf != null) 'ro': redoOf,
      };

  factory BoxProject.fromJson(Map<String, dynamic> j) => BoxProject(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? 'Boite',
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '') ??
            DateTime.now(),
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
        solid: j['solid'] as String?,
        model: j['model'] as String?,
        spent: (j['spent'] as num?)?.toDouble() ?? 0,
        thumb: j['thumb'] as String?,
        cadCode: j['cad'] as String?,
        partNames: [for (final n in (j['pn'] as List? ?? const [])) '$n'],
        partTris: [
          for (final n in (j['pt'] as List? ?? const [])) (n as num).toInt()
        ],
        partRef: [for (final b in (j['pf'] as List? ?? const [])) b == true],
        colors: [
          for (final n in (j['pc'] as List? ?? const [])) (n as num).toInt()
        ],
        aiVersions: [for (final n in (j['av'] as List? ?? const [])) '$n'],
        aiPinned: j['ap'] as String?,
        redoOf: j['ro'] as String?,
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
    await (await SharedPreferences.getInstance())
        .setStringList(_key, [for (final e in next) jsonEncode(e.toJson())]);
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
      RegExp(
          r'^(je veux|je voudrais|j\x27aimerais|fais[- ]moi|fabrique[- ]moi|fabrique|fais|faire)\s+',
          caseSensitive: false),
      RegExp(r'^(une|un|des|la|le)\s+', caseSensitive: false),
      RegExp(
          r'^(bo[iî]te|bo[iî]tier|boitier|bo[iî]te)\s+(pour|de|d\x27|a|à)\s*',
          caseSensitive: false),
      RegExp(r'^(un|une|mon|ma|mes|le|la|l\x27|les)\s*', caseSensitive: false),
    ];
    for (final r in lead) {
      t = t.replaceFirst(r, '');
    }
    t = t.trim();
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
