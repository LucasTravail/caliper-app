import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/plate.dart';
import 'plate_painter.dart' show groupPalette, plateRRect;

/// Full-screen sketch of the plate that the user can work on: pinch to zoom, drag to move the view, tap a hole to select
/// it (then drag it, resize it, change its shape or delete it), add a hole, undo. Returns the edited [Plate] on "Valider".
class SketchEditorPage extends StatefulWidget {
  const SketchEditorPage({super.key, required this.plate});

  final Plate plate;

  @override
  State<SketchEditorPage> createState() => _SketchEditorPageState();
}

class _SketchEditorPageState extends State<SketchEditorPage> {
  late Plate _plate = widget.plate;
  final List<Plate> _undo = [];
  int? _sel;

  // view: zoom and the translation of the plate's centre, in screen pixels
  double _zoom = 1;
  Offset _pan = Offset.zero;

  // gesture state
  double _startZoom = 1, _scaleBase = 1;
  Offset _startPan = Offset.zero, _startFocal = Offset.zero;
  int _lastCount = 0;
  bool _dragHole = false, _movedHole = false;

  static const double _minZoom = 0.4, _maxZoom = 14, _margin = 28;

  // ---- geometry: normalized plate coordinates <-> base layout <-> screen ----

  Size _canvas = Size.zero;

  ({Offset origin, double w, double h}) get _base {
    final avail = Size(math.max(1, _canvas.width - 2 * _margin),
        math.max(1, _canvas.height - 2 * _margin));
    var w = avail.width, h = w / _plate.aspect;
    if (h > avail.height) {
      h = avail.height;
      w = h * _plate.aspect;
    }
    return (
      origin: Offset((_canvas.width - w) / 2, (_canvas.height - h) / 2),
      w: w,
      h: h
    );
  }

  Offset get _centre => Offset(_canvas.width / 2, _canvas.height / 2);

  Offset _toScreen(Offset base, {double? zoom, Offset? pan}) =>
      _centre + (pan ?? _pan) + (base - _centre) * (zoom ?? _zoom);

  Offset _toBase(Offset screen, {double? zoom, Offset? pan}) =>
      _centre + (screen - _centre - (pan ?? _pan)) / (zoom ?? _zoom);

  Offset _toNorm(Offset screen) {
    final b = _base;
    final p = _toBase(screen);
    return Offset((p.dx - b.origin.dx) / b.w, (p.dy - b.origin.dy) / b.h);
  }

  Rect _holeScreenRect(Hole h) {
    final b = _base;
    return Rect.fromPoints(
      _toScreen(b.origin + Offset(h.x0 * b.w, h.y0 * b.h)),
      _toScreen(b.origin + Offset(h.x1 * b.w, h.y1 * b.h)),
    );
  }

  /// The hole under a screen point (the smallest one if several), with a little slack for fingers.
  int? _hitHole(Offset p) {
    int? best;
    var bestArea = double.infinity;
    for (var i = 0; i < _plate.holes.length; i++) {
      final r = _holeScreenRect(_plate.holes[i]);
      final slack = math.max(0.0, 22 - r.shortestSide / 2);
      if (r.inflate(slack).contains(p) && r.width * r.height < bestArea) {
        best = i;
        bestArea = r.width * r.height;
      }
    }
    return best;
  }

  // ---- editing (each change can be undone) ----

  void _edit(Plate p, {int? select, bool keepSelection = true}) {
    _undo.add(_plate);
    if (_undo.length > 50) _undo.removeAt(0);
    setState(() {
      _plate = p;
      if (select != null) {
        _sel = select;
      } else if (!keepSelection) {
        _sel = null;
      }
    });
  }

  void _replaceSelected(Hole h) {
    final s = _sel!;
    final holes = List.of(_plate.holes)..[s] = h;
    _edit(_plate.withHoles(holes));
  }

