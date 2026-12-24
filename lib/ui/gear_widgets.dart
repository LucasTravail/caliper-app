import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/mesh_smooth.dart';
import '../models/gear.dart';

/// A sample gear used for the drawings (schematics and icons): 18 teeth, to look like a gear whatever the real one is.
const GearSpec _sample = GearSpec(z: 18, mn: 1, faceWidth: 6, bore: 7);

/// The same with a keyway, for the drawings of the keyway measures.
const GearSpec _sampleKey =
    GearSpec(z: 18, mn: 1, faceWidth: 6, bore: 7, keyWidth: 2, keyTotal: 8.2);

Path _outlinePath(GearSpec g, double scale, Offset c, {double rot = 0}) {
  final pts = gearOutline(g, steps: 6);
  final path = Path();
  final cr = math.cos(rot), sr = math.sin(rot);
  for (var i = 0; i < pts.length; i++) {
    final p = pts[i];
    final x = (p.dx * cr - p.dy * sr) * scale + c.dx,
        y = -(p.dx * sr + p.dy * cr) * scale + c.dy;
    i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
  }
  return path..close();
}

void _arrow(Canvas canvas, Offset a, Offset b, String label, Color color,
    {Offset labelShift = const Offset(0, -26)}) {
  final p = Paint()
    ..color = color
    ..strokeWidth = 3.5
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(a, b, p);
  final d = b - a;
  if (d.distance < 1) return;
  final dir = d / d.distance, n = Offset(-dir.dy, dir.dx);
  for (final e in [(a, dir), (b, -dir)]) {
    canvas.drawLine(e.$1, e.$1 + e.$2 * 11 + n * 7, p);
    canvas.drawLine(e.$1, e.$1 + e.$2 * 11 - n * 7, p);
  }
  final tp = TextPainter(
    text: TextSpan(
        text: label,
        style:
            TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.bold)),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, (a + b) / 2 + labelShift - Offset(tp.width / 2, 0));
}

/// Schematic of a gear with the dimension to measure pointed out: front view (tip, root, bore, hub diameter) or side view
/// (face width, hub length).
class GearDiagram extends StatelessWidget {
  const GearDiagram(
      {super.key, required this.dim, required this.letter, this.height = 230});

  final GearDim dim;
  final String letter;
  final double height;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
          color: Colors.black, borderRadius: BorderRadius.circular(12)),
      child: CustomPaint(
          painter: _DiagramPainter(dim, letter, s.primary, s.onSurfaceVariant)),
    );
  }
}

class _DiagramPainter extends CustomPainter {
  _DiagramPainter(this.dim, this.letter, this.accent, this.line);

