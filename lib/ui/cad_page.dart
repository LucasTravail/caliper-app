import 'dart:math' as math;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../ai/ai_versions.dart';
import '../ai/cad_background.dart';
import '../ai/cad_client.dart';
import '../ble/caliper_client.dart';
import '../ai/plate_vision.dart' show PlateVisionException;
import '../models/box_project.dart';
import '../models/cad_files.dart';
import '../models/face_pick.dart';
import '../models/mesh_measure.dart';
import '../models/mesh_parts.dart';
import '../models/gear.dart' show GearMesh;
import '../printer/printer_client.dart';
import '../printer/slicer.dart' show SlicePart;
import 'print_page.dart';
import 'dictation.dart';
import 'figure_diagram.dart';
import 'guided_measure.dart';
import 'jetons_ui.dart';
import '../models/jetons.dart';
import 'other_answer.dart';
import 'choice_answer.dart';
import 'gear_details.dart' show safeFileName, shareBytes;
import 'gear_widgets.dart' show GearViewer, ViewLink, renderMeshPng;
import 'linea_brand.dart' show kLineaBlue, kPartColors;
import 'ref_diagram.dart';
import 'library_page.dart' show deleteProjectAsk;
import 'ai_model_picker.dart' show usd;

class _Bubble {
  _Bubble(this.user, this.text,
      [this.photos = 0, this.cost = 0, this.ai, this.details = '']);

  /// The full explanation of an answer, behind a "Details" button (the bubble shows the short summary).
  final String details;
  bool open = false;
  final bool user;
  final String text;
  final int photos;

  /// The version of the AI that wrote this answer ("Vernier 0.2"), null for the user's messages and old answers.
  final String? ai;

  /// What the answer cost (US dollars), 0 for the user's messages.
  final double cost;
}

/// "CAO par IA": the user describes a part (text, voice, photos), the server (Claude + CadQuery) builds it as a real solid.
/// The part can be turned, faces can be picked to say "this one", the chat goes on to change it, and it is kept in the library.
class CadPage extends StatefulWidget {
  const CadPage(
      {super.key,
      this.project,
      this.client,
      this.network,
      this.printer,
      this.draft,
      this.draftPhotos = const [],
      this.viewOnly = false,
      this.viewLink,
      this.aiVersion,
      this.draftName,
      this.redoOf});

  /// Developer mode, "do it again with another version": the version of the AI this new project always asks for ("0.1"),
  /// its name, and the name of the project it is made again from.
  final String? aiVersion, draftName, redoOf;

  /// Only the 3D view of [project] and its tools, on the whole screen (the test bench on PC).
  final bool viewOnly;
  final ViewLink? viewLink;

  /// A request and its photos already filled in (the test bench on PC).
  final String? draft;
  final List<Uint8List> draftPhotos;

  /// The 3D printer, to print the part from here.
  final PrinterClient? printer;

  /// The caliper, to answer the assistant's questions by measuring (without it the values are typed).
  final CaliperClient? client;

  /// A project of the library to carry on.
  final BoxProject? project;

  /// For the tests.
  final http.Client? network;

  @override
  State<CadPage> createState() => _CadPageState();
}

