import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/printer/bambu.dart';
import 'package:caliper_app/printer/printer_client.dart';
import 'package:caliper_app/ui/account_page.dart';
import 'package:caliper_app/ui/home_page.dart';
import 'package:caliper_app/ui/linea_brand.dart';
import 'package:caliper_app/ui/printer_wizard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'printer_test.dart' show FakePrinter;

Future<void> _open(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1080, 2640);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: page));
  await tester.pumpAndSettle();
}

Future<void> _next(WidgetTester tester, [String label = 'Suivant']) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('the Linea logo opens the account, where the printer is set up step by step',
      (tester) async {
    final caliper = CaliperClient();
    final printer = PrinterClient(transport: () => FakePrinter());
    addTearDown(caliper.dispose);
    addTearDown(printer.dispose);
    await _open(tester, HomePage(client: caliper, printer: printer));

    await tester.tap(find.byType(LineaLogo));
    await tester.pumpAndSettle();
    expect(find.text('Mon compte'), findsWidgets);
    expect(find.text('Aucune imprimante connectee'), findsOneWidget);
    await tester.tap(find.text('Connecter une imprimante Bambu Lab'));
    await tester.pumpAndSettle();

    // 1 model
    expect(find.text('Etape 1 sur 6'), findsOneWidget);
    await tester.tap(find.text('P1S'));
    await tester.pump();
    await _next(tester);
    // 2 same Wi-Fi
    expect(find.text('Etape 2 sur 6'), findsOneWidget);
    expect(find.text('Meme Wi-Fi'), findsWidgets);
    await _next(tester);
    // 3 LAN mode: a P1 has buttons, not a touch screen
    expect(find.text('Activer le mode LAN'), findsOneWidget);
    expect(find.textContaining('WLAN (fleches puis OK)'), findsOneWidget);
    expect(find.text('Mode LAN uniquement'), findsOneWidget);
    await _next(tester);
    // 4 developer mode
    expect(find.text('Activer le mode developpeur'), findsOneWidget);
    await _next(tester);
    // 5 the three details: the button waits for valid ones
    expect(find.text('Trois informations a recopier'), findsOneWidget);
    FilledButton connect() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Connecter'));
    expect(connect().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Adresse IP'), '192.168.1.42');
    await tester.enterText(find.widgetWithText(TextField, 'Code d\'acces'), 'Zx9Qw3Lm');
    await tester.enterText(find.widgetWithText(TextField, 'Numero de serie'), '01p00a123456789');
    await tester.pump();
    expect(connect().onPressed, isNotNull);
    await _next(tester, 'Connecter');

    // 6 the test: connected
    expect(find.text('Imprimante connectee'), findsOneWidget);
    expect(find.text('Bambu Lab P1S'), findsOneWidget);
    expect(find.text('Au repos'), findsOneWidget);
    expect(printer.connected, isTrue);
    // what was typed is kept: the serial in capitals, the code in the secure storage
    final saved = await PrinterStore.load();
    expect(saved!.serial, '01P00A123456789');
    expect(saved.model.label, 'P1S');
    expect(await PrinterStore.code(), 'Zx9Qw3Lm');

    await _next(tester, 'Termine');
    // back on the account page
    expect(find.text('Bambu Lab P1S'), findsOneWidget);
    expect(find.text('Connectee'), findsOneWidget);
    expect(find.text('192.168.1.42'), findsOneWidget);
  });

  testWidgets('a touch-screen printer is told to touch, and a refused code can be corrected',
      (tester) async {
    final printer = PrinterClient(
        transport: () => FakePrinter(fail: 'Code d\'acces refuse : verifiez les 8 caracteres.'));
    addTearDown(printer.dispose);
    await _open(tester, PrinterWizard(printer: printer));
    await tester.tap(find.text('X1 Carbon'));
    await tester.pump();
    await _next(tester);
    await _next(tester);
    expect(find.textContaining('Reglages (roue)'), findsOneWidget);
    await _next(tester);
    await _next(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Adresse IP'), '10.0.0.8');
    await tester.enterText(find.widgetWithText(TextField, 'Code d\'acces'), 'AAAAAAAA');
    await tester.enterText(find.widgetWithText(TextField, 'Numero de serie'), '00M00A123456789');
    await tester.pump();
    await _next(tester, 'Connecter');

    expect(find.text('Connexion impossible'), findsOneWidget);
    expect(find.textContaining('Code d\'acces refuse'), findsOneWidget);
    expect(await PrinterStore.load(), isNull); // nothing kept on a failure
    await _next(tester, 'Corriger les informations');
    expect(find.text('Trois informations a recopier'), findsOneWidget);
    // what was typed is still there
    expect(find.text('10.0.0.8'), findsOneWidget);
  });

  testWidgets('wrong values are marked while typing', (tester) async {
    final printer = PrinterClient(transport: () => FakePrinter());
    addTearDown(printer.dispose);
    await _open(tester, PrinterWizard(printer: printer));
    for (var i = 0; i < 4; i++) {
      await _next(tester);
    }
    await tester.enterText(find.widgetWithText(TextField, 'Adresse IP'), '192.168.1');
    await tester.pump();
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Adresse IP'), '192.168.1.5');
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('the account shows the live state of a connected printer and can forget it',
      (tester) async {
    const p = BambuPrinter(modelId: 'a1', ip: '192.168.1.60', serial: '03900A123456789');
    await PrinterStore.save(p, 'Zx9Qw3Lm');
    final fake = FakePrinter();
    final printer = PrinterClient(transport: () => fake);
    addTearDown(printer.dispose);
    await printer.connectSaved();
    await _open(tester, AccountPage(printer: printer));
    expect(find.text('Bambu Lab A1'), findsOneWidget);
    expect(find.text('Connectee'), findsOneWidget);
    expect(find.text('Au repos'), findsOneWidget);
    expect(find.text('24 °C'), findsWidgets);

    // a print starts: the progress shows
    fake.say({
      'print': {
        'gcode_state': 'RUNNING',
        'mc_percent': 37,
        'mc_remaining_time': 52,
        'subtask_name': 'boite_socle',
        'nozzle_temper': 219.0,
        'nozzle_target_temper': 220,
        'layer_num': 30,
        'total_layer_num': 80,
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('Imprime'), findsOneWidget);
    expect(find.text('boite_socle'), findsOneWidget);
    expect(find.textContaining('37 %'), findsOneWidget);
    expect(find.textContaining('reste 52 min'), findsOneWidget);
    expect(find.textContaining('couche 30/80'), findsOneWidget);

    await tester.tap(find.text('Oublier'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Oublier'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(find.text('Aucune imprimante connectee'), findsOneWidget);
    expect(await PrinterStore.load(), isNull);
  });

  testWidgets('a printer that is not reachable shows why, with a way to retry',
      (tester) async {
    const p = BambuPrinter(modelId: 'x1c', ip: '192.168.1.9', serial: '00M00A123456789');
    await PrinterStore.save(p, 'Zx9Qw3Lm');
    final printer = PrinterClient(
        transport: () => FakePrinter(fail: 'Imprimante introuvable : verifiez l\'adresse IP.'));
    addTearDown(printer.dispose);
    await printer.connectSaved();
    await _open(tester, AccountPage(printer: printer));
    expect(find.text('Non connectee'), findsOneWidget);
    expect(find.textContaining('Imprimante introuvable'), findsOneWidget);
    expect(find.text('Reconnecter'), findsOneWidget);
  });
}
