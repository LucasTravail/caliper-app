import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/models/catalog.dart';
import 'package:caliper_app/ui/catalog_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('springs', () {
    test('rate, solid length and pitch of a known spring', () {
      // d 1, De 11 -> D 10; 10 coils closed -> 8 working: k = 79300 x 1 / (8 x 1000 x 8)
      const s = SpringSpec(wire: 1, outer: 11, freeLength: 30, coils: 10);
      expect(s.meanDia, 10);
      expect(s.innerDia, 9);
      expect(s.index, 10);
      expect(s.rate, closeTo(1.2391, 1e-3));
      expect(s.solidLength, 11); // (10 + 1) x 1
      expect(s.stroke, 19);
      expect(s.pitch, closeTo(28 / 8, 1e-9));
      expect(s.problem, isNull);
    });

    test('open ends: every coil works', () {
      const s = SpringSpec(
          wire: 1, outer: 11, freeLength: 30, coils: 8, closedEnds: false);
      expect(s.activeCoils, 8);
      expect(s.rate, closeTo(1.2391, 1e-3));
    });

    test('impossible numbers are refused', () {
      expect(
          const SpringSpec(wire: 1, outer: 1.5, freeLength: 30, coils: 8).problem,
          isNotNull);
      expect(
          const SpringSpec(wire: 1, outer: 11, freeLength: 5, coils: 10).problem,
          isNotNull);
      expect(
          const SpringSpec(wire: 1, outer: 11, freeLength: 30, coils: 2).problem,
          isNotNull);
    });

    test('the wire snaps to the usual diameters', () {
      expect(standardWire(1.02), 1.0);
      expect(standardWire(2.48), 2.5);
      expect(standardWire(0.97), 0.95);
      expect(standardWire(3.05), 3.0);
      expect(standardWire(3.1), isNull); // halfway between two sizes
      expect(standardWire(9.4), isNull);
    });
  });

  group('references', () {
    CatVariant v(String id) =>
        [...sealVariants, ...beltVariants].firstWhere((e) => e.id == id);

    test('an O-ring 10 x 2 is found from 10.2 and 1.95', () {
      final r = findEntries(v('oring'), {'id': 10.2, 'cs': 1.95});
      expect(r.first.entry.ref, '10 x 2');
      expect(r.every((m) => (m.entry.v['cs']! - 1.95).abs() <= 0.2), isTrue);
    });

    test('a lip seal 25 x 40 x 7', () {
      final r = findEntries(v('lip'), {'d': 25.1, 'D': 39.9, 'B': 7.1});
      expect(r.first.entry.ref, '25 x 40 x 7');
    });

    test('a GT2 belt: pitch measured over 10 teeth', () {
      // 20.1 mm over 10 teeth -> 2.01 mm
      final r = findEntries(v('toothed'), {'pitch': 20.1 / 10, 'thick': 1.4});
      expect(r.first.entry.ref, startsWith('GT2'));
      // the width does not select anything
      final w = findEntries(
          v('toothed'), {'pitch': 2.0, 'thick': 1.4, 'width': 99});
      expect(w.first.entry.ref, startsWith('GT2'));
    });

    test('V belt and Poly-V', () {
      expect(findEntries(v('vbelt'), {'width': 13.2, 'height': 8.1}).first.entry.ref,
          contains('A / 13'));
      expect(findEntries(v('polyv'), {'pitch': 3.56, 'height': 6.0}).first.entry.ref,
          contains('PK'));
    });

    test('nothing matches a value far from every reference', () {
      expect(findEntries(v('oring'), {'id': 500.0, 'cs': 2.0}), isEmpty);
    });
  });

  testWidgets('seals: pick O-ring, type 2 measures, the reference comes out',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: CatalogPage(client: client, kind: CatKind.seals)));
    await tester.tap(find.text('Joint torique'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Commencer les mesures'));
    await tester.pumpAndSettle();
    for (final val in ['10', '2']) {
      await tester.enterText(find.byType(TextField), val);
      final next = find.text(val == '2' ? 'Terminer' : 'Suivant');
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    expect(find.text('10 x 2'), findsOneWidget);
  });

  testWidgets('springs: three measures and the number of coils give the rate',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: CatalogPage(client: client, kind: CatKind.springs)));
    await tester.enterText(find.byType(TextField), '10');
    await tester.tap(find.textContaining('Commencer les mesures'));
    await tester.pumpAndSettle();
    for (final val in ['1', '11', '30']) {
      await tester.enterText(find.byType(TextField), val);
      final next = find.text(val == '30' ? 'Terminer' : 'Suivant');
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('1,24 N/mm'), findsOneWidget);
  });
}
