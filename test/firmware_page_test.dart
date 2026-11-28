import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/ui/firmware_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('without a caliper the update cannot start and says why',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(), home: FirmwarePage(client: client)));
    expect(find.text('Choisir le fichier firmware (.bin)'), findsOneWidget);
    expect(find.textContaining('Connectez d\'abord'), findsOneWidget);
    final go = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Mettre a jour le Caliper'));
    expect(go.onPressed, isNull);
  });
}
