import 'dart:ui' as ui;

import 'package:caliper_app/dxf/dxf.dart';
import 'package:caliper_app/ui/plate_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 100 x 40 plate with 8 mm rounded corners and two holes, far from the origin (like a plate drawn anywhere).
List<DxfEntity> _plate({double dx = 0, double dy = 0}) => [
      DxfLine(dx + 8, dy, dx + 92, dy),
      DxfLine(dx + 100, dy + 8, dx + 100, dy + 32),
      DxfLine(dx + 92, dy + 40, dx + 8, dy + 40),
      DxfLine(dx, dy + 32, dx, dy + 8),
      DxfArc(dx + 92, dy + 8, 8, 270, 360),
      DxfArc(dx + 92, dy + 32, 8, 0, 90),
      DxfArc(dx + 8, dy + 32, 8, 90, 180),
      DxfArc(dx + 8, dy + 8, 8, 180, 270),
      DxfCircle(dx + 25, dy + 20, 5),
      DxfCircle(dx + 75, dy + 20, 5),
    ];

void main() {
  test('the bounds of arcs follow the arc, not its whole circle', () {
    final b = dxfBounds(_plate());
    expect(b.minX, closeTo(0, 1e-9));
    expect(b.maxX, closeTo(100, 1e-9));
    expect(b.minY, closeTo(0, 1e-9));
    expect(b.maxY, closeTo(40, 1e-9));
    // a quarter arc alone
    final q = dxfBounds([DxfArc(0, 0, 10, 0, 90)]);
    expect(q.minX, closeTo(0, 1e-9));
    expect(q.maxX, closeTo(10, 1e-9));
    expect(q.maxY, closeTo(10, 1e-9));
    expect(q.minY, closeTo(0, 1e-9));
  });

  /// Draws the preview and returns the box of the lit pixels: left, top, right, bottom.
  Future<List<int>> lit(WidgetTester tester, List<DxfEntity> e, double w, double h) async {
    final key = GlobalKey();
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(width: w, child: DxfPreview(entities: e, height: h)),
          ),
        ),
      ),
    ));
    late List<int> box;
    await tester.runAsync(() async {
      final r = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await r.toImage();
      final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      var l = img.width, t = img.height, rr = 0, bb = 0;
      for (var y = 0; y < img.height; y++) {
        for (var x = 0; x < img.width; x++) {
          final i = (y * img.width + x) * 4;
          if (data.getUint8(i) + data.getUint8(i + 1) + data.getUint8(i + 2) > 90) {
            if (x < l) l = x;
            if (x > rr) rr = x;
            if (y < t) t = y;
            if (y > bb) bb = y;
          }
        }
      }
      box = [l, t, rr, bb, img.width, img.height];
    });
    return box;
  }

  for (final size in [const Size(72, 72), const Size(320, 200), const Size(200, 320)]) {
    testWidgets('centred and well filled in ${size.width.toInt()} x ${size.height.toInt()}',
        (tester) async {
      // far from the origin: the old preview anchored the drawing at (0, 0)
      final b = await lit(tester, _plate(dx: 500, dy: 300), size.width, size.height);
      final l = b[0], t = b[1], r = b[2], bo = b[3], w = b[4], h = b[5];
      expect((l - (w - 1 - r)).abs(), lessThanOrEqualTo(3), reason: 'left $l right ${w - 1 - r}');
      expect((t - (h - 1 - bo)).abs(), lessThanOrEqualTo(3), reason: 'top $t bottom ${h - 1 - bo}');
      // the drawing uses most of the width of this wide plate (or of the height for the tall area)
      final usedW = (r - l + 1) / w, usedH = (bo - t + 1) / h;
      expect(usedW > 0.78 || usedH > 0.78, isTrue, reason: 'used $usedW x $usedH');
    });
  }
}
