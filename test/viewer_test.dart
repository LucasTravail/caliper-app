import 'dart:ui' as ui;

import 'package:caliper_app/models/plate_mesh.dart';
import 'package:caliper_app/ui/gear_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// a 60 x 40 x 30 block far from the origin, like a box or a plate (a gear is drawn around the origin)
final _block = buildPlateMesh(0, 0, 30, [], outline: const [
  Offset(1000, 500),
  Offset(1060, 500),
  Offset(1060, 540),
  Offset(1000, 540),
]);

void main() {
  testWidgets('a part far from the origin is drawn centred and fills the view',
      (tester) async {
    final key = GlobalKey();
    tester.view.physicalSize = const Size(400, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: RepaintBoundary(
          key: key,
          child: GearViewer(
              mesh: _block, height: 300, fullscreenButton: false),
        ),
      ),
    ));
    late List<int> box;
    await tester.runAsync(() async {
      final r = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await r.toImage();
      final d = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      var l = img.width, t = img.height, rr = 0, bb = 0;
      for (var y = 0; y < img.height; y++) {
        for (var x = 0; x < img.width; x++) {
          final i = (y * img.width + x) * 4;
          // the background of the viewer is 0x101418: anything clearly brighter is the part
          if (d.getUint8(i) > 45) {
            if (x < l) l = x;
            if (x > rr) rr = x;
            if (y < t) t = y;
            if (y > bb) bb = y;
          }
        }
      }
      box = [l, t, rr, bb, img.width, img.height];
    });
    final cxs = (box[0] + box[2]) / 2, cys = (box[1] + box[3]) / 2;
    expect(cxs, closeTo(box[4] / 2, 3), reason: 'horizontal centre $cxs');
    expect(cys, closeTo(box[5] / 2, 3), reason: 'vertical centre $cys');
    // it fills a good part of the view without being cut
    final w = box[2] - box[0], h = box[3] - box[1];
    expect(w > 100 || h > 100, isTrue, reason: 'size $w x $h');
    expect(box[0] > 0 && box[1] > 0 && box[2] < box[4] - 1 && box[3] < box[5] - 1,
        isTrue, reason: 'cut at the edge: $box');
  });

  testWidgets('full screen opens, shows the part, and closes', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Center(child: GearViewer(mesh: _block, height: 200))),
    ));
    expect(find.byTooltip('Plein ecran'), findsOneWidget);
    await tester.tap(find.byTooltip('Plein ecran'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Fermer'), findsOneWidget);
    expect(find.byType(GearViewer, skipOffstage: false), findsNWidgets(2)); // the small one stays under the full screen one
    expect(find.textContaining('double toucher'), findsOneWidget);
    // the full screen view has no full screen button of its own
    expect(find.byTooltip('Plein ecran'), findsNothing);
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Fermer'), findsNothing);
  });

  testWidgets('two fingers zoom and move, a double tap puts it back',
      (tester) async {
    tester.view.physicalSize = const Size(400, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: GearViewer(mesh: _block, height: 300, fullscreenButton: false)),
    ));
    final c = tester.getCenter(find.byType(GearViewer));
    final a = await tester.startGesture(c - const Offset(20, 0));
    final b = await tester.startGesture(c + const Offset(20, 0));
    await a.moveBy(const Offset(-40, 0));
    await b.moveBy(const Offset(40, 0));
    await a.up();
    await b.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byType(GearViewer));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byType(GearViewer));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