class _CadPageState extends State<CadPage> with WidgetsBindingObserver {
  /// The app is not on the screen (the user went elsewhere): the end of a build is then announced by a notification.
  bool _away = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _away = state != AppLifecycleState.resumed;
  }

  final _input = TextEditingController();
  final _inputScroll = ScrollController();
  final _scroll = ScrollController();

  /// A project opened from the library: the chat shows its last messages, not the first ones (done once the list is laid out).
  bool _endPending = false;
  final _name = TextEditingController();
  final _log = <_Bubble>[];

  /// What the AI cost on this project (US dollars).
  double _spent = 0;
  final _history = <Map<String, dynamic>>[];
  final _photos = <Uint8List>[];

  /// Photos of an object: at least 3 (several angles, so that the assistant can place everything in 3D), 4 at most.
  static const minPhotos = 3, maxPhotos = 4;
  int get _photosMissing =>
      _photos.isEmpty ? 0 : math.max(0, minPhotos - _photos.length);
  final _faces = <FaceInfo>[];
  late final Dictation _dictation;
  String _id = DateTime.now().microsecondsSinceEpoch.toString();

  /// The versions of the AI that answered ("Vernier 0.2"), the one this project always asks for, the project it was redone from.
  final _aiVersions = <String>[];
  String? _pinned, _redoOf;
  bool _nameAuto = true;
  Uint8List? _stl, _step;
  String? _code;
  GearMesh? _mesh, _thumbOf;
  String? _thumb;
  bool _busy = false, _selecting = false;
  Set<int> _faceTris = {};

  /// "Mesurer": what the user touched (up to two things), and whether a tap takes an edge or a face.
  bool _measuring = false;

  /// What a tap takes in the measure mode: a face (by default), an edge, or a face whose area is noted.
  _Pick _pick = _Pick.face;
  bool get _edgeMode => _pick == _Pick.edge;

  /// The faces whose area is shown on the part (A, B, C...).
  final _areas = <MeasureItem>[];

  /// The 3D view takes the whole page (the chat is hidden).
  bool _full = false;
  final _measured = <MeasureItem>[];
  String? _error;
  List<CadQuestion> _questions = [];

  /// The model of the real object the questions are about (each measure is drawn on it); null if the assistant gave none.
  GearMesh? _ref;
  Uint32List?
      _refColors; // the colour of each triangle of the model of the real object (null: none)
  final _answers = <String, TextEditingController>{};
  final _choices = <String, String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dictation = Dictation(
      controller: _input,
      scroll: _inputScroll,
      isMounted: () => mounted,
      onChange: () => setState(() {}),
      onError: (m) {
        if (mounted) setState(() => _error = m);
      },
    );
    final p = widget.project;
    if (p != null) _restore(p);
    if (widget.draft != null) _input.text = widget.draft!;
    _pinned = widget.aiVersion;
    _redoOf = widget.redoOf;
    if (widget.draftName != null) {
      _name.text = widget.draftName!;
      _nameAuto = false;
    }
    _photos.addAll(widget.draftPhotos);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dictation.dispose();
    _input.dispose();
    _inputScroll.dispose();
    _scroll.dispose();
    _name.dispose();
    for (final c in _answers.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ---- keeping the project ----

  Future<void> _restore(BoxProject p) async {
    _id = p.id;
    _name.text = p.name;
    _nameAuto = false;
    _thumb = p.thumb;
    _code = p.cadCode;
    _partNames = p.partNames;
    _partTris = p.partTris;
    _colors = p.colors;
    _partRef = p.partRef;
    _aiVersions.addAll(p.aiVersions);
    _pinned = p.aiPinned;
    _redoOf = p.redoOf;
    _history.addAll(p.history);
    for (final l in p.log) {
      _log.add(_Bubble(
          l['u'] == true,
          (l['t'] ?? '').toString(),
          (l['p'] as num?)?.toInt() ?? 0,
          (l['c'] as num?)?.toDouble() ?? 0,
          l['v'] as String?,
          (l['d'] ?? '').toString()));
    }
    _spent = p.spent;
    final f = await CadFiles.read(p.id);
    if (!mounted) return;
    if (f != null) _show(f.stl, f.step);
    setState(() => _endPending = true);
  }

  void _show(Uint8List stl, Uint8List step) {
    _stl = stl;
    _step = step;
    _mesh = parseBinaryStl(stl);
    _hidden.clear();
    _partsOpen = false;
    _cutting = false;
    _cutPick = false;
    _cutNormal = null;
    if (_cutAxis == 3) _cutAxis = 2;
    _clearFaces();
  }

  Future<void> _save() async {
    final code = _code;
    final stl = _stl, step = _step;
    if (code == null || stl == null || step == null) return;
    if (_name.text.trim().isEmpty) {
      _name.text = _log.isEmpty
          ? 'Piece'
          : BoxProjectStore.autoName(
              _log.firstWhere((b) => b.user, orElse: () => _log.first).text);
    }
    await CadFiles.write(_id, stl, step);
    await BoxProjectStore.save(BoxProject(
      id: _id,
      name: _name.text.trim(),
      updatedAt: DateTime.now(),
      history: _history,
      log: [
        for (final b in _log)
          {
            'u': b.user,
            't': b.text,
            'p': b.photos,
            if (b.cost > 0) 'c': b.cost,
            if (b.ai != null) 'v': b.ai,
            if (b.details.isNotEmpty) 'd': b.details
          }
      ],
      model: 'cad',
      spent: _spent,
      thumb: _thumb,
      cadCode: code,
      partNames: _partNames,
      partTris: _partTris,
      colors: _colors,
      partRef: _partRef,
      aiVersions: _aiVersions,
      aiPinned: _pinned,
      redoOf: _redoOf,
    ));
  }

  /// A small picture of the part for the library, made in the background (the project is saved again with it).
  void _renderThumb() {
    final mesh = _mesh;
    if (mesh == null || identical(mesh, _thumbOf)) return;
    _thumbOf = mesh;
    unawaited(() async {
      final png = await renderMeshPng(mesh);
      if (png == null || !mounted) return;
      _thumb = base64Encode(png);
      await _save();
    }());
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: _name.text);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nom du projet'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('OK')),
        ],
      ),
    );
    if (v == null || v.isEmpty || !mounted) return;
    setState(() {
      _name.text = v;
      _nameAuto = false;
    });
    await _save();
  }

  // ---- faces ----

  void _clearFaces() {
    _selecting = false;
    _measuring = false;
    _measured.clear();
    _faces.clear();
    _faceTris = {};
  }

  // ---- measuring ----

  void _onMeasureTap(int tri, List<double> point) {
    final mesh = _mesh;
    if (mesh == null || !_measuring) return;
    final face = faceAround(mesh, tri);
    if (_pick == _Pick.area) {
      setState(() {
        final at = _areas.indexWhere((m) => m.triangles.contains(tri));
        if (at >= 0) {
          _areas.removeAt(at); // touched again: taken away
        } else if (_areas.length < 8) {
          _areas.add(MeasureItem.face(
              area: face.area,
              planar: face.planar,
              normal: face.normal,
              size: face.size,
              centre: face.centre,
              triangles: face.tris));
        }
        _faceTris = {for (final m in _areas) ...m.triangles};
      });
      return;
    }
    MeasureItem? item;
    if (_edgeMode) {
      item = edgeNear(MeshTopo.of(mesh), face.tris, point);
    } else {
      item = MeasureItem.face(
          area: face.area,
          planar: face.planar,
          normal: face.normal,
          size: face.size,
          centre: face.centre,
          triangles: face.tris,
          cylinder: face.planar ? null : fitCylinder(mesh, face.tris));
    }
    if (item == null) return;
    setState(() {
      if (_measured.length >= 2) _measured.removeAt(0);
      _measured.add(item!);
      _faceTris = {
        for (final m in _measured)
          if (m.isFace) ...m.triangles
      };
    });
  }

  void _measureOverlay(Canvas canvas, Size size,
      Offset Function(double, double, double) project) {
    for (var k = 0; k < _measured.length; k++) {
      final m = _measured[k];
      if (m.isFace) continue;
      final path = Path();
      for (var i = 0; i < m.points.length; i++) {
        final o = project(m.points[i][0], m.points[i][1], m.points[i][2]);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      final color = k == 0 ? const Color(0xFFFFB300) : const Color(0xFF00E5FF);
      canvas.drawPath(
          path,
          Paint()
            ..color = Colors.black
            ..style = PaintingStyle.stroke
            ..strokeWidth = 7
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round);
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round);
    }
    if (_measured.length == 2) {
      final d = measureOf(_measured[0], _measured[1], _kind);
      // the X, Y and Z parts of the dimension, each in its colour, as legs from one end to the other
      if (!d.text.endsWith('°')) {
        var at = d.a;
        for (var q = 0; q < 3; q++) {
          final step = d.b[q] - d.a[q];
          if (step.abs() < 0.01) continue;
          final to = [...at]..[q] = at[q] + step;
          canvas.drawLine(
              project(at[0], at[1], at[2]),
              project(to[0], to[1], to[2]),
              Paint()
                ..color = _axisColors[q]
                ..strokeWidth = 1.6
                ..strokeCap = StrokeCap.round);
          at = to;
        }
      }
      _paintDim(canvas, project, d);
    }
    for (var k = 0; k < _areas.length; k++) {
      final c = _areas[k].centre;
      _paintLabel(canvas, project(c[0], c[1], c[2]),
          '${String.fromCharCode(65 + k)}  ${_areas[k].areaText}');
    }
  }

  /// The colours of the measures: the dimension itself, and its parts along X (red), Y (green) and Z (blue), as in CAD programs.
  static const _dimColor = Color(0xFFF0ABFC);
  static const _axisColors = [
    Color(0xFFFF6B6B),
    Color(0xFF4ADE80),
    Color(0xFF60A5FA)
  ];

  /// A point on the part with its note beside it (the area of a face: « A  123 mm² »).
  void _paintLabel(Canvas canvas, Offset p, String text) {
    canvas.drawCircle(
        p, 5, Paint()..color = Colors.black.withValues(alpha: 0.7));
    canvas.drawCircle(p, 3.5, Paint()..color = const Color(0xFFFFB300));
    final tp = TextPainter(
      text: TextSpan(
          text: text,
          style: const TextStyle(
              color: Colors.black,
              fontSize: 12.5,
              fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
    )..layout();
    final at = p + const Offset(9, -9) - Offset(0, tp.height / 2);
    final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(at.dx - 5, at.dy - 3, tp.width + 10, tp.height + 6),
        const Radius.circular(6));
    canvas.drawRRect(r, Paint()..color = Colors.white);
    canvas.drawRRect(
        r,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1);
    tp.paint(canvas, at);
  }

  /// A dimension drawn on the part, the way a CAD program does: a line with an arrow at each end and the value in a label.
  /// It is projected from 3D at each frame, so it turns with the part.
  void _paintDim(Canvas canvas, Offset Function(double, double, double) project,
      MeasureDim d) {
    const ink = _dimColor;
    final p1 = project(d.a[0], d.a[1], d.a[2]);
    final p2 = project(d.b[0], d.b[1], d.b[2]);
    final v = p2 - p1;
    final len = v.distance;
    final halo = Paint()
      ..color = Colors.black.withValues(alpha: 0.7)
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round;
    final line = Paint()
      ..color = ink
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (final p in [p1, p2]) {
      canvas.drawCircle(
          p, 4.5, Paint()..color = Colors.black.withValues(alpha: 0.7));
      canvas.drawCircle(p, 3, Paint()..color = ink);
    }
    if (len > 12) {
      canvas.drawLine(p1, p2, halo);
      canvas.drawLine(p1, p2, line);
      final u = v / len;
      final n = Offset(-u.dy, u.dx);
      for (final (tip, dir) in [(p1, u), (p2, -u)]) {
        final head = Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(
              tip.dx + dir.dx * 10 + n.dx * 4, tip.dy + dir.dy * 10 + n.dy * 4)
          ..lineTo(
              tip.dx + dir.dx * 10 - n.dx * 4, tip.dy + dir.dy * 10 - n.dy * 4)
          ..close();
        canvas.drawPath(
            head,
            Paint()
              ..color = Colors.black.withValues(alpha: 0.7)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.5);
        canvas.drawPath(head, Paint()..color = ink);
      }
    }
    final tp = TextPainter(
      text: TextSpan(
          text: d.text,
          style: const TextStyle(
              color: Colors.black, fontSize: 13, fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
    )..layout();
    final mid = Offset.lerp(p1, p2, 0.5)!;
    final r = RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: mid, width: tp.width + 12, height: tp.height + 6),
        const Radius.circular(6));
    canvas.drawRRect(r, Paint()..color = ink);
    canvas.drawRRect(
        r,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1);
    tp.paint(canvas, mid - Offset(tp.width / 2, tp.height / 2));
  }

  /// A tool of the 3D view: a small round icon laid on the picture, no bar.
  Widget _tool(IconData icon, String tip, VoidCallback? onTap,
      {bool on = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: IconButton(
        tooltip: tip.isEmpty ? null : tip,
        onPressed: onTap,
        iconSize: 20,
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          backgroundColor:
              on ? scheme.primary : Colors.black.withValues(alpha: 0.35),
          foregroundColor: on ? scheme.onPrimary : Colors.white,
          minimumSize: const Size(36, 36),
          padding: const EdgeInsets.all(6),
        ),
        icon: Icon(icon),
      ),
    );
  }

  void _toggleSelecting() => setState(() {
        _selecting = !_selecting;
        _measuring = false;
        _measured.clear();
        _faceTris = {for (final f in _faces) ...f.tris};
      });

  void _toggleMeasuring() => setState(() {
        _measuring = !_measuring;
        _measured.clear();
        _areas.clear();
        _selecting = false;
        _cutting = false; // one tool at a time: the measure or the section
        _faceTris = _measuring ? {} : {for (final f in _faces) ...f.tris};
      });

  void _stopMeasuring() {
    _measuring = false;
    _measured.clear();
    _areas.clear();
    _faceTris = {for (final f in _faces) ...f.tris};
  }

  void _setPickNow(_Pick p) {
    _pick = p;
    _measured.clear();
    _areas.clear();
    _faceTris = {};
  }

  /// What is written over the bottom of the view: the measures, a short hint, or the size of the part.
  Widget? _viewNote() {
    const style = TextStyle(color: Colors.white, fontSize: 12, height: 1.35);
    final lines = <Widget>[];
    if (_measuring) {
      if (_measured.isEmpty) {
        if (_pick != _Pick.area || _areas.isEmpty) {
          lines.add(Text(
              switch (_pick) {
                _Pick.edge => 'Touchez une arete, puis une 2e pour l\'ecart.',
                _Pick.face => 'Touchez une face, puis une 2e pour l\'ecart.',
                _Pick.area => 'Touchez une face pour noter sa surface.',
              },
              style: style));
        }
      }
      // what was picked, on one line: a dot of its colour and its name (with the diameter of something round)
      String short(MeasureItem m) {
        final r = roundOf(m);
        if (r != null) return '${m.title} Ø${MeasureItem.mm(r.radius * 2)}';
        return _measured.length == 2 || m.lines.isEmpty
            ? m.title
            : '${m.title} : ${m.lines.join(' - ')}';
      }

      if (_measured.isNotEmpty) {
        lines.add(Row(mainAxisSize: MainAxisSize.min, children: [
          for (var k = 0; k < _measured.length; k++) ...[
            if (k > 0) const SizedBox(width: 10),
            Icon(Icons.circle,
                size: 9,
                color:
                    k == 0 ? const Color(0xFFFFB300) : const Color(0xFF00E5FF)),
            const SizedBox(width: 4),
            Flexible(
                child: Text(short(_measured[k]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(fontWeight: FontWeight.w600))),
          ],
        ]));
      }
      if (_measured.length == 2) {
        // the result, short: the distance (in the colour of the dimension on the part), then its parts along X, Y and Z
        final d = measureOf(_measured[0], _measured[1], _kind);
        final angle = d.text.endsWith('°');
        final name = angle
            ? 'Angle'
            : !_choice
                ? 'Distance'
                : switch (_kind) {
                    MeasureKind.centre => 'Entraxe',
                    MeasureKind.min => 'Mini',
                    MeasureKind.max => 'Maxi',
                  };
        lines.add(Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Wrap(spacing: 10, children: [
            Text('$name ${d.text}',
                style: style.copyWith(
                    color: _dimColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800)),
            if (!angle)
              for (var q = 0; q < 3; q++)
                if ((d.b[q] - d.a[q]).abs() >= 0.01)
                  Text('${'XYZ'[q]} ${MeasureItem.mm((d.b[q] - d.a[q]).abs())}',
                      style: style.copyWith(
                          color: _axisColors[q],
                          fontSize: 13,
                          fontWeight: FontWeight.w700)),
          ]),
        ));
      }
    } else if (_selecting && _faces.isEmpty) {
      lines.add(const Text(
          'Touchez les faces concernees, puis ecrivez ce que vous voulez.',
          style: style));
    } else if (_cutting && _cutPick) {
      lines.add(const Text('Touchez la face a suivre.', style: style));
    } else if (_mesh != null && meshBox(_mesh!).length == 3) {
      lines.add(Text(
          '${meshBox(_mesh!).map((v) => v.toStringAsFixed(1)).join(' x ')} mm',
          style: style.copyWith(color: Colors.white70)));
    }
    if (lines.isEmpty) return null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(10)),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: lines),
    );
  }

  final _viewKey = GlobalKey();

  /// Several pieces: the ones not shown, and whether the list of pieces (the eye) is open.
  final _hidden = <int>{};
  bool _partsOpen = false;

  /// The section: on or off, its direction (0 X, 1 Y, 2 Z, 3 parallel to a face chosen on the part), where (0..1 across the part)
  /// and which side is kept.
  bool _cutting = false;
  int _cutAxis = 2;
  double _cutAt = 0.5;
  bool _cutFlip = false;

  /// Face mode: waiting for a tap on a face, the normal of the chosen face (length 1) and the part's extent along it (mm).
  bool _cutPick = false;
  List<double>? _cutNormal;
  (double, double) _faceRange = (0, 0);

  void _onCutFace(int tri) {
    final mesh = _mesh;
    if (mesh == null || tri < 0 || tri >= mesh.count) return;
    final v = mesh.tris, k = tri * 9;
    final ax = v[k + 3] - v[k],
        ay = v[k + 4] - v[k + 1],
        az = v[k + 5] - v[k + 2];
    final bx = v[k + 6] - v[k],
        by = v[k + 7] - v[k + 1],
        bz = v[k + 8] - v[k + 2];
    final nx = ay * bz - az * by,
        ny = az * bx - ax * bz,
        nz = ax * by - ay * bx;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (l < 1e-12) return;
    final n = [nx / l, ny / l, nz / l];
    var lo = double.infinity, hi = -double.infinity;
    for (var i = 0; i < mesh.count * 3; i++) {
      final d = n[0] * v[i * 3] + n[1] * v[i * 3 + 1] + n[2] * v[i * 3 + 2];
      if (d < lo) lo = d;
      if (d > hi) hi = d;
    }
    setState(() {
      _cutNormal = n;
      _faceRange = (lo, hi);
      _cutAt = 0.5;
      _cutPick = false;
    });
  }

  /// The direction of the section (length 1) and the part's extent along it; null: a face is still to be chosen.
  (List<double>, double, double)? _cutDir(GearMesh mesh) {
    if (_cutAxis == 3) {
      final n = _cutNormal;
      return n == null ? null : (n, _faceRange.$1, _faceRange.$2);
    }
    final r = _range(mesh);
    return (
      [for (var a = 0; a < 3; a++) a == _cutAxis ? 1.0 : 0.0],
      r[_cutAxis * 2],
      r[_cutAxis * 2 + 1]
    );
  }

  static final _ranges = Expando<List<double>>();

  /// The smallest and biggest coordinate of the part on each axis (mm): [minX, maxX, minY, maxY, minZ, maxZ].
  static List<double> _range(GearMesh m) => _ranges[m] ??= () {
        final r = [
          double.infinity,
          -double.infinity,
          double.infinity,
          -double.infinity,
          double.infinity,
          -double.infinity
        ];
        for (var i = 0; i < m.count * 3; i++) {
          for (var q = 0; q < 3; q++) {
            final v = m.tris[i * 3 + q];
            if (v < r[q * 2]) r[q * 2] = v;
            if (v > r[q * 2 + 1]) r[q * 2 + 1] = v;
          }
        }
        return r;
      }();

  /// The section plane for the viewer: [nx, ny, nz, d], what is on the side n.p > d is cut away.
  List<double>? _cutOf(GearMesh mesh) {
    final dir = _cutting ? _cutDir(mesh) : null;
    if (dir == null) return null;
    final (n, lo, hi) = dir;
    final side = _cutFlip ? -1.0 : 1.0;
    return [for (final c in n) c * side, (lo + (hi - lo) * _cutAt) * side];
  }

  /// A big button of a bar at the bottom of the view; the buttons of a row share its whole width, easy to hit.
  Widget _barButton(String l, bool on, VoidCallback tap,
          {IconData? icon, String? tip, double height = 42}) =>
      Expanded(
        flex: 2,
        child: Tooltip(
          message: tip ?? '',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Material(
              color: on ? kLineaBlue : Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(tap),
                child: SizedBox(
                  height: height,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (icon != null)
                          Icon(icon, size: 22, color: Colors.white),
                        if (l.isNotEmpty)
                          Text(l,
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: height < 40 ? 13 : 14,
                                  fontWeight: FontWeight.w600)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  /// What is measured between two things when one is round: the centre distance (entraxe), the nearest or the farthest.
  MeasureKind _kind = MeasureKind.centre;

  bool get _choice =>
      _measured.length == 2 && hasRoundChoice(_measured[0], _measured[1]);

  /// The measure tools, at the bottom of the view like the section ones: what to pick, and with something round, which distance.
  Widget _measureBar() {
    void clear() {
      _measured.clear();
      _areas.clear();
      _faceTris = {};
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
      decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(14)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_choice) ...[
          Row(children: [
            for (final (k, l) in [
              (MeasureKind.centre, 'Entraxe'),
              (MeasureKind.min, 'Mini'),
              (MeasureKind.max, 'Maxi'),
            ])
              _barButton(l, _kind == k, () => _kind = k, height: 32),
          ]),
          const SizedBox(height: 6),
        ],
        Row(children: [
          for (final (k, l, i) in [
            (_Pick.face, 'Face', Icons.crop_square),
            (_Pick.edge, 'Arete', Icons.timeline),
            (_Pick.area, 'Aire', Icons.grid_on),
          ])
            _barButton('', _pick == k, () => _setPickNow(k), icon: i, tip: l),
          _barButton('', false, clear,
              icon: Icons.layers_clear, tip: 'Effacer'),
        ]),
      ]),
    );
  }

  /// The controls of the section, at the bottom of the view: the direction and the side, then where, on the whole width.
  Widget _cutBar(GearMesh mesh) {
    final dir = _cutDir(mesh);
    final chip = _barButton;
    Widget axis(int a, String l) => chip(l, _cutAxis == a, () {
          _cutAxis = a;
          _cutAt = 0.5;
          _cutPick = false;
        });
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
      decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(14)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(
            child: Slider(
              value: _cutAt,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onChanged: dir == null ? null : (v) => setState(() => _cutAt = v),
            ),
          ),
          SizedBox(
            width: 62,
            child: Text(
                dir == null
                    ? ''
                    : '${(dir.$2 + (dir.$3 - dir.$2) * _cutAt).toStringAsFixed(1)} mm',
                textAlign: TextAlign.right,
                style: const TextStyle(color: Colors.white, fontSize: 12)),
          ),
        ]),
        const SizedBox(
            height: 10), // the thumb of the slider does not touch the buttons
        Row(children: [
          axis(0, 'X'),
          axis(1, 'Y'),
          axis(2, 'Z'),
          chip('Face', _cutAxis == 3, () {
            _cutAxis = 3;
            _cutPick = true;
          }),
          // two round arrows: the other side is kept
          chip('', _cutFlip, () => _cutFlip = !_cutFlip,
              icon: Icons.sync, tip: 'Inverser'),
        ]),
      ]),
    );
  }

  /// The pieces named by the assistant, and their number of triangles in the STL (in order); empty: found by the app.
  List<String> _partNames = const [];
  List<int> _partTris = const [];

  /// Which pieces are the real object (board, motor) the part is built on: shown with the eye, not in the exported STL.
  List<bool> _partRef = const [];

  /// The code of the model of the real object the questions were drawn on, sent with the answers.
  String? _refCode;

  /// The pieces to print, one by one, without the real object.
  List<SlicePart> _printParts() {
    final all = parseBinaryStl(_printableStl()).tris;
    final counts = <int>[], names = <String>[];
    if (_partTris.isNotEmpty &&
        _partTris.fold<int>(0, (a, b) => a + b) * 9 >= all.length) {
      for (var i = 0; i < _partTris.length; i++) {
        if (i < _partRef.length && _partRef[i]) continue;
        counts.add(_partTris[i]);
        names.add(i < _partNames.length && _partNames[i].isNotEmpty
            ? _partNames[i]
            : 'Piece ${counts.length}');
      }
    }
    if (counts.fold<int>(0, (a, b) => a + b) * 9 != all.length) {
      return [SlicePart(_name.text.isEmpty ? 'Piece' : _name.text, all)];
    }
    final out = <SlicePart>[];
    var at = 0;
    for (var i = 0; i < counts.length; i++) {
      final n = counts[i] * 9;
      out.add(SlicePart(names[i], Float32List.sublistView(all, at, at + n)));
      at += n;
    }
    return out;
  }

  void _openPrint() {
    final pc = widget.printer;
    if (pc == null || _stl == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PrintPage(
            printer: pc,
            parts: _printParts(),
            title: _name.text.isEmpty ? 'Piece' : _name.text)));
  }

  /// The STL to export: without the real object.
  Uint8List _printableStl() {
    final stl = _stl!;
    final total = _partTris.fold<int>(0, (a, b) => a + b);
    if (!_partRef.contains(true) ||
        _partRef.length != _partTris.length ||
        stl.length < 84 + 50 * total) {
      return stl;
    }
    final keep = BytesBuilder(copy: false);
    var n = 0, at = 84;
    for (var i = 0; i < _partTris.length; i++) {
      final len = 50 * _partTris[i];
      if (!_partRef[i]) {
        keep.add(Uint8List.sublistView(stl, at, at + len));
        n += _partTris[i];
      }
      at += len;
    }
    final head = Uint8List(84)..setRange(0, 80, stl);
    ByteData.sublistView(head).setUint32(80, n, Endian.little);
    return (BytesBuilder(copy: false)
          ..add(head)
          ..add(keep.takeBytes()))
        .takeBytes();
  }

  /// The colours the assistant gave the elements: runs (number of triangles, 0xAARRGGBB or 0), in the order of the STL.
  List<int> _colors = const [];

  static final _colorCache = Expando<(List<int>, Uint32List?)>();

  /// The colour of each triangle of [mesh], or null when there are none (or they do not match the mesh).
  Uint32List? _colorsOf(GearMesh mesh) {
    final hit = _colorCache[mesh];
    if (hit != null && identical(hit.$1, _colors)) return hit.$2;
    final out = runsToColors(_colors, mesh.count);
    _colorCache[mesh] = (_colors, out);
    return out;
  }

  /// The colour of the dot of piece [i] in the list of pieces: its first colour given, or the colour of the piece.
  Color _pieceColor(int i, GearMesh mesh) {
    final c = _colorsOf(mesh);
    if (c != null && i < _partTris.length) {
      final start = _partTris.take(i).fold<int>(0, (a, b) => a + b);
      for (var t = start; t < start + _partTris[i] && t < c.length; t++) {
        if (c[t] != 0) return Color(c[t]);
      }
    }
    return kPartColors[i % kPartColors.length];
  }

  /// The piece of each triangle: as the server named them when the counts match the mesh, else the separate bodies found in it.
  ({Uint16List of, int count}) _piecesOf(GearMesh mesh) {
    final total = _partTris.fold<int>(0, (a, b) => a + b);
    if (_partTris.length >= 2 && total == mesh.count) {
      final of = Uint16List(mesh.count);
      var t = 0;
      for (var i = 0; i < _partTris.length; i++) {
        for (var k = 0; k < _partTris[i]; k++) {
          of[t++] = i;
        }
      }
      return (of: of, count: _partTris.length);
    }
    if (_partTris.length == 1 && total == mesh.count) {
      return (of: Uint16List(mesh.count), count: 1);
    }
    final p = MeshParts.split(mesh);
    return (of: p.of, count: p.count);
  }

  String _pieceName(int i) =>
      i < _partNames.length && _partNames[i].trim().isNotEmpty
          ? _partNames[i]
          : 'Piece ${i + 1}';

  /// The list of pieces under the eye: a colour, a name, shown or not (a tap changes it).
  Widget _partsList(({Uint16List of, int count}) parts) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < math.min(parts.count, 12); i++)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Material(
              color: Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() {
                  if (!_hidden.remove(i)) _hidden.add(i);
                }),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 5, 8, 5),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.circle,
                        size: 11,
                        color: _hidden.contains(i)
                            ? Colors.white24
                            : _pieceColor(i, _mesh!)),
                    const SizedBox(width: 6),
                    Text(_pieceName(i),
                        style: TextStyle(
                            color: _hidden.contains(i)
                                ? Colors.white54
                                : Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(width: 6),
                    Icon(
                        _hidden.contains(i)
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 16,
                        color: _hidden.contains(i)
                            ? Colors.white54
                            : Colors.white),
                  ]),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// The 3D view with its tools laid on it (top right), the measure mode (top left) and the note (bottom).
  Widget _view(GearMesh mesh, double? height) {
    final note = _viewNote();
    final full = height == null;
    final parts = _piecesOf(mesh);
    final multi = parts.count >= 2;
    return Stack(children: [
      Positioned.fill(
        child: GearViewer(
          key: _viewKey,
          mesh: mesh,
          height: height ?? 0,
          expand: full,
          yaw: 0.6,
          pitch: 0.9,
          color: kLineaBlue,
          smooth: true,
          fullscreenButton: false,
          onTriangleTap: _selecting
              ? _onFaceTap
              : (_cutting && _cutPick ? _onCutFace : null),
          onSurfaceTap: _measuring ? _onMeasureTap : null,
          overlay: _measuring ? _measureOverlay : null,
          highlight: _faceTris,
          partOf: multi ? parts.of : null,
          partColors: kPartColors,
          colors: _colorsOf(mesh),
          link: widget.viewLink,
          hiddenParts: _hidden,
          cut: _cutOf(mesh),
        ),
      ),
      if (!full) SizedBox(width: double.infinity, height: height),
      Positioned(
        top: 4,
        right: 4,
        child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.viewOnly)
                _tool(Icons.touch_app_outlined, 'Choisir des faces',
                    _toggleSelecting,
                    on: _selecting),
              _tool(Icons.straighten, 'Mesurer', _toggleMeasuring,
                  on: _measuring),
              _tool(
                  Icons.content_cut,
                  'Couper',
                  () => setState(() {
                        // one tool at a time: the section or the measure
                        _cutting = !_cutting;
                        if (_cutting && _measuring) _stopMeasuring();
                      }),
                  on: _cutting),
              if (multi)
                _tool(
                    _hidden.isEmpty
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    'Pieces',
                    () => setState(() => _partsOpen = !_partsOpen),
                    on: _partsOpen),
              if (_step != null || _stl != null)
                PopupMenuButton<String>(
                  tooltip: 'Exporter',
                  position: PopupMenuPosition.under,
                  onSelected: (v) => v == 'step'
                      ? shareBytes('$_base.step', _step!, 'model/step')
                      : shareBytes('$_base.stl', _printableStl(), 'model/stl'),
                  itemBuilder: (_) => [
                    if (_step != null)
                      const PopupMenuItem(value: 'step', child: Text('STEP')),
                    if (_stl != null)
                      const PopupMenuItem(value: 'stl', child: Text('STL')),
                  ],
                  child:
                      IgnorePointer(child: _tool(Icons.ios_share, '', () {})),
                ),
              if (_stl != null && widget.printer != null)
                _tool(Icons.print_outlined, 'Imprimer', _openPrint),
              if (!widget.viewOnly)
                _tool(
                  full ? Icons.fullscreen_exit : Icons.fullscreen,
                  full ? 'Quitter le plein ecran' : 'Plein ecran',
                  () => setState(() => _full = !_full)),
            ]),
      ),
      if (multi && _partsOpen)
        Positioned(top: 46, right: 6, child: _partsList(parts)),
      if (_cutting)
        Positioned(left: 6, right: 6, bottom: 6, child: _cutBar(mesh)),
      if (_measuring)
        Positioned(left: 6, right: 6, bottom: 6, child: _measureBar()),
      if (note != null)
        Positioned(
            left: 8,
            right: 8,
            bottom: _cutting
                ? 134
                : _measuring
                    ? (_choice ? 108 : 70)
                    : 8,
            child: Align(alignment: Alignment.bottomLeft, child: note)),
    ]);
  }

  void _onFaceTap(int tri) {
    final mesh = _mesh;
    if (mesh == null) return;
    final at = _faces.indexWhere((f) => f.tris.contains(tri));
    setState(() {
      if (at >= 0) {
        _faces.removeAt(at);
      } else {
        if (_faces.length >= 6) return;
        _faces.add(faceAround(mesh, tri));
      }
      _faceTris = {for (final f in _faces) ...f.tris};
    });
  }

  String _facesForAssistant() {
    if (_faces.isEmpty) return '';
    final lines = [
      for (var i = 0; i < _faces.length; i++)
        '${i + 1}. ${_faces[i].describe()}'
    ];
    return '\n[Faces choisies par l\'utilisateur sur la piece (memes axes et memes coordonnees que ton code) :\n${lines.join('\n')}\n'
        'Ses indications concernent ces faces.]';
  }

  // ---- sending ----

  /// [override] is a message the app composes itself (the answers to the questions), sent as it is; [shown] is what the chat shows.
  Future<void> _send({String? override, String? shown}) async {
    final text = override ?? _input.text.trim();
    if ((text.isEmpty && _photos.isEmpty) || _busy) return;
    if (override == null && _photosMissing > 0) return;
    var cfg = await CadServerStore.read();
    if (cfg == null) {
      if (!mounted) return;
      await showDialog<void>(
          context: context, builder: (_) => const CadServerDialog());
      cfg = await CadServerStore.read();
      if (cfg == null) return;
    }
    // no jetons left: a recharge is offered, nothing is sent without one
    await Jetons.instance.load();
    if (!mounted) return;
    if (!Jetons.instance.canSpend) {
      await showRechargeSheet(context, limit: true);
      if (!mounted || !Jetons.instance.canSpend) return;
    }
    if (_dictation.listening) await _dictation.stop();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    final photos =
        override != null ? <Uint8List>[] : List<Uint8List>.of(_photos);
    final faces = override != null ? '' : _facesForAssistant();
    final faceCount = override != null ? 0 : _faces.length;
    final shownText = shown ?? (text.isEmpty ? '(photos)' : text);
    final first = _history.isEmpty;
    setState(() {
      _busy = true;
      _error = null;
      _log.add(_Bubble(
          true,
          faceCount == 0
              ? shownText
              : '$shownText\n($faceCount face${faceCount > 1 ? 's' : ''} choisie${faceCount > 1 ? 's' : ''})',
          photos.length));
      if (override == null) {
        _input.clear();
        _photos.clear();
        _clearFaces();
      }
      _questions = [];
    });
    _toEnd();
    final userText = (text.isEmpty ? '(photos seulement)' : text) + faces;
    // the build goes on if the user leaves the app: a service keeps it awake, a notification says when it is over
    var finished = false, failed = '';
    unawaited(CadBackground.start(_name.text.trim().isEmpty
        ? 'La piece se construit...'
        : _name.text.trim()));
    try {
      final r = await CadClient.design(
        url: cfg.url,
        token: cfg.token,
        messages: [
          ..._history.map((h) => {
                'role': h['role'].toString(),
                'content': h['content'].toString()
              }),
          {'role': 'user', 'content': userText}
        ],
        code: _code,
        refCode: _refCode,
        images: photos,
        aiVersion: _pinned,
        client: widget.network,
      );
      if (!mounted) return;
      final asked = r.questions.isEmpty
          ? ''
          : '\nQuestions posees : ${r.questions.map((q) => q.text).join(' ; ')}';
      _history
        ..add({'role': 'user', 'content': userText})
        ..add({
          'role': 'assistant',
          'content': (r.message.isEmpty ? '(piece mise a jour)' : r.message) +
              (r.details.isEmpty ? '' : '\nDETAILS\n${r.details}') +
              asked
        });
      setState(() {
        if (r.hasPart) {
          _code = r.code;
          _partNames = r.partNames;
          _partTris = r.partTris;
          _colors = r.colors;
          _partRef = r.partRef;
          _show(r.stl!, r.step!);
        }
        _questions = r.questions;
        _ref = r.reference == null ? null : parseBinaryStl(r.reference!);
        if (_ref != null && _ref!.count == 0) _ref = null;
        _refColors =
            _ref == null ? null : runsToColors(r.referenceColors, _ref!.count);
        if (r.refCode != null) _refCode = r.refCode;
        for (final c in _answers.values) {
          c.dispose();
        }
        _answers.clear();
        _choices.clear();
        _special.clear();
        // a value already known for a question (the test bench keeps the measures): filled in, to be checked
        for (final q in r.questions) {
          if (q.previous == null) continue;
          if (q.kind == 'choice') {
            if (q.options.contains(q.previous)) _choices[q.id] = q.previous!;
          } else {
            _answer(q.id).text = q.previous!;
          }
        }
        _spent += r.costUsd;
        final ai = r.aiName;
        if (ai != null && !_aiVersions.contains(ai)) _aiVersions.add(ai);
        _log.add(_Bubble(
            false,
            r.message.isEmpty ? '(piece mise a jour)' : r.message,
            0,
            r.costUsd,
            ai,
            r.details));
        if (_nameAuto && r.title != null) _name.text = r.title!;
      });
      finished = true;
      await Jetons.instance.spend(jetonsFor(r.costUsd));
      if (mounted && !Jetons.instance.canSpend) {
        unawaited(showRechargeSheet(context, limit: true));
      }
      // the photos are kept with the project (to see later what was sent)
      if (photos.isNotEmpty) unawaited(CadFiles.addPhotos(_id, photos));
      if (r.hasPart) {
        await _save();
        _renderThumb();
      }
    } on PlateVisionException catch (e) {
      failed = e.message;
      if (mounted) {
        setState(() {
          _error = e.message;
          if (override == null && text.isNotEmpty && _input.text.isEmpty)
            _input.text = text; // what was typed comes back
          _photos.addAll(photos);
        });
      }
    } finally {
      var name = 'Votre piece';
      try {
        if (_name.text.trim().isNotEmpty) name = _name.text.trim();
      } catch (_) {} // the page was left: its text field is gone
      unawaited(CadBackground.stop(
        notify: _away,
        title: finished ? 'Piece terminee' : 'Construction interrompue',
        body: finished
            ? '$name est prete : touchez pour la voir.'
            : (failed.isEmpty
                ? 'Touchez pour voir ce qui s\'est passe.'
                : failed),
      ));
      if (mounted) setState(() => _busy = false);
      _toEnd();
    }
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut);
        }
      });

  Future<void> _addPhoto(ImageSource source) async {
    final room = maxPhotos - _photos.length;
    if (room <= 0) return;
    // from the gallery, several at once
    final files = source == ImageSource.gallery && room > 1
        ? await ImagePicker().pickMultiImage(
            maxWidth: 1600, maxHeight: 1600, imageQuality: 85, limit: room)
        : [
            await ImagePicker().pickImage(
                source: source,
                maxWidth: 1600,
                maxHeight: 1600,
                imageQuality: 85)
          ].whereType<XFile>().toList();
    for (final f in files.take(room)) {
      final b = await f.readAsBytes();
      if (mounted && _photos.length < maxPhotos) setState(() => _photos.add(b));
    }
  }

  void _photoMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_camera),
            title: const Text('Prendre une photo'),
            onTap: () {
              Navigator.pop(c);
              _addPhoto(ImageSource.camera);
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('Choisir dans la galerie'),
            onTap: () {
              Navigator.pop(c);
              _addPhoto(ImageSource.gallery);
            },
          ),
        ]),
      ),
    );
  }

  // ---- the assistant's questions ----

  TextEditingController _answer(String id) =>
      _answers.putIfAbsent(id, TextEditingController.new);

  /// Answers other than the expected one (I do not know, I did not understand, my own words), by question.
  final _special = <String, ({String text, String shown})>{};

  bool get _hasAnswer => _questions.any((q) =>
      _special.containsKey(q.id) ||
      (q.kind == 'choice'
          ? _choices.containsKey(q.id)
          : _answer(q.id).text.trim().isNotEmpty));

  /// "Pas compris, je ne sais pas, autre reponse..." for question [q]: true when one was given.
  Future<bool> _other(BuildContext context, CadQuestion q) async {
    final r = await askOtherAnswer(context, q.text);
    if (r == null || !mounted) return false;
    setState(() {
      _special[q.id] = (text: r.text, shown: r.shown);
      _choices.remove(q.id);
      _answer(q.id).clear();
    });
    return true;
  }

  /// The picture of a measure: on the model of the real object when there is one, otherwise the generic drawing.
  Widget _diagram(CadQuestion q, String letter) => _ref != null && q.dim != null
      ? RefDiagram(mesh: _ref!, dim: q.dim!, letter: letter, colors: _refColors)
      : FigureDiagram(figure: q.figure, letter: letter);

  /// The answer of a question that is not measured, inside the step-by-step flow.
  Widget _answerInput(CadQuestion q) => StatefulBuilder(
        builder: (context, set) => q.kind == 'choice'
            ? (q.illus.isNotEmpty
                ? ChoiceWithPictures(
                    options: q.options,
                    pictures: q.illus,
                    selected: _choices[q.id],
                    onSelect: (o) => set(() =>
                        o != null ? _choices[q.id] = o : _choices.remove(q.id)))
                : ChoiceList(
                    options: q.options,
                    selected: _choices[q.id],
                    onSelect: (o) => set(() => o != null
                        ? _choices[q.id] = o
                        : _choices.remove(q.id))))
            : TextField(
                controller: _answer(q.id),
                autofocus: true,
                keyboardType: q.kind == 'text'
                    ? TextInputType.text
                    : const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  suffixText: q.unit.isEmpty ? null : q.unit,
                ),
              ),
      );

  /// All the questions, one after the other (measures with the Caliper and their picture, choices, numbers), then the answers are sent.
  Future<void> _startFlow() async {
    final client = widget.client;
    if (client == null || _questions.isEmpty) return;
    final qs = List.of(_questions);
    final title = _name.text.isEmpty ? 'Mesures' : _name.text;
    final values = await Navigator.of(context).push<List<double?>>(
      MaterialPageRoute(
        builder: (c) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: GuidedMeasureFlow(
            client: client,
            contextTitle: caliperTitle(title),
            items: [
              for (var i = 0; i < qs.length; i++)
                GuidedItem(
                  letter: String.fromCharCode(65 + i),
                  title: qs[i].text,
                  how: qs[i].previous == null
                      ? 'Mesurez la cote du dessin.'
                      : 'Valeur reprise d\'un essai precedent : verifiez-la.',
                  initial: qs[i].isMeasure
                      ? double.tryParse(
                          _answer(qs[i].id).text.replaceAll(',', '.'))
                      : null,
                  diagram: (ctx) =>
                      _diagram(qs[i], String.fromCharCode(65 + i)),
                  input: qs[i].isMeasure ? null : (ctx) => _answerInput(qs[i]),
                  fill: qs[i].kind == 'choice' && qs[i].illus.isNotEmpty,
                  other: (ctx) => _other(ctx, qs[i]),
                  otherShown: () => _special[qs[i].id]?.shown,
                ),
            ],
            onDone: (v) => Navigator.of(c).pop(v),
          ),
        ),
      ),
    );
    if (values == null || !mounted) return;
    for (var i = 0; i < qs.length; i++) {
      final v = values[i];
      if (qs[i].isMeasure && v != null && !_special.containsKey(qs[i].id))
        _answer(qs[i].id).text = v.toStringAsFixed(2);
    }
    await _sendAnswers();
  }

  Future<void> _sendAnswers() async {
    final lines = <String>[];
    for (var i = 0; i < _questions.length; i++) {
      final q = _questions[i];
      final special = _special[q.id];
      if (special != null) {
        lines.add('${String.fromCharCode(65 + i)}. ${q.text} : ${special.text}');
        continue;
      }
      final v = q.kind == 'choice'
          ? (_choices[q.id] ?? '')
          : _answer(q.id).text.trim();
      final unit = (q.kind == 'measure' || q.kind == 'number') &&
              v.isNotEmpty &&
              q.unit.isNotEmpty
          ? ' ${q.unit}'
          : '';
      lines.add(
          '${String.fromCharCode(65 + i)}. ${q.text} : ${v.isEmpty ? '(pas de reponse : fais une hypothese)' : '$v$unit'}');
    }
    final text = 'Mes reponses :\n${lines.join('\n')}';
    await _send(override: text, shown: text);
  }

  Widget _questionCard(ColorScheme scheme) {
    if (widget.client != null) {
      final m = _questions.where((q) => q.isMeasure).length;
      final o = _questions.length - m;
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 6),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text([
              if (o > 0) '$o question${o > 1 ? 's' : ''}',
              if (m > 0) '$m mesure${m > 1 ? 's' : ''}',
            ].join(' et ')),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _startFlow,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Commencer les questions et les mesures'),
            ),
          ]),
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < _questions.length; i++) ...[
            Text('${String.fromCharCode(65 + i)}. ${_questions[i].text}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            if (_special[_questions[i].id] case final sp?)
              InputChip(
                label: Text(sp.shown),
                onDeleted: () =>
                    setState(() => _special.remove(_questions[i].id)),
              )
            else if (_questions[i].kind == 'choice')
              ChoiceList(
                options: _questions[i].options,
                selected: _choices[_questions[i].id],
                onSelect: (o) => setState(() => o != null
                    ? _choices[_questions[i].id] = o
                    : _choices.remove(_questions[i].id)),
              )
            else
              TextField(
                controller: _answer(_questions[i].id),
                onChanged: (_) => setState(() {}),
                keyboardType: _questions[i].kind == 'text'
                    ? TextInputType.text
                    : const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixText:
                      _questions[i].unit.isEmpty ? null : _questions[i].unit,
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : () => _other(context, _questions[i]),
                icon: const Icon(Icons.help_outline, size: 18),
                label: const Text('Pas compris, je ne sais pas, autre reponse...'),
              ),
            ),
            const SizedBox(height: 6),
          ],
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: _busy || !_hasAnswer ? null : _sendAnswers,
              icon: const Icon(Icons.send),
              label: const Text('Envoyer les reponses'),
            ),
          ]),
        ]),
      ),
    );
  }

  String get _base => safeFileName(_name.text.isEmpty ? 'piece' : _name.text,
      fallback: 'piece');

  Future<void> _delete() async {
    if (await deleteProjectAsk(context, id: _id, name: _name.text.trim()) &&
        mounted) {
      Navigator.of(context).pop(true);
    }
  }

  /// The jetons of the answers of this project.
  int get _projectJetons {
    var n = 0;
    for (final b in _log) {
      if (!b.user) n += jetonsFor(b.cost);
    }
    return n;
  }

  /// Developer mode: a new project with the first request of this one (its text and photos), answered by the version of
  /// the AI chosen, to compare the two. The new project keeps asking that version.
  Future<void> _redo() async {
    List<AiVersion> versions;
    try {
      versions = await AiVersion.fetch(client: widget.network);
    } on PlateVisionException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    }
    if (!mounted) return;
    final used = _aiVersions.isEmpty
        ? (_code != null ? aiFirstVersion : '')
        : _aiVersions.last;
    final v = await showDialog<AiVersion>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Refaire avec la version...'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
                'La meme demande et les memes photos, dans un nouveau projet.${used.isEmpty ? '' : ' Celui-ci : $used.'}',
                style: Theme.of(ctx).textTheme.bodySmall),
          ),
          for (final x in versions.reversed)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, x),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                    '${x.name}${x.current ? '  (en service)' : ''}${x.name == used ? '  - celle de ce projet' : ''}'),
                subtitle: x.note.isEmpty ? null : Text(x.note),
              ),
            ),
        ],
      ),
    );
    if (v == null || !mounted) return;
    final first = _log.firstWhere((b) => b.user, orElse: () => _log.first);
    final text = first.text == '(photos)'
        ? ''
        : first.text.replaceFirst(RegExp(r'\n\(\d+ faces? choisies?\)$'), '');
    final photos = await _firstPhotos();
    if (!mounted) return;
    final base = _redoOf ?? (_name.text.trim().isEmpty ? 'Piece' : _name.text.trim());
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CadPage(
              client: widget.client,
              printer: widget.printer,
              network: widget.network,
              draft: text,
              draftPhotos: photos,
              aiVersion: v.current ? null : v.id,
              draftName: '$base - ${v.name}',
              redoOf: base,
            )));
  }

  /// The photos sent with the first message of this project (kept as <id>_photo_<time>_<n>.jpg: the earliest time).
  Future<List<Uint8List>> _firstPhotos() async {
    final files = await CadFiles.photos(_id);
    final re = RegExp(r'_photo_(\d+)_(\d+)\.jpg$');
    final keyed = [
      for (final f in files)
        if (re.firstMatch(f.path) case final m?)
          (int.parse(m.group(1)!), int.parse(m.group(2)!), f)
    ];
    if (keyed.isEmpty) return const [];
    final t0 = keyed.map((k) => k.$1).reduce(math.min);
    final firsts = keyed.where((k) => k.$1 == t0).toList()
      ..sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final k in firsts) await k.$3.readAsBytes()];
  }

  void _reset() {
    _dictation.stop();
    setState(() {
      _log.clear();
      _spent = 0;
      _history.clear();
      _photos.clear();
      _questions = [];
      _ref = null;
      _refColors = null;
      _refCode = null;
      _choices.clear();
      _stl = _step = null;
      _code = null;
      _mesh = null;
      _partNames = const [];
      _partTris = const [];
      _colors = const [];
      _partRef = const [];
      _thumb = null;
      _thumbOf = null;
      _aiVersions.clear();
      _pinned = null;
      _redoOf = null;
      _name.clear();
      _nameAuto = true;
      _error = null;
      _id = DateTime.now().microsecondsSinceEpoch.toString();
      _clearFaces();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mesh = _mesh;
    if (widget.viewOnly) {
      return Scaffold(
          body: mesh == null || mesh.count == 0
              ? const SizedBox()
              : _view(mesh, null));
    }
    return PopScope(
        canPop: !_busy && !_full,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (_full) {
            setState(() => _full = false);
            return;
          }
          final leave = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Construction en cours'),
              content: const Text(
                  'La piece est en train de se construire. Si vous quittez cette page maintenant, elle sera perdue. Vous pouvez a la place quitter l\'application : elle continue et vous previent quand c\'est fini.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Rester')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Quitter quand meme')),
              ],
            ),
          );
          if (leave == true && context.mounted) Navigator.of(context).pop();
        },
        child: Scaffold(
          appBar: AppBar(
            title: GestureDetector(
              onTap: _code == null ? null : _rename,
              child: Text(_name.text.isEmpty ? 'CAO par IA' : _name.text,
                  overflow: TextOverflow.ellipsis),
            ),
            actions: [
              // developer mode: the same request again, with another version of the AI, to compare
              ValueListenableBuilder<bool>(
                valueListenable: DevMode.on,
                builder: (context, dev, _) => dev && _log.isNotEmpty && !_busy
                    ? IconButton(
                        tooltip: 'Refaire avec une autre version de l\'IA',
                        icon: const Icon(Icons.difference_outlined),
                        onPressed: _redo)
                    : const SizedBox.shrink(),
              ),
              if (_code != null && !_busy)
                IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _delete),
              if (_log.isNotEmpty && !_busy)
                IconButton(
                    tooltip: 'Nouvelle piece',
                    icon: const Icon(Icons.add),
                    onPressed: _reset),
              if (!CadServerStore.hasBuiltIn)
                IconButton(
                  tooltip: 'Serveur',
                  icon: const Icon(Icons.dns_outlined),
                  onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const CadServerDialog()),
                ),
            ],
          ),
          body: LayoutBuilder(builder: (context, box) {
            // Hauteur disponible (elle fond quand le clavier s'ouvre) : la vue 3D
            // et les boutons s'adaptent pour ne jamais deborder.
            final h = box.maxHeight;
            // with a tool on (faces, measure) the view grows in height to work on the part; it goes back when the tool is off
            final tool = _selecting || _measuring || _partsOpen || _cutting;
            final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
            final viewH = typing
                ? h * 0.34 // the keyboard is up: room for the message first
                : tool
                    ? math.min(560.0, h * 0.66)
                    : math.min(340.0, h * 0.45);
            return Column(
              children: [
                if (mesh != null && mesh.count > 0 && _full)
                  // above the system bar, so that the tools at the bottom can be reached
                  Expanded(
                      child: SafeArea(top: false, child: _view(mesh, null))),
                if (mesh != null && mesh.count > 0 && !_full) ...[
                  if (viewH >= 90)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: viewH),
                          duration: const Duration(milliseconds: 380),
                          curve: Curves.easeInOutCubic,
                          builder: (_, v, __) => _view(
                              mesh, math.min(v, typing ? h * 0.34 : h * 0.66)),
                        ),
                      ),
                    ),
                  if (_faces.isNotEmpty)
                    Flexible(
                      child: SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                          child: Wrap(spacing: 6, children: [
                            for (var i = 0; i < _faces.length; i++)
                              InputChip(
                                visualDensity: VisualDensity.compact,
                                label: Text('${i + 1}. ${_faces[i].label}'),
                                onDeleted: () => setState(() {
                                  _faces.removeAt(i);
                                  _faceTris = {
                                    for (final f in _faces) ...f.tris
                                  };
                                }),
                              ),
                          ]),
                        ),
                      ),
                    ),
                ],
                if (!_full) ...[
                  Expanded(flex: 2, child: _chat(scheme)),
                  _composer(scheme, h),
                ],
              ],
            );
          }),
        ));
  }

  Widget _chat(ColorScheme scheme) {
    if (_log.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
              'Decrivez la piece : forme, cotes, trous... ou envoyez une photo.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 16)),
        ),
      );
    }
    if (_endPending) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        // the list is laid out lazily: its end is known once there, so jump again the frame after
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
        _endPending = false;
      });
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      children: [
        for (final b in _log)
          Align(
            alignment: b.user ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.82),
              decoration: BoxDecoration(
                color: b.user
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (b.photos > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.photo, size: 16),
                          const SizedBox(width: 4),
                          Text('${b.photos} photo${b.photos > 1 ? 's' : ''}',
                              style: const TextStyle(fontSize: 12)),
                        ]),
                      ),
                    if (b.text != '(photos)') Text(b.text),
                    if (b.details.isNotEmpty) ...[
                      if (b.open)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(b.details,
                              style: TextStyle(
                                  fontSize: 13,
                                  color: scheme.onSurfaceVariant)),
                        ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero),
                        onPressed: () => setState(() => b.open = !b.open),
                        icon: Icon(b.open ? Icons.expand_less : Icons.expand_more,
                            size: 18),
                        label: Text(b.open ? 'Masquer les details' : 'Details'),
                      ),
                    ],
                    if (b.cost > 0 || b.ai != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text.rich(
                            TextSpan(children: [
                              TextSpan(
                                  text: [
                                if (b.ai != null) b.ai!,
                                if (b.cost > 0) jetonsText(jetonsFor(b.cost))
                              ].join('  -  ')),
                              // the price, faintly, for the developer
                              if (b.cost > 0)
                                TextSpan(
                                    text: '  ${usd(b.cost)}',
                                    style: TextStyle(
                                        fontSize: 9,
                                        color: scheme.onSurfaceVariant
                                            .withValues(alpha: 0.45))),
                            ]),
                            style: TextStyle(
                                fontSize: 11, color: scheme.onSurfaceVariant)),
                      ),
                  ]),
            ),
          ),
        if (_questions.isNotEmpty && !_busy) _questionCard(scheme),
        if (_spent > 0 && !_busy)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: 'Ce projet : ${jetonsText(_projectJetons)}'),
                  TextSpan(
                      text: '  ${usd(_spent)}',
                      style: TextStyle(
                          fontSize: 9,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant
                              .withValues(alpha: 0.45))),
                ]),
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center),
          ),
        if (!_busy)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: JetonGauge(
                compact: true,
                onRecharge: () => showRechargeSheet(context,
                    limit: !Jetons.instance.canSpend)),
          ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Row(children: [
              SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Text('Construction de la piece...'),
            ]),
          ),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_error!, style: TextStyle(color: scheme.error))),
      ],
    );
  }

  Widget _composer(ColorScheme scheme, double h) {
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_photosMissing > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                    'Encore $_photosMissing photo${_photosMissing > 1 ? 's' : ''} : $minPhotos au moins, sous plusieurs angles.',
                    style: TextStyle(fontSize: 12, color: scheme.primary)),
              ),
            if (_photos.isNotEmpty)
              SizedBox(
                height: 64,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (var i = 0; i < _photos.length; i++)
                    Stack(children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6, top: 4),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(_photos[i],
                              width: 56, height: 56, fit: BoxFit.cover),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        child: GestureDetector(
                          onTap: () => setState(() => _photos.removeAt(i)),
                          child: const CircleAvatar(
                              radius: 9, child: Icon(Icons.close, size: 12)),
                        ),
                      ),
                    ]),
                ]),
              ),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(
                  tooltip: 'Photo',
                  onPressed: _busy ? null : _photoMenu,
                  icon: const Icon(Icons.add_a_photo_outlined)),
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: math.max(
                          48,
                          math.min(MediaQuery.sizeOf(context).height * 0.3,
                              h * 0.25))),
                  child: TextField(
                    controller: _input,
                    scrollController: _inputScroll,
                    minLines: 1,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText: _dictation.listening
                          ? 'Je vous ecoute...'
                          : (_code == null
                              ? 'Votre piece'
                              : 'Une modification ?'),
                      isDense: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18)),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Dicter',
                onPressed: _busy ? null : _dictation.toggle,
                icon: Icon(_dictation.listening ? Icons.mic : Icons.mic_none,
                    color: _dictation.listening ? scheme.error : null),
              ),
              IconButton.filled(
                  tooltip: 'Envoyer',
                  onPressed: _busy || _photosMissing > 0 ? null : _send,
                  icon: const Icon(Icons.send)),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// [min, max] box of a mesh as its three sizes in mm.
