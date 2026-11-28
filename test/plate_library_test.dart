import 'dart:math' as math;

import 'package:caliper_app/models/gear.dart' show GearMesh;
import 'package:caliper_app/models/gear_library.dart';
import 'package:caliper_app/models/gear.dart' show GearSpec;
import 'package:caliper_app/models/plate.dart';
import 'package:caliper_app/models/plate_library.dart';
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:caliper_app/ui/library_page.dart';
import 'package:caliper_app/ui/plate_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _volume(GearMesh m) {
  var v = 0.0;
  for (var t = 0; t < m.count; t++) {
    final k = t * 9, f = m.tris;
    v += (f[k] * (f[k + 4] * f[k + 8] - f[k + 5] * f[k + 7]) -
            f[k + 1] * (f[k + 3] * f[k + 8] - f[k + 5] * f[k + 6]) +
            f[k + 2] * (f[k + 3] * f[k + 7] - f[k + 4] * f[k + 6])) /
        6;
  }
  return v;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // the demo plate (square, one round hole near the top left) measured: A 100, B 80, C 20, D 15, E 10, F (thickness) 6
  const values = {
    'A': 100.0,
    'B': 80.0,
    'C': 20.0,
    'D': 15.0,
    'E': 10.0,
    'F': 6.0
  };

  group('thickness option', () {
    test('adds one measure at the end, without an arrow on the sketch', () {
      final without = PlatePlan.of(Plate.demo);
      final withT = PlatePlan.of(Plate.demo, withThickness: true);
      expect(without.items.length, 5);
      expect(withT.items.length, 6);
      expect(withT.items.last.kind, MeasureKind.thickness);
      expect(withT.items.last.letter, 'F');
      expect(withT.thickness(values), 6);
      expect(without.thickness(values), isNull);
      // the drawing does not change
      expect(withT.build(values).length, without.build(values).length);
    });

    test('the hole polygons follow the measures', () {
      final plan = PlatePlan.of(Plate.demo, withThickness: true);
      final polys = plan.holePolygons(values);
      expect(polys.length, 1);
      final xs = polys.single.map((p) => p.dx),
          ys = polys.single.map((p) => p.dy);
      expect(xs.reduce(math.min), closeTo(15, 1e-9)); // strip to the left side
      expect(xs.reduce(math.max), closeTo(35, 1e-9)); // + diameter
      expect(ys.reduce(math.max), closeTo(80 - 10, 1e-9)); // 10 mm from the top
      expect(ys.reduce(math.min), closeTo(80 - 10 - 20, 1e-9));
    });

    test('the 3D plate: right volume', () {
      final plan = PlatePlan.of(Plate.demo, withThickness: true);
      final polys = plan.holePolygons(values);
      final m = buildPlateMesh(100, 80, 6, polys);
      var holeArea = 0.0;
      final p = polys.single;
      for (var i = 0; i < p.length; i++) {
        final q = p[(i + 1) % p.length];
        holeArea += p[i].dx * q.dy - q.dx * p[i].dy;
      }
      expect(_volume(m), closeTo((100 * 80 - holeArea.abs() / 2) * 6, 1e-2));
    });
  });

  group('saved plates', () {
    test('a plate survives being stored and read back, and can be redrawn',
        () async {
      final p = await PlateStore.save(
        name: '',
        plate: Plate.demoFour,
        sameGroups: {0},
        withThickness: true,
        values: {
          'A': 120.0,
          'B': 100.0,
          'C': 10.0,
          'D': 12.0,
          'E': 12.0,
          'F': 4.0
        },
        roundStep: 0.5,
      );
      expect(p.name, 'Plaque 120 x 100');
      final back = (await PlateStore.load()).single;
      expect(back.plate.holes.length, 4);
      expect(back.sameGroups, [0]);
      expect(back.withThickness, isTrue);
      expect(back.thickness, 4);
      expect(back.problems, isEmpty);
      expect(back.entities.whereType<dynamic>().length,
          greaterThan(4)); // outline + 4 circles
      expect(plateMeshOf(back), isNotNull);
    });

    test('the rounding is applied when it is redrawn', () async {
      final p = await PlateStore.save(
          name: 'ronde',
          plate: Plate.demo,
          sameGroups: {},
          withThickness: false,
          values: {'A': 100.04, 'B': 79.96, 'C': 20.03, 'D': 15.02, 'E': 10.01},
          roundStep: 0.1);
      expect(p.effective['A'], 100.0);
      expect(p.effective['B'], 80.0);
      expect(p.thickness, isNull);
      expect(plateMeshOf(p), isNull); // no thickness: no 3D
    });

    test('rename, delete, newest first, mixed with gears', () async {
      final a = await PlateStore.save(
          name: 'premiere',
          plate: Plate.demo,
          sameGroups: {},
          withThickness: false,
          values: values,
          roundStep: 0);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await PlateStore.save(
          name: 'seconde',
          plate: Plate.demo,
          sameGroups: {},
          withThickness: false,
          values: values,
          roundStep: 0);
      expect((await PlateStore.load()).map((e) => e.name),
          ['seconde', 'premiere']);
      await PlateStore.rename(a.id, 'renommee');
      await PlateStore.rename(a.id, '  '); // empty: unchanged
      expect((await PlateStore.load()).last.name, 'renommee');
      await PlateStore.delete(a.id);
      expect((await PlateStore.load()).length, 1);
    });

    test('a damaged entry is skipped', () async {
      SharedPreferences.setMockInitialValues({
        'saved_plates': ['pas du json', '{"id":"x"}']
      });
      expect(await PlateStore.load(), isEmpty);
    });

    test('a plate whose hole does not fit is flagged, not drawn', () async {
      final p = await PlateStore.save(
          name: 'trop',
          plate: Plate.demo,
          sameGroups: {},
          withThickness: true,
          values: {...values, 'D': 95.0},
          roundStep: 0);
      expect(p.problems, isNotEmpty);
      expect(p.entities, isEmpty);
      expect(plateMeshOf(p), isNull);
    });
  });

  testWidgets('the library lists gears and plates together, with a filter',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await GearStore.save('Pignon moteur',
        const GearSpec(z: 25, mn: 2, beta: 20, faceWidth: 22, bore: 12),
        source: 'photo');
    await PlateStore.save(
        name: 'Flasque',
        plate: Plate.demoFour,
        sameGroups: {0},
        withThickness: true,
        values: {
          'A': 120.0,
          'B': 100.0,
          'C': 10.0,
          'D': 12.0,
          'E': 12.0,
          'F': 4.0
        },
        roundStep: 0);

    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: const LibraryPage()));
    await tester.pumpAndSettle();
    expect(find.text('Pignon moteur'), findsOneWidget);
    expect(find.text('Flasque'), findsOneWidget);
    expect(find.textContaining('Tout (2)'), findsOneWidget);

    await tester.tap(find.textContaining('Plaques (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Pignon moteur'), findsNothing);
    expect(find.text('Flasque'), findsOneWidget);

    await tester.tap(find.text('Flasque'));
    await tester.pumpAndSettle();
    expect(find.textContaining('En 3D, epaisseur'),
        findsOneWidget); // the plate sheet, with its 3D view
    expect(find.text('Envoyer le DXF (mail, partage...)'), findsOneWidget);
    expect(find.text('Envoyer le 3D (STL)'), findsOneWidget);
    final ex = tester.takeException();
    expect(ex, isNull, reason: '$ex');
  });
}