  final GearDim dim;
  final String letter;
  final Color accent, line;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final fill = Paint()..color = line.withValues(alpha: 0.18);
    final sideView = dim == GearDim.face || dim == GearDim.hubLen;
    final ra = _sample.tipDia / 2;
    final scale = (math.min(size.width, size.height) * 0.36) / ra;
    if (!sideView) {
      final path = _outlinePath(_sample, scale, c);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, stroke);
      final rBore = _sample.bore / 2 * scale;
      final keyed = dim == GearDim.keyWidth || dim == GearDim.keyTotal;
      if (keyed) {
        // the bore with its keyway notch (on the right)
        final ring = gearBoreRing(_sampleKey);
        final kp = Path();
        for (var i = 0; i < ring.length; i++) {
          final p =
              Offset(c.dx + ring[i].dx * scale, c.dy - ring[i].dy * scale);
          i == 0 ? kp.moveTo(p.dx, p.dy) : kp.lineTo(p.dx, p.dy);
        }
        kp.close();
        canvas.drawPath(kp, Paint()..color = Colors.black);
        canvas.drawPath(kp, stroke);
      } else {
        canvas.drawCircle(c, rBore, Paint()..color = Colors.black);
        canvas.drawCircle(c, rBore, stroke);
      }
      final xk = (_sampleKey.keyTotal! - _sampleKey.bore / 2) *
          scale; // bottom of the keyway
      final kw = _sampleKey.keyWidth! / 2 * scale;
      final rHub = rBore * 1.9;
      if (dim == GearDim.hubDia) canvas.drawCircle(c, rHub, stroke);
      switch (dim) {
        case GearDim.tip:
          _arrow(canvas, c + Offset(-ra * scale, 0), c + Offset(ra * scale, 0),
              letter, accent,
              labelShift: const Offset(0, -34));
        case GearDim.root:
          // across two gaps face to face (a gap sits half a tooth pitch from a tooth)
          final a = math.pi / _sample.z, rf = _sample.rootDia / 2 * scale;
          final u = Offset(math.cos(a), -math.sin(a));
          _arrow(canvas, c - u * rf, c + u * rf, letter, accent,
              labelShift: const Offset(0, -32));
        case GearDim.bore:
          _arrow(canvas, c + Offset(-rBore, 0), c + Offset(rBore, 0), letter,
              accent,
              labelShift: const Offset(0, -30));
        case GearDim.hubDia:
          _arrow(
              canvas, c + Offset(-rHub, 0), c + Offset(rHub, 0), letter, accent,
              labelShift: const Offset(0, 8));
        case GearDim.keyWidth:
          // across the notch, a little inside its bottom
          final x = c.dx + xk - 8;
          _arrow(canvas, Offset(x, c.dy - kw), Offset(x, c.dy + kw), letter,
              accent,
              labelShift: const Offset(26, -12));
        case GearDim.keyTotal:
          // from the bore wall opposite the keyway to the bottom of the keyway
          _arrow(
              canvas, c + Offset(-rBore, 0), c + Offset(xk, 0), letter, accent,
              labelShift: const Offset(0, -30));
        default:
          break;
      }
    } else {
      // side view: the toothed disc, a hub on its right
      final h = _sample.tipDia * scale,
          bodyW = size.width * 0.22,
          hubW = size.width * 0.2,
          hubH = h * 0.5;
      final body = Rect.fromCenter(
          center: c + Offset(-hubW / 2, -8), width: bodyW, height: h);
      final hub = Rect.fromLTWH(body.right, c.dy - 8 - hubH / 2, hubW, hubH);
      for (final r in [body, hub]) {
        canvas.drawRect(r, fill);
        canvas.drawRect(r, stroke);
      }
      for (var i = 1; i < 6; i++) {
        final y = body.top + body.height * i / 6;
        canvas.drawLine(Offset(body.left, y), Offset(body.right, y),
            Paint()..color = line.withValues(alpha: 0.25));
      }
      final y = body.bottom + 24;
      if (dim == GearDim.face) {
        _arrow(
            canvas, Offset(body.left, y), Offset(body.right, y), letter, accent,
            labelShift: const Offset(0, 6));
      } else {
        _arrow(
            canvas, Offset(hub.left, y), Offset(hub.right, y), letter, accent,
            labelShift: const Offset(0, 6));
      }
    }
  }

  @override
  bool shouldRepaint(_DiagramPainter old) =>
      old.dim != dim || old.letter != letter;
}

/// Small front view of a given gear (its real tooth profile), for lists.
class GearThumb extends StatelessWidget {
  const GearThumb({super.key, required this.spec, this.size = 72});

  final GearSpec spec;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return CustomPaint(
        size: Size.square(size),
        painter: _ThumbPainter(spec, s.primary, s.onSurfaceVariant));
  }
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter(this.spec, this.accent, this.line);

  final GearSpec spec;
  final Color accent, line;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final scale = size.width * 0.47 / (spec.tipDia / 2);
    final path = _outlinePath(spec, scale, c);
    canvas.drawPath(path, Paint()..color = accent.withValues(alpha: 0.22));
    canvas.drawPath(
        path,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6);
    final rb = spec.bore / 2 * scale;
    canvas.drawCircle(c, rb, Paint()..color = Colors.black);
    canvas.drawCircle(
        c,
        rb,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2);
  }

  @override
  bool shouldRepaint(_ThumbPainter old) => old.spec != spec;
}

/// Drawn icon of a gear type, for the catalogue.
enum GearIconKind { spur, helical, bevel, worm, rack, internal }

class GearIcon extends StatelessWidget {
  const GearIcon({super.key, required this.kind, this.size = 96});

