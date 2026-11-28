import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Numbers the points by going round their centre (clockwise on screen), so the count can be read and checked tooth by tooth.
List<int> orderAroundCentre(List<Offset> pts) {
  if (pts.isEmpty) return const [];
  final c = Offset(pts.fold<double>(0, (s, p) => s + p.dx) / pts.length,
      pts.fold<double>(0, (s, p) => s + p.dy) / pts.length);
  final idx = List.generate(pts.length, (i) => i);
  double angle(Offset p) => math.atan2(p.dy - c.dy, p.dx - c.dx);
  idx.sort((a, b) => angle(pts[a]).compareTo(angle(pts[b])));
  return idx;
}

/// The photo with a numbered dot on every tooth, drawn over it (positions are fractions of the picture).
class TeethOverlay extends StatefulWidget {
  const TeethOverlay(
      {super.key,
      required this.photo,
      required this.points,
      this.height = 150});

  final Uint8List photo;
  final List<Offset> points;
  final double height;

  @override
  State<TeethOverlay> createState() => _TeethOverlayState();
}

class _TeethOverlayState extends State<TeethOverlay> {
  double? _aspect;

  @override
  void initState() {
    super.initState();
    ui.decodeImageFromList(widget.photo, (img) {
      if (mounted) setState(() => _aspect = img.width / img.height);
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = _aspect;
    return SizedBox(
      height: widget.height,
      child: a == null
          ? const SizedBox.shrink()
          : Center(
              // the dots are positioned on the picture itself, so the box has exactly the photo's proportions
              child: AspectRatio(
                aspectRatio: a,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(widget.photo, fit: BoxFit.fill)),
                    CustomPaint(
                        painter: _DotsPainter(widget.points, const Size(1, 1),
                            small: true)),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Full-screen check of the tooth count: pinch to zoom, tap a dot to remove it, tap a missing tooth to add a dot. Returns the
/// corrected points (or null if the user leaves without validating).
class TeethCounterPage extends StatefulWidget {
  const TeethCounterPage(
      {super.key, required this.photo, required this.points});

  final Uint8List photo;
  final List<Offset> points;

  @override
  State<TeethCounterPage> createState() => _TeethCounterPageState();
}

class _TeethCounterPageState extends State<TeethCounterPage> {
  late List<Offset> _pts = List.of(widget.points);
  final List<List<Offset>> _undo = [];
  double? _aspect; // width / height of the photo

  @override
  void initState() {
    super.initState();
    ui.decodeImageFromList(widget.photo, (img) {
      if (mounted) setState(() => _aspect = img.width / img.height);
    });
  }

  void _change(List<Offset> next) {
    _undo.add(_pts);
    setState(() => _pts = next);
  }

  void _tap(Offset local, Size size) {
    final n = Offset(local.dx / size.width, local.dy / size.height);
    // a tap on a dot removes it (the radius is a fraction of the picture width), anywhere else adds one
    final radius = 0.03;
    var best = -1;
    var bestD = double.infinity;
    for (var i = 0; i < _pts.length; i++) {
      final d = math.sqrt(math.pow((_pts[i].dx - n.dx) * size.width, 2) +
              math.pow((_pts[i].dy - n.dy) * size.height, 2)) /
          size.width;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    if (best >= 0 && bestD < radius) {
      _change([
        for (var i = 0; i < _pts.length; i++)
          if (i != best) _pts[i]
      ]);
    } else {
      _change([..._pts, n]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Compter les dents'),
        actions: [
          IconButton(
            tooltip: 'Annuler',
            onPressed: _undo.isEmpty
                ? null
                : () => setState(() => _pts = _undo.removeLast()),
            icon: const Icon(Icons.undo),
          ),
          IconButton(
              tooltip: 'Tout effacer',
              onPressed: _pts.isEmpty ? null : () => _change([]),
              icon: const Icon(Icons.delete_sweep_outlined)),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Text('${_pts.length}',
                      style: text.displayMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'dents pointees. Touchez un point pour l\'enlever, touchez une dent oubliee pour l\'ajouter. '
                      'Pincez pour zoomer. Ne comptez que le tour visible : si une partie est cachee, comptez-la a part.',
                      style: text.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _aspect == null
                  ? const Center(child: CircularProgressIndicator())
                  : InteractiveViewer(
                      maxScale: 10,
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: _aspect!,
                          child: LayoutBuilder(
                            builder: (context, box) {
                              final size = Size(box.maxWidth, box.maxHeight);
                              return GestureDetector(
                                onTapUp: (d) => _tap(d.localPosition, size),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.memory(widget.photo,
                                        fit: BoxFit.fill),
                                    CustomPaint(
                                        painter: _DotsPainter(_pts, size)),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, _pts),
                  child: Text('Valider : ${_pts.length} dents'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.points, this.layout, {this.small = false});

  final List<Offset> points;
  final Size
      layout; // only used to know that the painter is repainted when points change
  final bool small;

  @override
  void paint(Canvas canvas, Size size) {
    final order = orderAroundCentre(points);
    final r = math.max(small ? 2.5 : 7.0, size.width * (small ? 0.012 : 0.017));
    final fill = Paint()
      ..color = const Color(0xFFFFC107).withValues(alpha: 0.9);
    final ring = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = small ? 1 : 1.5;
    for (var k = 0; k < order.length; k++) {
      final p = Offset(
          points[order[k]].dx * size.width, points[order[k]].dy * size.height);
      canvas.drawCircle(p, r, fill);
      canvas.drawCircle(p, r, ring);
      if (!small) {
        final tp = TextPainter(
          text: TextSpan(
              text: '${k + 1}',
              style: TextStyle(
                  color: Colors.black,
                  fontSize: r * 1.15,
                  fontWeight: FontWeight.bold)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => true;
}