List<double> meshBox(GearMesh m) {
  if (m.count == 0) return const [];
  final lo = [double.infinity, double.infinity, double.infinity],
      hi = [-double.infinity, -double.infinity, -double.infinity];
  final v = m.tris;
  for (var i = 0; i < v.length; i += 3) {
    for (var q = 0; q < 3; q++) {
      final x = v[i + q].toDouble();
      if (x < lo[q]) lo[q] = x;
      if (x > hi[q]) hi[q] = x;
    }
  }
  return [for (var q = 0; q < 3; q++) hi[q] - lo[q]];
}

/// Address and token of the CAD server.
class CadServerDialog extends StatefulWidget {
  const CadServerDialog({super.key});

  @override
  State<CadServerDialog> createState() => _CadServerDialogState();
}

class _CadServerDialogState extends State<CadServerDialog> {
  final _url = TextEditingController(), _token = TextEditingController();
  bool _has = false;

  @override
  void initState() {
    super.initState();
    CadServerStore.read().then((c) {
      if (c != null && mounted) {
        setState(() {
          _has = true;
          _url.text = c.url;
        });
      }
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Serveur CAO'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
                labelText: 'Adresse',
                hintText: 'https://...',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText:
                  _has ? 'Nouveau jeton (un est enregistre)' : 'Jeton d\'acces',
              border: const OutlineInputBorder(),
            ),
          ),
        ]),
      ),
      actions: [
        if (_has)
          TextButton(
            onPressed: () async {
              await CadServerStore.clear();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Supprimer'),
          ),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler')),
        FilledButton(
          onPressed: () async {
            final old = await CadServerStore.read();
            final token =
                _token.text.trim().isEmpty ? (old?.token ?? '') : _token.text;
            if (_url.text.trim().isNotEmpty && token.isNotEmpty)
              await CadServerStore.save(_url.text, token);
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

enum _Pick { face, edge, area }

/// The colour of each of [count] triangles from runs (number of triangles, 0xAARRGGBB or 0); null when there are none or they
/// do not cover exactly [count] triangles.
Uint32List? runsToColors(List<int> runs, int count) {
  var total = 0;
  for (var k = 0; k + 1 < runs.length; k += 2) {
    total += runs[k];
  }
  if (runs.isEmpty || total != count) return null;
  final out = Uint32List(count);
  var t = 0;
  for (var k = 0; k + 1 < runs.length; k += 2) {
    out.fillRange(t, t + runs[k], runs[k + 1]);
    t += runs[k];
  }
  return out;
}