  final GearIconKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return CustomPaint(
        size: Size.square(size),
        painter: _IconPainter(kind, s.primary, s.onSurfaceVariant));
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.kind, this.accent, this.line);

  final GearIconKind kind;
  final Color accent, line;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final fill = Paint()..color = line.withValues(alpha: 0.2);
    final s = size.width;
    switch (kind) {
      case GearIconKind.spur:
        final p = _outlinePath(_sample, s * 0.44 / (_sample.tipDia / 2), c);
        canvas.drawPath(p, fill);
        canvas.drawPath(p, stroke);
        canvas.drawCircle(c, s * 0.1, Paint()..color = Colors.black);
        canvas.drawCircle(c, s * 0.1, stroke);
      case GearIconKind.internal:
        canvas.drawCircle(c, s * 0.46, fill);
        canvas.drawCircle(c, s * 0.46, stroke);
        final p = _outlinePath(_sample, s * 0.34 / (_sample.tipDia / 2), c);
        canvas.drawPath(p, Paint()..color = Colors.black);
        canvas.drawPath(p, stroke);
      case GearIconKind.helical:
        // side view: a body with slanted teeth
        final r = Rect.fromCenter(center: c, width: s * 0.62, height: s * 0.8);
        canvas.drawRect(r, fill);
        canvas.drawRect(r, stroke);
        for (var i = -3; i <= 3; i++) {
          final y = c.dy + i * s * 0.1;
          canvas.drawLine(Offset(r.left, y + s * 0.12),
              Offset(r.right, y - s * 0.12), stroke);
        }
      case GearIconKind.bevel:
        final path = Path()
          ..moveTo(c.dx - s * 0.4, c.dy + s * 0.32)
          ..lineTo(c.dx + s * 0.4, c.dy + s * 0.32)
          ..lineTo(c.dx + s * 0.16, c.dy - s * 0.3)
          ..lineTo(c.dx - s * 0.16, c.dy - s * 0.3)
          ..close();
        canvas.drawPath(path, fill);
        canvas.drawPath(path, stroke);
        for (var i = -3; i <= 3; i++) {
          canvas.drawLine(Offset(c.dx + i * s * 0.11, c.dy + s * 0.32),
              Offset(c.dx + i * s * 0.04, c.dy - s * 0.3), stroke);
        }
      case GearIconKind.worm:
        final r = Rect.fromCenter(center: c, width: s * 0.84, height: s * 0.3);
        canvas.drawRRect(
            RRect.fromRectAndRadius(r, const Radius.circular(6)), fill);
        canvas.drawRRect(
            RRect.fromRectAndRadius(r, const Radius.circular(6)), stroke);
        for (var i = -4; i <= 4; i++) {
          final x = c.dx + i * s * 0.09;
          canvas.drawLine(Offset(x - s * 0.04, r.bottom),
              Offset(x + s * 0.04, r.top), stroke);
        }
      case GearIconKind.rack:
        final r = Rect.fromCenter(
            center: c + Offset(0, s * 0.12), width: s * 0.86, height: s * 0.26);
        canvas.drawRect(r, fill);
        canvas.drawRect(r, stroke);
        for (var i = 0; i < 7; i++) {
          final t = Rect.fromLTWH(r.left + i * r.width / 7 + 3,
              r.top - s * 0.13, r.width / 7 - 6, s * 0.13);
          canvas.drawRect(t, fill);
          canvas.drawRect(t, stroke);
        }
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.kind != kind;
}

/// The 3D gear, shown with flat shading: drag to turn it, pinch to zoom.
/// Something drawn over the 3D view; [project] turns a point of the model (mm) into its position on the screen.
typedef ViewerOverlay = void Function(Canvas canvas, Size size,
    Offset Function(double x, double y, double z) project);

class GearViewer extends StatefulWidget {
  const GearViewer({
    super.key,
    required this.mesh,
    this.height = 300,
    this.yaw = 0.6,
    this.pitch = 1.0,
    this.expand = false,
    this.fullscreenButton = true,
    this.color = const Color(0xFF96AABE),
    this.plate,
    this.onTriangleTap,
    this.onSurfaceTap,
    this.highlight,
    this.smooth = false,
    this.overlay,
    this.zoom = 1,
    this.focus,
    this.animate = false,
  });

  /// First zoom, and the point of the model (mm) at the centre of the view (null: the middle of the part).
  final double zoom;
  final List<double>? focus;

  /// Changes of [yaw], [pitch], [zoom] and [focus] move the camera smoothly to the new view instead of jumping (and the first view
  /// comes in from an overall view); [overlay] fades in once the camera has arrived.
  final bool animate;

  final GearMesh mesh;
  final double height;

  /// Drawn over the part (dimension lines...): [project] gives the screen position of a point of the model (mm), in the current view.
  final ViewerOverlay? overlay;

