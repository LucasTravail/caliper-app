import 'dart:typed_data';

import 'package:caliper_app/models/gear.dart' show GearMesh;
import 'package:caliper_app/ui/gear_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a big part gets its exact drawing order from the background', (tester) async {
    // a grid of small squares, two triangles each, more than the background limit
    final t = <double>[];
    for (var i = 0; i < 90; i++) {
      for (var j = 0; j < 80; j++) {
        final x = i.toDouble(), y = j.toDouble(), z = (i % 3) * 0.2;
        t.addAll([x, y, z, x + 1, y, z, x, y + 1, z, x + 1, y, z, x + 1, y + 1, z, x, y + 1, z]);
      }
    }
    final mesh = GearMesh(Float32List.fromList(t));
    expect(mesh.count, greaterThanOrEqualTo(gearViewerBackgroundFrom));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GearViewer(mesh: mesh, height: 300, smooth: true, fullscreenButton: false))));
    dynamic painter() => tester.widgetList<CustomPaint>(find.descendant(of: find.byType(GearViewer), matching: find.byType(CustomPaint))).map((c) => c.painter).firstWhere((p) => p != null && p.runtimeType.toString().contains('Viewer'));
    // while the order is made: a spinner, not the part drawn badly
    expect(find.descendant(of: find.byType(GearViewer), matching: find.byType(CircularProgressIndicator)), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 8)));
    await tester.pump();
    expect(find.descendant(of: find.byType(GearViewer), matching: find.byType(CircularProgressIndicator)), findsNothing);
    expect(painter().bsp, isNotNull);
  });
}
