import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/ui/guided_measure.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GuidedItem _m(String l) => GuidedItem(letter: l, title: 'Cote $l', how: '', diagram: (_) => const SizedBox());

Future<void> _open(WidgetTester tester, CaliperClient c) async {
  tester.view.physicalSize = const Size(1080, 2640);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: GuidedMeasureFlow(client: c, contextTitle: 'Test', items: [_m('A'), _m('B'), _m('C')], onDone: (_) {}))));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('the caliper connected while a measure is shown: the zero is asked', (tester) async {
    final c = CaliperClient();
    await _open(tester, c);
    expect(find.text('Le zero est deja fait'), findsNothing); // no caliper: straight to the measure
    c.startDemo();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Le zero est deja fait'), findsOneWidget);
    await c.disconnect();
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('switched off after the first measure and back on: the zero is asked again', (tester) async {
    final c = CaliperClient()..startDemo();
    await _open(tester, c);
    await tester.tap(find.text('Le zero est deja fait'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Bouton principal (demo) : capturer')); // A captured
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Mesurez B'), findsOneWidget);
    await c.disconnect();
    await tester.pump(const Duration(milliseconds: 300));
    c.startDemo();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Le zero est deja fait'), findsOneWidget);
    await c.disconnect();
    await tester.pump(const Duration(milliseconds: 300));
  });
}