  /// When set, a tap on the part gives the index of the triangle touched (in [mesh]); the triangles of [highlight] are drawn in orange.
  final void Function(int triangle)? onTriangleTap;

  /// Like [onTriangleTap] but also gives the touched point of the surface (mm, in the frame of [mesh]).
  final void Function(int triangle, List<double> point)? onSurfaceTap;
  final Set<int>? highlight;

  /// Fill the space given by the parent instead of using [height] (the full screen view).
  final bool expand;

  /// Show the button that opens the model on the whole screen.
  final bool fullscreenButton;

  /// The colour of the part, and optionally a plate under it (drawn in grey).
  final Color color;
  final GearMesh? plate;

  /// Draw a CAD part without stripes: long triangles are cut up and the shading is smooth on rounded surfaces. (Triangle numbers given
  /// to [onTriangleTap] and [highlight] stay those of [mesh].)
  final bool smooth;

  /// First point of view: turn about the vertical axis, and tilt (0 = looking straight down, 1.57 = from the side).
  final double yaw, pitch;

  @override
  State<GearViewer> createState() => _GearViewerState();
}

class _GearViewerState extends State<GearViewer>
    with SingleTickerProviderStateMixin {
  late double _yaw = widget.yaw, _pitch = widget.pitch;
  late double _zoom = widget.zoom;
  double _startZoom = 1;

  /// The point of the model at the centre of the view.
  double _fx = 0, _fy = 0, _fz = 0;

  /// The camera move: from the view of the start of the move to the target one.
  late final AnimationController _move = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100))
    ..addListener(_step);
  List<double> _from = const [], _to = const [];
  Offset _panFrom = Offset.zero;
  double _overlayAlpha = 1;
  Offset _pan = Offset.zero; // in pixels, two fingers
  late Float32List _normals; // per triangle
  late Float32List
      _centres; // per triangle (x, y, z), relative to the centre of the part
  late double
      _radius; // distance from the centre of the part to its farthest point, for the scale
  double _cx = 0,
      _cy = 0,
      _cz = 0; // the centre of the bounding box of the part

  @override
  void initState() {
    super.initState();
    _prepare();
    _setFocus(widget.focus);
    if (widget.animate) {
      // come in from an overall view of the whole object
      _yaw = 0.6;
      _pitch = 1.0;
      _zoom = 0.85;
      _fx = _cx;
      _fy = _cy;
      _fz = _cz;
      _overlayAlpha = 0;
      _flyTo();
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  void _setFocus(List<double>? f) {
    _fx = f == null ? _cx : f[0];
    _fy = f == null ? _cy : f[1];
    _fz = f == null ? _cz : f[2];
  }

  List<double> get _target => [
        widget.yaw,
        widget.pitch,
        widget.zoom,
        widget.focus?[0] ?? _cx,
        widget.focus?[1] ?? _cy,
        widget.focus?[2] ?? _cz,
      ];

  /// Starts the move from the current view to the one the widget asks for.
  void _flyTo() {
    var yaw = _yaw;
    final to = _target;
    // the shorter way round
    while (to[0] - yaw > math.pi) {
      yaw += 2 * math.pi;
    }
    while (to[0] - yaw < -math.pi) {
      yaw -= 2 * math.pi;
    }
    _from = [yaw, _pitch, _zoom, _fx, _fy, _fz];
    _to = to;
    _panFrom = _pan;
    _move.forward(from: 0);
  }

  void _step() {
    final t = Curves.easeInOutCubic.transform(_move.value);
    double at(int i) => _from[i] + (_to[i] - _from[i]) * t;
    setState(() {
      _yaw = at(0);
      _pitch = at(1);
      // the zoom moves in proportion: the same speed going in as going out
      _zoom = math.exp(
          math.log(_from[2]) + (math.log(_to[2]) - math.log(_from[2])) * t);
      _fx = at(3);
      _fy = at(4);
      _fz = at(5);
      _pan = Offset.lerp(_panFrom, Offset.zero, t)!;
      _overlayAlpha = ((_move.value - 0.7) / 0.3).clamp(0.0, 1.0);
    });
  }

  @override
  void didUpdateWidget(GearViewer old) {
    super.didUpdateWidget(old);
    if (!identical(old.mesh, widget.mesh) ||
        !identical(old.plate, widget.plate)) {
      _prepare();
      _setFocus(widget.focus);
    }
    final moved = old.yaw != widget.yaw ||
        old.pitch != widget.pitch ||
        old.zoom != widget.zoom ||
        !_sameFocus(old.focus, widget.focus);
    if (widget.animate && moved) {
      _overlayAlpha = 0;
      _flyTo();
    }
  }

  static bool _sameFocus(List<double>? a, List<double>? b) =>
      a == null || b == null
          ? a == b
          : a[0] == b[0] && a[1] == b[1] && a[2] == b[2];

  GearMesh? _scene; // the plate and the part in one list, the plate first
  int _plateTris = 0;
  Float32List? _vnormals; // smooth mode: a normal per corner
  Int32List?
      _origin; // smooth mode: the triangle of widget.mesh each drawn triangle comes from

  void _prepare() {
    final pl = widget.plate;
    SmoothMesh? sm;
    if (widget.smooth && pl == null && widget.mesh.count > 0)
      sm = smoothMesh(widget.mesh.tris);
    _vnormals = sm?.normals;
    _origin = sm?.origin;
    if (pl != null) {
      final all = Float32List(pl.tris.length + widget.mesh.tris.length)
        ..setRange(0, pl.tris.length, pl.tris)
        ..setRange(pl.tris.length, pl.tris.length + widget.mesh.tris.length,
            widget.mesh.tris);
      _scene = GearMesh(all);
      _plateTris = pl.count;
    } else {
      _scene = sm == null ? widget.mesh : GearMesh(sm.tris);
      _plateTris = 0;
    }
    final v = _scene!.tris, n = _scene!.count;
    _normals = Float32List(n * 3);
    _centres = Float32List(n * 3);
    // the middle of the bounding box: a box or a plate is not drawn around the origin like a gear
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = -double.infinity,
        maxY = -double.infinity,
        maxZ = -double.infinity;
    for (var i = 0; i < n * 3; i++) {
      final x = v[i * 3].toDouble(),
          y = v[i * 3 + 1].toDouble(),
          z = v[i * 3 + 2].toDouble();
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (z < minZ) minZ = z;
      if (z > maxZ) maxZ = z;
    }
    if (n == 0) {
      minX = minY = minZ = maxX = maxY = maxZ = 0;
    }
    _cx = (minX + maxX) / 2;
    _cy = (minY + maxY) / 2;
    _cz = (minZ + maxZ) / 2;
    var maxR = 1.0;
    for (var i = 0; i < n; i++) {
      final k = i * 9;
      final ux = v[k + 3] - v[k],
          uy = v[k + 4] - v[k + 1],
          uz = v[k + 5] - v[k + 2];
      final wx = v[k + 6] - v[k],
          wy = v[k + 7] - v[k + 1],
          wz = v[k + 8] - v[k + 2];
      var nx = uy * wz - uz * wy,
          ny = uz * wx - ux * wz,
          nz = ux * wy - uy * wx;
      final l = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (l > 0) {
        nx /= l;
        ny /= l;
        nz /= l;
      }
      _normals[i * 3] = nx;
      _normals[i * 3 + 1] = ny;
      _normals[i * 3 + 2] = nz;
      final mid = [_cx, _cy, _cz];
      for (var q = 0; q < 3; q++) {
        _centres[i * 3 + q] =
            (v[k + q] + v[k + 3 + q] + v[k + 6 + q]) / 3 - mid[q];
      }
      for (var q = 0; q < 3; q++) {
        final dx = v[k + q * 3] - _cx,
            dy = v[k + q * 3 + 1] - _cy,
            dz = v[k + q * 3 + 2] - _cz;
        maxR = math.max(maxR, math.sqrt(dx * dx + dy * dy + dz * dz));
      }
    }
    _radius = maxR;
  }

  /// The triangle of the part under [p] (the nearest one to the viewer), found with the same projection as the drawing.
  void _pick(Offset p) {
    final box = context.findRenderObject();
    if (box is! RenderBox || _scene == null) return;
    final size = box.size;
    final v = _scene!.tris, n = _scene!.count;
    final cyw = math.cos(_yaw),
        syw = math.sin(_yaw),
        cp = math.cos(_pitch),
        sp = math.sin(_pitch);
    final scale = math.min(size.width, size.height) * 0.46 / _radius * _zoom;
    final c = size.center(Offset.zero) + _pan;
    var best = -1;
    var bestDepth = -double.infinity;
    var bA = 0.0, bB = 0.0, bW = 0.0;
    final sx = List<double>.filled(3, 0),
        sy = List<double>.filled(3, 0),
        sz = List<double>.filled(3, 0);
    for (var i = _plateTris; i < n; i++) {
      final nx = _normals[i * 3] * cyw - _normals[i * 3 + 1] * syw;
      final ny0 = _normals[i * 3] * syw + _normals[i * 3 + 1] * cyw;
      final nz = -ny0 * sp + _normals[i * 3 + 2] * cp;
      if (nz <= 0 || nx.isNaN) continue;
      for (var q = 0; q < 3; q++) {
        final k = i * 9 + q * 3;
        final x = v[k] - _fx, y = v[k + 1] - _fy, z = v[k + 2] - _fz;
        final x1 = x * cyw - y * syw, y1 = x * syw + y * cyw;
        sx[q] = c.dx + x1 * scale;
        sy[q] = c.dy - (y1 * cp + z * sp) * scale;
        sz[q] = -y1 * sp + z * cp;
      }
      // barycentric test
      final d =
          (sy[1] - sy[2]) * (sx[0] - sx[2]) + (sx[2] - sx[1]) * (sy[0] - sy[2]);
      if (d.abs() < 1e-9) continue;
      final a = ((sy[1] - sy[2]) * (p.dx - sx[2]) +
              (sx[2] - sx[1]) * (p.dy - sy[2])) /
          d;
      final b = ((sy[2] - sy[0]) * (p.dx - sx[2]) +
              (sx[0] - sx[2]) * (p.dy - sy[2])) /
          d;
      final w = 1 - a - b;
      if (a < 0 || b < 0 || w < 0) continue;
      final depth = a * sz[0] + b * sz[1] + w * sz[2];
      if (depth > bestDepth) {
        bestDepth = depth;
        best = i;
        bA = a;
        bB = b;
        bW = w;
      }
    }
    if (best >= 0) {
      final tri = _origin != null ? _origin![best] : best - _plateTris;
      widget.onTriangleTap?.call(tri);
      if (widget.onSurfaceTap != null) {
        final k = best * 9;
        widget.onSurfaceTap!(tri, [
          for (var q = 0; q < 3; q++)
            bA * v[k + q] + bB * v[k + 3 + q] + bW * v[k + 6 + q]
        ]);
      }
    }
  }

  void _reset() {
    if (widget.animate) {
      _flyTo();
      return;
    }
    setState(() {
      _yaw = widget.yaw;
      _pitch = widget.pitch;
      _zoom = widget.zoom;
      _setFocus(widget.focus);
      _pan = Offset.zero;
    });
  }

  void _fullscreen() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => Scaffold(
        backgroundColor: const Color(0xFF101418),
        body: SafeArea(
          child: Stack(children: [
            Positioned.fill(
              child: GearViewer(
                  mesh: widget.mesh,
                  color: widget.color,
                  plate: widget.plate,
                  expand: true,
                  fullscreenButton: false,
                  smooth: widget.smooth,
                  highlight: widget.highlight,
                  yaw: _yaw,
                  pitch: _pitch),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton.filledTonal(
                tooltip: 'Fermer',
                icon: const Icon(Icons.fullscreen_exit),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Text(
                'Un doigt : tourner   -   deux doigts : zoomer et deplacer   -   double toucher : recentrer',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          ]),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final view = GestureDetector(
      onDoubleTap: _reset,
      onTapUp:
          (widget.onTriangleTap == null && widget.onSurfaceTap == null)
              ? null
              : (d) => _pick(d.localPosition),
      onScaleStart: (_) {
        _move.stop();
        _overlayAlpha = 1;
        _startZoom = _zoom;
      },
      onScaleUpdate: (d) => setState(() {
        if (d.pointerCount >= 2) {
          _zoom = (_startZoom * d.scale).clamp(0.3, 14.0);
          _pan += d.focalPointDelta;
        } else {
          _yaw += d.focalPointDelta.dx * 0.01;
          // a full turn: no stop at the side, the part can be seen from below
          _pitch -= d.focalPointDelta.dy * 0.01;
          if (_pitch > math.pi) _pitch -= 2 * math.pi;
          if (_pitch < -math.pi) _pitch += 2 * math.pi;
        }
      }),
      child: CustomPaint(
        painter: _ViewerPainter(
            _scene!,
            _normals,
            _centres,
            _radius,
            _fx,
            _fy,
            _fz,
            _yaw,
            _pitch,
            _zoom,
            _pan,
            _plateTris,
            widget.color,
            widget.highlight,
            _vnormals,
            _origin,
            widget.overlay,
            _overlayAlpha),
        child: const SizedBox.expand(),
      ),
    );
    return Container(
      height: widget.expand ? null : widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
          color: const Color(0xFF101418),
          borderRadius: BorderRadius.circular(widget.expand ? 0 : 12)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.expand ? 0 : 12),
        child: Stack(children: [
          Positioned.fill(child: view),
          if (widget.fullscreenButton)
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: 'Plein ecran',
                icon: const Icon(Icons.fullscreen, color: Colors.white70),
                onPressed: _fullscreen,
              ),
            ),
        ]),
      ),
    );
  }
}

class _ViewerPainter extends CustomPainter {
  _ViewerPainter(this.mesh, this.normals, this.centres, this.radius, this.cx,
      this.cy, this.cz, this.yaw, this.pitch, this.zoom, this.pan,
      [this.plateTris = 0,
      this.partColor = const Color(0xFF96AABE),
      this.highlight,
      this.vnormals,
      this.origin,
      this.overlay,
      this.overlayAlpha = 1]);

  /// 0 (hidden) to 1: the overlay fades in at the end of a camera move.
  final double overlayAlpha;

  final ViewerOverlay? overlay;

  final GearMesh mesh;
  final Float32List normals, centres;
  final double radius, cx, cy, cz, yaw, pitch, zoom;
  final Offset pan;
  final int plateTris;
  final Color partColor;
  final Set<int>? highlight;

  /// Smooth mode: a normal per corner (9 per triangle) and the original triangle of each one; otherwise null (flat shading).
  final Float32List? vnormals;
  final Int32List? origin;

  @override
  void paint(Canvas canvas, Size size) {
    final n = mesh.count;
    if (n == 0) return;
    // rotation: first about the vertical axis (yaw), then tilt towards the viewer (pitch)
    final cyw = math.cos(yaw),
        syw = math.sin(yaw),
        cp = math.cos(pitch),
        sp = math.sin(pitch);
    (double, double, double) rot(double x, double y, double z) {
      final x1 = x * cyw - y * syw, y1 = x * syw + y * cyw;
      // screen x, screen y (up), depth (towards the viewer): seen from above and in front, the +Z side up
      return (x1, y1 * cp + z * sp, -y1 * sp + z * cp);
    }

    final scale = math.min(size.width, size.height) * 0.46 / radius * zoom;
    final c = size.center(Offset.zero) + pan;
    const light = (-0.35, 0.55, 0.76);
    final order = <int>[];
    final depth = Float32List(n);
    final shade = Float32List(n);
    for (var i = 0; i < n; i++) {
      final (nx, ny, nz) = rot(normals[i * 3].toDouble(),
          normals[i * 3 + 1].toDouble(), normals[i * 3 + 2].toDouble());
      if (nz <= 0) continue; // faces turned away
      if (i < plateTris && cp < 0)
        continue; // seen from below, the plate would hide the part
      final (_, _, dz) = rot(centres[i * 3].toDouble(),
          centres[i * 3 + 1].toDouble(), centres[i * 3 + 2].toDouble());
      // the plate is one big flat piece under the part: drawn first, not sorted with the small triangles
      depth[i] = i < plateTris ? -1e9 : dz;
      shade[i] = 0.28 +
          0.72 * math.max(0, nx * light.$1 + ny * light.$2 + nz * light.$3);
      order.add(i);
    }
    order.sort((a, b) => depth[a].compareTo(depth[b])); // far to near
    final pos = Float32List(order.length * 6);
    final col = Int32List(order.length * 3);
    final v = mesh.tris;
    int shaded(Color base, double s) => Color.fromARGB(
            255,
            ((base.r * 255) * s + 26).round().clamp(0, 255),
            ((base.g * 255) * s + 26).round().clamp(0, 255),
            ((base.b * 255) * s + 26).round().clamp(0, 255))
        .toARGB32();
    for (var t = 0; t < order.length; t++) {
      final i = order[t];
      final base = i < plateTris
          ? const Color(0xFF3A4048)
          : (highlight != null &&
                  highlight!
                      .contains((origin != null ? origin![i] : i - plateTris))
              ? const Color(0xFFFF9800)
              : partColor);
      final flat = shade[i];
      for (var q = 0; q < 3; q++) {
        final k = i * 9 + q * 3;
        final (x, y, _) = rot(v[k] - cx, v[k + 1] - cy, v[k + 2] - cz);
        pos[t * 6 + q * 2] = (c.dx + x * scale);
        pos[t * 6 + q * 2 + 1] = (c.dy - y * scale);
        if (vnormals != null) {
          final (nx, ny, nz) = rot(vnormals![k].toDouble(),
              vnormals![k + 1].toDouble(), vnormals![k + 2].toDouble());
          col[t * 3 + q] = shaded(
              base,
              0.28 +
                  0.72 *
                      math.max(
                          0, nx * light.$1 + ny * light.$2 + nz * light.$3));
        } else {
          col[t * 3 + q] = shaded(base, flat);
        }
      }
    }
    final vertices = ui.Vertices.raw(ui.VertexMode.triangles, pos, colors: col);
    canvas.drawVertices(vertices, BlendMode.srcOver, Paint());
    if (overlay != null && overlayAlpha > 0) {
      if (overlayAlpha < 1) {
        canvas.saveLayer(Offset.zero & size,
            Paint()..color = Color.fromRGBO(0, 0, 0, overlayAlpha));
      }
      overlay!(canvas, size, (x, y, z) {
        final (sx, sy, _) = rot(x - cx, y - cy, z - cz);
        return Offset(c.dx + sx * scale, c.dy - sy * scale);
      });
      if (overlayAlpha < 1) canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ViewerPainter old) => true;
}

/// A picture (PNG) of a 3D part seen from the front and above, to show in a list. Null if there is nothing to draw.
Future<Uint8List?> renderMeshPng(GearMesh source,
    {int size = 256,
    Color color = const Color(0xFF2F8CFF),
    bool smooth = false,
    double yaw = 0.6,
    double pitch = 0.9,
    ViewerOverlay? overlay}) async {
  if (source.count == 0) return null;
  var mesh = source;
  Float32List? vn;
  if (smooth) {
    final sm = smoothMesh(source.tris);
    mesh = GearMesh(sm.tris);
    vn = sm.normals;
  }
  final n = mesh.count;
  final v = mesh.tris;
  var lo = [double.infinity, double.infinity, double.infinity],
      hi = [-double.infinity, -double.infinity, -double.infinity];
  for (var i = 0; i < n * 3; i++) {
    for (var q = 0; q < 3; q++) {
      final x = v[i * 3 + q].toDouble();
      if (x < lo[q]) lo[q] = x;
      if (x > hi[q]) hi[q] = x;
    }
  }
  final mid = [for (var q = 0; q < 3; q++) (lo[q] + hi[q]) / 2];
  final normals = Float32List(n * 3), centres = Float32List(n * 3);
  var maxR = 1.0;
  for (var i = 0; i < n; i++) {
    final k = i * 9;
    final ux = v[k + 3] - v[k],
        uy = v[k + 4] - v[k + 1],
        uz = v[k + 5] - v[k + 2];
    final wx = v[k + 6] - v[k],
        wy = v[k + 7] - v[k + 1],
        wz = v[k + 8] - v[k + 2];
    var nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (l > 0) {
      nx /= l;
      ny /= l;
      nz /= l;
    }
    normals[i * 3] = nx;
    normals[i * 3 + 1] = ny;
    normals[i * 3 + 2] = nz;
    for (var q = 0; q < 3; q++) {
      centres[i * 3 + q] =
          (v[k + q] + v[k + 3 + q] + v[k + 6 + q]) / 3 - mid[q];
      final dx = v[k + q * 3] - mid[0],
          dy = v[k + q * 3 + 1] - mid[1],
          dz = v[k + q * 3 + 2] - mid[2];
      maxR = math.max(maxR, math.sqrt(dx * dx + dy * dy + dz * dz));
    }
  }
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final s = size.toDouble();
  _ViewerPainter(mesh, normals, centres, maxR, mid[0], mid[1], mid[2], yaw,
          pitch, 1.0, Offset.zero, 0, color, null, vn, null, overlay)
      .paint(canvas, Size(s, s));
  final img = await rec.endRecording().toImage(size, size);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  return bytes?.buffer.asUint8List();
}
