import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/ui/gear_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'classification -> helical -> 4 measures -> module, 3D and export buttons',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: GearPage(client: client)));

    await tester.tap(find.text('Choisir dans la classification'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pignon helicoidal'));
    await tester.pumpAndSettle();
    expect(find.text('Nombre de dents'), findsOneWidget);

    await tester.tap(find.text('Commencer les mesures'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mesure 1 sur 4'), findsOneWidget);

    // helical gear, module 2, helix 15 degrees, 20 teeth: tip 45.41, root 36.41, bore 12, width 20
    for (final v in ['45.41', '36.41', '12', '20']) {
      await tester.enterText(find.byType(TextField), v);
      final next = find.text(v == '20' ? 'Terminer' : 'Suivant');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
    }

    expect(find.text('Votre pignon'), findsOneWidget);
    expect(find.textContaining('Module 2'), findsWidgets);
    expect(find.textContaining('standard 15'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Envoyer le 3D (STL)'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Envoyer le 3D (STL)'), findsOneWidget);
    expect(find.text('Envoyer le profil 2D (DXF)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wrong tooth count: no module found, a clear message, no crash',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: GearPage(client: client)));
    await tester.tap(find.text('Choisir dans la classification'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pignon droit'));
    await tester.pumpAndSettle();
    // 21 teeth (odd): measures A (tip), B (bore), C (width): no root measure
    await tester.tap(find.byIcon(Icons.add).first);
    await tester.pumpAndSettle();
    expect(find.text('21'), findsOneWidget);
    await tester.tap(find.text('Commencer les mesures'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mesure 1 sur 3'), findsOneWidget);
    for (final v in ['99', '10', '15']) {
      await tester.enterText(find.byType(TextField), v);
      final next = find.text(v == '15' ? 'Terminer' : 'Suivant');
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Aucun module standard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
