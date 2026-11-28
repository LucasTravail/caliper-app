import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/models/plate_library.dart';
import 'package:caliper_app/ui/plate_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'plate: example -> 3D option -> 6 measures -> 3D view -> save in the library',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: PlatePage(client: client)));

    await tester.scrollUntilVisible(
        find.textContaining('plaque d\'exemple'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.textContaining('plaque d\'exemple'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('plaque d\'exemple'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Commencer les mesures  (5)'), findsOneWidget);

    // the thickness option adds one measure
    await tester.scrollUntilVisible(find.textContaining('Mesurer l\'epaisseur'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.textContaining('Mesurer l\'epaisseur'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Commencer les mesures  (6)'), findsOneWidget);

    await tester.scrollUntilVisible(
        find.textContaining('Commencer les mesures'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.textContaining('Commencer les mesures'));
    await tester.pumpAndSettle();

    for (final v in ['100', '80', '20', '15', '10', '6']) {
      await tester.enterText(find.byType(TextField), v);
      final next = find.text(v == '6' ? 'Terminer' : 'Suivant');
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(find.text('Envoyer le 3D (STL)'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Envoyer le 3D (STL)'), findsOneWidget);
    final save = find.text('Enregistrer');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();

    final saved = await tester.runAsync(PlateStore.load);
    expect(saved!.length, 1);
    expect(saved.single.name, 'Plaque 100 x 80');
    expect(saved.single.withThickness, isTrue);
    expect(saved.single.thickness, 6);
    final ex = tester.takeException();
    expect(ex, isNull, reason: '$ex');
  });
}