  void _add(HoleKind kind) {
    if (_plate.holes.length >= Plate.maxHoles) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('12 trous au maximum.')));
      return;
    }
    // at the middle of what is on screen
    final c = _toNorm(_centre);
    final cx = c.dx.clamp(0.1, 0.9).toDouble(),
        cy = c.dy.clamp(0.1, 0.9).toDouble();
    final hole = kind == HoleKind.circle
        ? Hole.circleAt(cx, cy, 0.1, _plate.aspect)
        : Hole.slotAt(cx, cy, 0.22, 0.08, true, _plate.aspect);
    _edit(_plate.withHoles([..._plate.holes, hole]),
        select: _plate.holes.length);
  }

  void _deleteSelected() {
    final s = _sel!;
    _edit(
        _plate.withHoles([
          for (var i = 0; i < _plate.holes.length; i++)
            if (i != s) _plate.holes[i]
        ]),
        keepSelection: false);
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    setState(() {
      _plate = _undo.removeLast();
      if (_sel != null && _sel! >= _plate.holes.length) _sel = null;
    });
  }

  // ---- view ----

  void _zoomBy(double f) => setState(() {
        final z = (_zoom * f).clamp(_minZoom, _maxZoom).toDouble();
        _pan = _pan * (z / _zoom); // zoom around the centre of the screen
        _zoom = z;
      });

  void _fit() => setState(() {
        _zoom = 1;
        _pan = Offset.zero;
      });

  void _onScaleStart(ScaleStartDetails d) {
    _startZoom = _zoom;
    _startPan = _pan;
    _startFocal = d.localFocalPoint;
    _scaleBase = 1;
    _lastCount = d.pointerCount;
    _movedHole = false;
    _dragHole = d.pointerCount == 1 &&
        _sel != null &&
        _hitHole(d.localFocalPoint) == _sel;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount != _lastCount) {
      // a finger came or left: restart from the current view so that nothing jumps
      _lastCount = d.pointerCount;
      _startZoom = _zoom;
      _startPan = _pan;
      _startFocal = d.localFocalPoint;
      _scaleBase = d.scale;
      _dragHole = false;
    }
    if (_dragHole && d.pointerCount == 1) {
      final n = _toNorm(d.localFocalPoint);
      final h = _plate.holes[_sel!];
      if (!_movedHole) {
        _undo.add(_plate); // one undo step for the whole drag
        _movedHole = true;
      }
      final holes = List.of(_plate.holes)
        ..[_sel!] = h.movedTo(n.dx, n.dy, _plate.aspect);
      setState(() => _plate = _plate.withHoles(holes));
      return;
    }
    final z = (_startZoom * d.scale / _scaleBase)
        .clamp(_minZoom, _maxZoom)
        .toDouble();
    // keep the point that was under the fingers at the start under the fingers now
    final anchor = _toBase(_startFocal, zoom: _startZoom, pan: _startPan);
    setState(() {
      _zoom = z;
      _pan = d.localFocalPoint - _centre - (anchor - _centre) * z;
    });
  }

  void _onTap(TapUpDetails d) =>
      setState(() => _sel = _hitHole(d.localPosition));

  // ---- screen ----

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_undo.isEmpty) {
          Navigator.pop(context);
          return;
        }
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Abandonner les modifications ?'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Continuer')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Abandonner')),
            ],
          ),
        );
        if (leave == true && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Esquisse de la plaque'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, _plate),
                child: const Text('Valider')),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    _canvas = Size(box.maxWidth, box.maxHeight);
                    return ClipRect(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: _onScaleStart,
                        onScaleUpdate: _onScaleUpdate,
                        onTapUp: _onTap,
                        child: Container(
                          color: Colors.black,
                          width: double.infinity,
                          height: double.infinity,
                          child: CustomPaint(
                            painter: _SketchPainter(
                                _plate,
                                _sel,
                                _zoom,
                                _pan,
                                Theme.of(context).colorScheme.primary,
                                Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              _toolbar(context),
              _panel(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          FilledButton.tonalIcon(
              onPressed: () => _add(HoleKind.circle),
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('Trou rond')),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
              onPressed: () => _add(HoleKind.slot),
              icon: const Icon(Icons.add),
              label: const Text('Oblong')),
          const SizedBox(width: 8),
          IconButton(
              tooltip: 'Annuler',
              onPressed: _undo.isEmpty ? null : _undoLast,
              icon: const Icon(Icons.undo)),
          IconButton(
              tooltip: 'Zoom +',
              onPressed: () => _zoomBy(1.5),
              icon: const Icon(Icons.zoom_in)),
          IconButton(
              tooltip: 'Zoom -',
              onPressed: () => _zoomBy(1 / 1.5),
              icon: const Icon(Icons.zoom_out)),
          IconButton(
              tooltip: 'Tout voir',
              onPressed: _fit,
              icon: const Icon(Icons.fit_screen)),
        ],
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final s = _sel;
    final text = Theme.of(context).textTheme;
    if (s == null || s >= _plate.holes.length) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                'Touchez un trou pour le modifier. Pincez pour zoomer, glissez pour deplacer la vue.',
                style: text.bodySmall),
            Row(
              children: [
                Text('Proportions de la plaque', style: text.bodySmall),
                Expanded(
                  child: Slider(
                    value: _plate.aspect.clamp(0.3, 3.0).toDouble(),
                    min: 0.3,
                    max: 3,
                    onChangeStart: (_) => _undo.add(_plate),
                    onChanged: (v) =>
                        setState(() => _plate = _plate.withAspect(v)),
                  ),
                ),
                Text(_plate.aspect.toStringAsFixed(2)),
              ],
            ),
            // the corners: the two at the top, the two at the bottom (0.5 = the whole end is a half circle)
            for (final e in const [
              ('Coins du haut', 0, 1),
              ('Coins du bas', 2, 3)
            ])
              Row(
                children: [
                  SizedBox(
                      width: 110, child: Text(e.$1, style: text.bodySmall)),
                  Expanded(
                    child: Slider(
                      value: _plate.corners[e.$2].clamp(0.0, 0.5).toDouble(),
                      min: 0,
                      max: 0.5,
                      onChangeStart: (_) => _undo.add(_plate),
                      onChanged: (v) => setState(() {
                        final c = List.of(_plate.corners);
                        c[e.$2] = c[e.$3] = v;
                        _plate = _plate.withCorners(c);
                      }),
                    ),
                  ),
                  SizedBox(
                      width: 46,
                      child: Text(
                          _plate.corners[e.$2] >= Plate.fullFraction
                              ? 'demi-rond'
                              : (_plate.corners[e.$2] < 0.01
                                  ? 'vifs'
                                  : '${(_plate.corners[e.$2] * 100).round()} %'),
                          style: text.bodySmall)),
                ],
              ),
          ],
        ),
      );
    }
    final h = _plate.holes[s];
    final horizontal = _plate.horizontal(h);
    final long = math.max(h.wUnits(), h.hUnits(_plate.aspect)),
        short = math.min(h.wUnits(), h.hUnits(_plate.aspect));
    Hole rebuild({HoleKind? kind, double? length, double? width, bool? horiz}) {
      final k = kind ?? h.kind;
      if (k == HoleKind.circle) {
        final d = length ?? (kind != null ? short : h.wUnits());
        return Hole.circleAt(h.cx, h.cy, d, _plate.aspect);
      }
      var len = length ?? long, wid = width ?? short;
      if (kind == HoleKind.slot && h.kind == HoleKind.circle) {
        len = h.wUnits() *
            2; // a circle becomes a slot twice as long as it is wide
        wid = h.wUnits();
      }
      return Hole.slotAt(h.cx, h.cy, len, math.min(wid, len),
          horiz ?? horizontal, _plate.aspect);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text('Trou ${s + 1}', style: text.titleSmall),
              const SizedBox(width: 12),
              Expanded(
                child: SegmentedButton<HoleKind>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: HoleKind.circle, label: Text('Rond')),
                    ButtonSegment(value: HoleKind.slot, label: Text('Oblong')),
                  ],
                  selected: {h.kind},
                  onSelectionChanged: (k) =>
                      _replaceSelected(rebuild(kind: k.first)),
                ),
              ),
              IconButton(
                  tooltip: 'Supprimer ce trou',
                  onPressed: _deleteSelected,
                  icon: const Icon(Icons.delete_outline)),
            ],
          ),
          Row(
            children: [
              SizedBox(
                  width: 78,
                  child: Text(
                      h.kind == HoleKind.circle ? 'Diametre' : 'Longueur',
                      style: text.bodySmall)),
              Expanded(
                child: Slider(
                  value: (h.kind == HoleKind.circle ? h.wUnits() : long)
                      .clamp(0.02, 0.8)
                      .toDouble(),
                  min: 0.02,
                  max: 0.8,
                  onChangeStart: (_) => _undo.add(_plate),
                  onChanged: (v) => setState(() {
                    final holes = List.of(_plate.holes)
                      ..[s] = rebuild(length: v);
                    _plate = _plate.withHoles(holes);
                  }),
                ),
              ),
            ],
          ),
          if (h.kind == HoleKind.slot)
            Row(
              children: [
                SizedBox(
                    width: 78, child: Text('Largeur', style: text.bodySmall)),
                Expanded(
                  child: Slider(
                    value: short.clamp(0.02, 0.4).toDouble(),
                    min: 0.02,
                    max: 0.4,
                    onChangeStart: (_) => _undo.add(_plate),
                    onChanged: (v) => setState(() {
                      final holes = List.of(_plate.holes)
                        ..[s] = rebuild(width: v);
                      _plate = _plate.withHoles(holes);
                    }),
                  ),
                ),
                IconButton(
                  tooltip: 'Tourner de 90 degres',
                  onPressed: () =>
                      _replaceSelected(rebuild(horiz: !horizontal)),
                  icon: const Icon(Icons.screen_rotation_alt),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SketchPainter extends CustomPainter {
  _SketchPainter(
      this.plate, this.sel, this.zoom, this.pan, this.accent, this.line);

  final Plate plate;
  final int? sel;
  final double zoom;
  final Offset pan;
  final Color accent, line;

  @override
  void paint(Canvas canvas, Size size) {
    const margin = 28.0;
    final avail = Size(math.max(1, size.width - 2 * margin),
        math.max(1, size.height - 2 * margin));
    var w = avail.width, h = w / plate.aspect;
    if (h > avail.height) {
      h = avail.height;
      w = h * plate.aspect;
    }
    final origin = Offset((size.width - w) / 2, (size.height - h) / 2);
    final c = Offset(size.width / 2, size.height / 2);
    canvas.translate(c.dx + pan.dx, c.dy + pan.dy);
    canvas.scale(zoom);
    canvas.translate(-c.dx, -c.dy);
    final k = 1 / zoom; // keeps line widths and letters the same size on screen

    final plateRect = plateRRect(origin & Size(w, h), plate.corners);
    canvas.drawRRect(plateRect, Paint()..color = line.withValues(alpha: 0.15));
    canvas.drawRRect(
      plateRect,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 * k,
    );

    final groups = plate.similarGroups();
    Color? groupColor(int i) {
      for (var g = 0; g < groups.length; g++) {
        if (groups[g].contains(i)) return groupPalette[g % groupPalette.length];
      }
      return null;
    }

    for (var i = 0; i < plate.holes.length; i++) {
      final hole = plate.holes[i];
      final r = Rect.fromPoints(origin + Offset(hole.x0 * w, hole.y0 * h),
          origin + Offset(hole.x1 * w, hole.y1 * h));
      final shape =
          RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide / 2));
      final selected = sel == i;
      canvas.drawRRect(
          shape,
          Paint()
            ..color = selected
                ? accent.withValues(alpha: 0.25)
                : Colors.black.withValues(alpha: 0.4));
      canvas.drawRRect(
        shape,
        Paint()
          ..color = selected ? accent : (groupColor(i) ?? line)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (selected ? 4 : 2.5) * k,
      );
      final fs = math.max(12 * k, math.min(r.shortestSide * 0.55, 40 * k));
      final tp = TextPainter(
        text: TextSpan(
            text: '${i + 1}',
            style: TextStyle(
                color: selected ? accent : (groupColor(i) ?? line),
                fontSize: fs,
                fontWeight: FontWeight.bold)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, r.center - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_SketchPainter old) => true;
}
