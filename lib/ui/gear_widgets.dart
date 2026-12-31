import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/mesh_bsp.dart';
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

/// Past this many triangles, a [GearViewer] makes its smooth normals and its drawing order in the background: on a phone they can
/// take seconds, and the screen would freeze (Android then closes the app). The part is drawn at once, sorted by depth.
int gearViewerBackgroundFrom = 12000;

/// Ties the camera of a viewer to another one (the test bench on PC, old and new side by side): [send] is told every move
/// made by hand, [incoming] moves this one. A camera is [yaw, pitch, zoom, pan x, pan y].
class ViewLink {
  final incoming = ValueNotifier<List<double>?>(null);
  void Function(List<double> camera)? send;
}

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
    this.partOf,
    this.partColors = const [],
    this.hiddenParts = const {},
    this.cut,
    this.colors,
    this.link,
  });

  /// The camera shared with another viewer; the mouse wheel then zooms too.
  final ViewLink? link;

  /// The colour of each triangle of [mesh] (0xAARRGGBB, 0: the colour of its piece), as the assistant gave them; null: none.
  final Uint32List? colors;

  /// A section plane [nx, ny, nz, d] (n of length 1): what is on the side n.p > d is not drawn, and the cut face is filled.
  final List<double>? cut;

  /// Several pieces: the piece of each triangle of [mesh], the colour of each piece, and the pieces not shown (not drawn, not touched).
  final Uint16List? partOf;
  final List<Color> partColors;
  final Set<int> hiddenParts;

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

  void _follow() {
    final c = widget.link?.incoming.value;
    if (c == null || !mounted) return;
    _move.stop();
    setState(() {
      _yaw = c[0];
      _pitch = c[1];
      _zoom = c[2];
      _pan = Offset(c[3], c[4]);
    });
  }

  void _tell() => widget.link?.send?.call([_yaw, _pitch, _zoom, _pan.dx, _pan.dy]);

  @override
  void initState() {
    super.initState();
    widget.link?.incoming.addListener(_follow);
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
    widget.link?.incoming.removeListener(_follow);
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
  MeshBsp?
      _bsp; // the order of the triangles of the part (no plate), the triangles of _scene
  int _plateTris = 0;
  Float32List? _vnormals; // smooth mode: a normal per corner
  Int32List?
      _origin; // smooth mode: the triangle of widget.mesh each drawn triangle comes from

  /// The background work under way (see [gearViewerBackgroundFrom]): a newer one makes its result useless.
  int _job = 0;

  /// The drawing order is being made in the background: a spinner, not the part drawn badly.
  bool _waiting = false;

  void _prepare() {
    final pl = widget.plate;
    final job = ++_job;
    if (pl == null && widget.mesh.count >= gearViewerBackgroundFrom) {
      _prepareWith(null, null);
      _waiting = true;
      unawaited(_inBackground(widget.mesh.tris, widget.smooth).then((r) {
        if (!mounted || job != _job) return;
        setState(() {
          _waiting = false;
          _prepareWith(r.$1, r.$2);
        });
      }, onError: (Object e) {
        debugPrint('GearViewer: $e');
        if (mounted && job == _job) setState(() => _waiting = false);
      }));
      return;
    }
    _waiting = false;
    SmoothMesh? sm;
    MeshBsp? bsp;
    if (pl == null && widget.mesh.count > 0) {
      // smooth normals (no cutting up: the tree gives the right order), then the tree that draws far to near exactly
      if (widget.smooth) {
        sm = smoothMesh(widget.mesh.tris,
            maxEdge: double.infinity, maxTriangles: 1 << 30);
      }
      bsp = buildBsp(sm?.tris ?? widget.mesh.tris,
          normals: sm?.normals, origin: sm?.origin);
    }
    _prepareWith(sm, bsp);
  }

  /// The smooth normals and the tree, in another isolate. Static: the function sent there must not hold this State (it could
  /// not be sent, and the part would stay drawn roughly).
  static Future<(SmoothMesh?, MeshBsp)> _inBackground(
          Float32List tris, bool smooth) =>
      Isolate.run(() {
        final sm = smooth
            ? smoothMesh(tris, maxEdge: double.infinity, maxTriangles: 1 << 30)
            : null;
        return (
          sm,
          buildBsp(sm?.tris ?? tris, normals: sm?.normals, origin: sm?.origin)
        );
      });

  void _prepareWith(SmoothMesh? sm, MeshBsp? bsp) {
    final pl = widget.plate;
    _bsp = bsp;
    _vnormals = bsp?.normals ?? sm?.normals;
    _origin = bsp?.origin ?? sm?.origin;
    if (pl != null) {
      final all = Float32List(pl.tris.length + widget.mesh.tris.length)
        ..setRange(0, pl.tris.length, pl.tris)
        ..setRange(pl.tris.length, pl.tris.length + widget.mesh.tris.length,
            widget.mesh.tris);
      _scene = GearMesh(all);
      _plateTris = pl.count;
    } else {
      _scene = bsp != null
          ? GearMesh(bsp.tris)
          : (sm == null ? widget.mesh : GearMesh(sm.tris));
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
      if (widget.partOf != null && widget.hiddenParts.isNotEmpty) {
        final o = _origin != null ? _origin![i] : i - _plateTris;
        if (o < widget.partOf!.length &&
            widget.hiddenParts.contains(widget.partOf![o])) continue;
      }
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
      if (widget.cut != null) {
        // the touched point itself must be on the kept side of the section
        final k = i * 9, pl = widget.cut!;
        var dist = -pl[3];
        for (var q = 0; q < 3; q++) {
          dist += pl[q] * (a * v[k + q] + b * v[k + 3 + q] + w * v[k + 6 + q]);
        }
        if (dist > 0) continue;
      }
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
      onTapUp: (widget.onTriangleTap == null && widget.onSurfaceTap == null)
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
        _tell();
      }),
      child: _waiting
          ? const Center(
              child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.5)))
          : CustomPaint(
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
                  _overlayAlpha,
                  widget.partOf,
                  widget.partColors,
                  widget.hiddenParts,
                  widget.cut,
                  _bsp,
                  widget.colors),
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
          Positioned.fill(
              child: widget.link == null
                  ? view
                  : Listener(
                      onPointerSignal: (e) {
                        if (e is! PointerScrollEvent) return;
                        setState(() => _zoom =
                            (_zoom * math.exp(-e.scrollDelta.dy * 0.001))
                                .clamp(0.3, 14.0));
                        _tell();
                      },
                      child: view)),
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
      this.overlayAlpha = 1,
      this.partOf,
      this.partColors = const [],
      this.hiddenParts = const {},
      this.cut,
      this.bsp,
      this.colors]);

  /// The colour of each triangle of the part given (0: the colour of its piece).
  final Uint32List? colors;

  /// The colour of a triangle of the drawn scene, as given or of its piece (without the highlight).
  Color _colorOf(int i) {
    if (i < plateTris) return const Color(0xFF3A4048);
    final o = origin != null ? origin![i] : i - plateTris;
    if (colors != null && o < colors!.length && colors![o] != 0) {
      return Color(colors![o]);
    }
    final p = _part(i);
    return p != null && partColors.isNotEmpty
        ? partColors[p % partColors.length]
        : partColor;
  }

  /// The tree that gives the triangles far to near (null: sorted by the depth of their centres).
  final MeshBsp? bsp;

  final List<double>? cut;

  final Uint16List? partOf;
  final List<Color> partColors;
  final Set<int> hiddenParts;

  /// The piece of a triangle of the drawn scene (null: no pieces, or the plate).
  int? _part(int i) {
    if (partOf == null || i < plateTris) return null;
    final o = origin != null ? origin![i] : i - plateTris;
    return o < partOf!.length ? partOf![o] : null;
  }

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
    // With a section, every triangle crossing the plane is cut exactly on it (the kept part, 1 or 2 triangles): the edge of the cut is a
    // straight line, as in a CAD section view. Without one, the triangles of the mesh are drawn as they are.
    final v0 = mesh.tris;
    var m = n;
    Float32List pv = v0; // corner positions, 9 per drawn triangle
    Float32List? pn = vnormals; // corner normals (smooth mode)
    Int32List? src; // the triangle of the scene each drawn triangle comes from
    // the outline of the cut: x, y, z, x, y, z per segment, and the piece of each segment (-1: none)
    final segs = <double>[];
    final segColor =
        <int>[]; // the colour of the triangle each segment comes from
    if (cut != null) {
      final pnx = cut![0], pny = cut![1], pnz = cut![2], at = cut![3];
      pv = Float32List(n * 18);
      pn = vnormals != null ? Float32List(n * 18) : null;
      src = Int32List(n * 2);
      m = 0;
      final d = List<double>.filled(3, 0);
      final poly =
          List<int>.filled(8, 0); // corner pairs (a, b) of the clipped polygon
      final pt = List<double>.filled(8, 0); // and the place between them (0: a)
      for (var i = 0; i < n; i++) {
        var outN = 0;
        if (i >= plateTris) {
          for (var q = 0; q < 3; q++) {
            final k = i * 9 + q * 3;
            d[q] = pnx * v0[k] + pny * v0[k + 1] + pnz * v0[k + 2] - at;
            if (d[q] > 0) outN++;
          }
        }
        if (outN == 3) continue; // all cut away
        if (outN == 0) {
          // all kept
          pv.setRange(m * 9, m * 9 + 9, v0, i * 9);
          if (pn != null) pn.setRange(m * 9, m * 9 + 9, vnormals!, i * 9);
          src[m++] = i;
          continue;
        }
        // clip against the plane: keep the side d <= 0
        var c = 0;
        final cross = <int>[];
        for (var q = 0; q < 3; q++) {
          final r = (q + 1) % 3;
          if (d[q] <= 0) {
            poly[c * 2] = q;
            poly[c * 2 + 1] = q;
            pt[c++] = 0;
          }
          if ((d[q] <= 0) != (d[r] <= 0)) {
            poly[c * 2] = q;
            poly[c * 2 + 1] = r;
            pt[c] = d[q] / (d[q] - d[r]);
            cross.add(c++);
          }
        }
        for (var f = 1; f + 1 < c; f++) {
          for (final (slot, e) in [(0, 0), (1, f), (2, f + 1)]) {
            final k = m * 9 + slot * 3; // corner [slot] of the drawn triangle
            for (var q = 0; q < 3; q++) {
              final ka = i * 9 + poly[e * 2] * 3 + q,
                  kb = i * 9 + poly[e * 2 + 1] * 3 + q;
              pv[k + q] = v0[ka] + (v0[kb] - v0[ka]) * pt[e];
              if (pn != null) {
                pn[k + q] =
                    vnormals![ka] + (vnormals![kb] - vnormals![ka]) * pt[e];
              }
            }
          }
          src[m++] = i;
        }
        final hid = _part(i);
        if (cross.length == 2 && (hid == null || !hiddenParts.contains(hid))) {
          for (final e in cross) {
            for (var q = 0; q < 3; q++) {
              final ka = i * 9 + poly[e * 2] * 3 + q,
                  kb = i * 9 + poly[e * 2 + 1] * 3 + q;
              segs.add(v0[ka] + (v0[kb] - v0[ka]) * pt[e]);
            }
          }
          segColor.add(_colorOf(i).toARGB32());
        }
      }
    }
    int from(int j) => src != null ? src[j] : j;
    // the rotation, written out (hot loops: no records, no objects per triangle)
    final r00 = cyw, r01 = -syw;
    final r10 = syw * cp, r11 = cyw * cp, r12 = sp;
    final r20 = -syw * sp, r21 = -cyw * sp, r22 = cp;
    const lx = -0.35, ly = 0.55, lz = 0.76;
    final visible = Int32List(m);
    var nv = 0;
    final depth = Float32List(m);
    final shade = Float32List(m);
    for (var j = 0; j < m; j++) {
      final i = from(j);
      final ax = normals[i * 3],
          ay = normals[i * 3 + 1],
          az = normals[i * 3 + 2];
      final nz = ax * r20 + ay * r21 + az * r22;
      if (nz <= 0) continue; // faces turned away are not drawn
      final pp = _part(i);
      if (pp != null && hiddenParts.contains(pp)) continue; // piece not shown
      if (i < plateTris && cp < 0) {
        continue; // seen from below, the plate would hide the part
      }
      final k = j * 9;
      final mx = (pv[k] + pv[k + 3] + pv[k + 6]) / 3,
          my = (pv[k + 1] + pv[k + 4] + pv[k + 7]) / 3,
          mz = (pv[k + 2] + pv[k + 5] + pv[k + 8]) / 3;
      // the plate is one big flat piece under the part: drawn first, not sorted with the small triangles
      depth[j] = i < plateTris ? -1e9 : mx * r20 + my * r21 + mz * r22;
      final nx = ax * r00 + ay * r01, ny = ax * r10 + ay * r11 + az * r12;
      final l = nx * lx + ny * ly + nz * lz;
      shade[j] = 0.28 + 0.72 * (l > 0 ? l : 0);
      visible[nv++] = j;
    }
    var order = Int32List.sublistView(visible, 0, nv);
    if (bsp != null && bsp!.count == n) {
      // far to near from the tree, each triangle with its pieces left by the section
      final vis = Uint8List(m);
      for (var t = 0; t < nv; t++) {
        vis[visible[t]] = 1;
      }
      final tree = bsp!.order(-sp * syw, -sp * cyw, cp);
      final out = Int32List(nv);
      var o = 0;
      if (src == null) {
        for (final i in tree) {
          if (vis[i] != 0) out[o++] = i;
        }
      } else {
        final start = Int32List(n)..fillRange(0, n, -1);
        final cnt = Int32List(n);
        for (var j = 0; j < m; j++) {
          if (start[src[j]] < 0) start[src[j]] = j;
          cnt[src[j]]++;
        }
        for (final i in tree) {
          for (var j = start[i]; j >= 0 && j < start[i] + cnt[i]; j++) {
            if (vis[j] != 0 && o < nv) out[o++] = j;
          }
        }
      }
      order = Int32List.sublistView(out, 0, o);
    } else {
      final list = order.toList()
        ..sort((a, b) => depth[a].compareTo(depth[b])); // far to near
      order = Int32List.fromList(list);
    }
    final pos = Float32List(order.length * 6);
    final col = Int32List(order.length * 3);
    // the base colour of each piece / element as an int, then shaded with int arithmetic
    int shaded(int base, double s) {
      final r = (((base >> 16) & 255) * s + 26).round(),
          g = (((base >> 8) & 255) * s + 26).round(),
          b = ((base & 255) * s + 26).round();
      return 0xFF000000 |
          ((r > 255 ? 255 : r) << 16) |
          ((g > 255 ? 255 : g) << 8) |
          (b > 255 ? 255 : b);
    }

    final partInt = partColor.toARGB32();
    final partInts = [for (final c in partColors) c.toARGB32()];
    int baseOf(int i) {
      if (i < plateTris) return 0xFF3A4048;
      final o = origin != null ? origin![i] : i - plateTris;
      if (highlight != null && highlight!.contains(o)) return 0xFFFF9800;
      if (colors != null && o < colors!.length && colors![o] != 0) {
        return colors![o];
      }
      final p = _part(i);
      return p != null && partInts.isNotEmpty
          ? partInts[p % partInts.length]
          : partInt;
    }

    final ox = c.dx, oy = c.dy;
    for (var t = 0; t < order.length; t++) {
      final j = order[t], i = from(j);
      final base = baseOf(i);
      final flat = shade[j];
      final b = t * 6;
      for (var q = 0; q < 3; q++) {
        final k = j * 9 + q * 3;
        final x = pv[k] - cx, y = pv[k + 1] - cy, z = pv[k + 2] - cz;
        pos[b + q * 2] = ox + (x * r00 + y * r01) * scale;
        pos[b + q * 2 + 1] = oy - (x * r10 + y * r11 + z * r12) * scale;
        if (pn != null) {
          final ax = pn[k], ay = pn[k + 1], az = pn[k + 2];
          final l = (ax * r00 + ay * r01) * lx +
              (ax * r10 + ay * r11 + az * r12) * ly +
              (ax * r20 + ay * r21 + az * r22) * lz;
          col[t * 3 + q] = shaded(base, 0.28 + 0.72 * (l > 0 ? l : 0));
        } else {
          col[t * 3 + q] = shaded(base, flat);
        }
      }
      // a little wider (0.4 px from its middle), so that no crack shows between two triangles side by side
      final mx = (pos[b] + pos[b + 2] + pos[b + 4]) / 3,
          my = (pos[b + 1] + pos[b + 3] + pos[b + 5]) / 3;
      for (var q = 0; q < 3; q++) {
        final dx = pos[b + q * 2] - mx, dy = pos[b + q * 2 + 1] - my;
        final l = math.sqrt(dx * dx + dy * dy);
        if (l > 1e-6) {
          pos[b + q * 2] += dx / l * 0.4;
          pos[b + q * 2 + 1] += dy / l * 0.4;
        }
      }
    }
    final vertices = ui.Vertices.raw(ui.VertexMode.triangles, pos, colors: col);
    canvas.drawVertices(vertices, BlendMode.srcOver, Paint());
    if (cut != null && segs.isNotEmpty) {
      // The cut face, as in a CAD section view: the segments where the plane cuts the triangles are joined into closed outlines and
      // filled (holes stay open). Seen from the cut side, the plane is in front of everything kept, so it is drawn last; seen from
      // the other side, the part hides it.
      final (_, _, fz) = rot(cut![0], cut![1], cut![2]);
      if (fz > 0) {
        // e: segment * 2 + end
        Offset at(int e) {
          final k = e * 3;
          final (x, y, _) =
              rot(segs[k] - cx, segs[k + 1] - cy, segs[k + 2] - cz);
          return Offset(c.dx + x * scale, c.dy - y * scale);
        }

        // the same point, met from the two triangles of an edge, rounded to 1/100 mm
        String key(int e) =>
            '${(segs[e * 3] * 100).round()},${(segs[e * 3 + 1] * 100).round()},${(segs[e * 3 + 2] * 100).round()}';
        final line = Paint()
          ..color = const Color(0xFF15181C)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..strokeJoin = StrokeJoin.round;
        // one cut face per colour: each element of a piece keeps its colour on the cut
        for (final p in {...segColor}) {
          final ends = <String, List<int>>{};
          for (var g = 0; g < segColor.length; g++) {
            if (segColor[g] != p) continue;
            (ends[key(g * 2)] ??= []).add(g * 2);
            (ends[key(g * 2 + 1)] ??= []).add(g * 2 + 1);
          }
          final used = <int>{};
          final path = Path()..fillType = PathFillType.evenOdd;
          for (var g = 0; g < segColor.length; g++) {
            if (segColor[g] != p || used.contains(g)) continue;
            final start = at(g * 2);
            path.moveTo(start.dx, start.dy);
            var end = g * 2 + 1;
            used.add(g);
            while (true) {
              final o = at(end);
              path.lineTo(o.dx, o.dy);
              final next = ends[key(end)]
                  ?.where((e) => !used.contains(e ~/ 2))
                  .firstOrNull;
              if (next == null) break;
              used.add(next ~/ 2);
              end = next ^ 1; // the other end of the next segment
            }
            path.close();
          }
          final base = Color(p);
          // lighter than the faces of the piece, as in a CAD section view: the cut face stands out
          canvas.drawPath(
              path, Paint()..color = Color.lerp(base, Colors.white, 0.45)!);
          canvas.drawPath(path, line);
        }
      }
    }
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
