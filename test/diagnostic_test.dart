import 'package:caliper_app/printer/bambu.dart';
import 'package:caliper_app/printer/bambu_print.dart';
import 'package:caliper_app/printer/diagnostic.dart';
import 'package:caliper_app/printer/printer_client.dart';
import 'package:caliper_app/ui/diagnostic_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'printer_send_test.dart' show FakeFtp;
import 'printer_test.dart' show FakePrinter;

const _p = BambuPrinter(modelId: 'h2s', ip: '127.0.0.1', serial: '094000000000000');

DiagStep _step(List<DiagStep> s, String title) => s.firstWhere((e) => e.title == title);

void main() {
  sdCardTests();
  developerModeTests();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('a healthy printer: every step passes and the test file is cleaned up', () async {
    final ftp = FakeFtp();
    await ftp.start();
    addTearDown(ftp.stop);
    final c = PrinterClient(transport: () => FakePrinter(ams: true, start: 'fail'));
    addTearDown(c.dispose);
    final seen = <int>[];
    final steps = await PrinterDiagnostic(client: c, uploader: FtpsUploader(secure: false, port: ftp.port))
        .run(_p, 'Zx9Qw3Lm', (s) => seen.add(s.length));

    expect(_step(steps, 'Connexion a l\'imprimante').ok, isTrue);
    final report = _step(steps, 'Rapport de l\'imprimante');
    expect(report.ok, isTrue);
    expect(report.detail, contains('Au repos'));
    expect(report.detail, contains('gcode_state'));
    final ams = _step(steps, 'AMS');
    expect(ams.ok, isTrue);
    expect(ams.detail, contains('PETG'));
    expect(ams.detail, contains('#1976D2'));
    expect(ams.detail, contains('Emplacement en cours : 1'));
    expect(_step(steps, 'Transfert d\'un petit fichier (FTPS)').ok, isTrue);
    final sd = _step(steps, 'Stockage (SD ou USB)');
    expect(sd.ok, isTrue);
    expect(sd.detail, contains('Le fichier de test y est'));
    expect(sd.detail, contains('linea_old.gcode.3mf'));
    expect(_step(steps, 'Nettoyage').ok, isTrue);
    expect(ftp.files.keys.where((k) => k.contains('linea_test')), isEmpty);
    expect(ftp.files.containsKey('linea_old.gcode.3mf'), isTrue); // other files untouched
    final cmd = _step(steps, 'Reponse a une commande');
    expect(cmd.ok, isTrue);
    expect(cmd.detail, contains('accepte les commandes'));
    expect(cmd.detail, contains('ota 01.02.00.00'));
    // it reported progress as it went, one step more each time at least
    expect(seen.length, greaterThan(steps.length));
    // nothing that can print was sent: the start asked for a file that does not exist
    expect(c.exchanges.any((e) => e.contains('project_file')), isFalse);
    expect(PrinterDiagnostic.asText(steps), contains('[OK] AMS'));
  });

  test('a printer that ignores commands is told apart from one that refuses them', () async {
    final ftp = FakeFtp();
    await ftp.start();
    addTearDown(ftp.stop);
    final c = PrinterClient(transport: () => FakePrinter(start: 'ignore'));
    addTearDown(c.dispose);
    // the diagnostic waits 8 s for an answer: shorten it by using a client whose start wait cannot be changed? no: run it for real
    final steps = await PrinterDiagnostic(client: c, uploader: FtpsUploader(secure: false, port: ftp.port))
        .run(_p, 'x', (_) {});
    final cmd = _step(steps, 'Reponse a une commande');
    expect(cmd.ok, isFalse);
    expect(cmd.detail, contains('mode developpeur'));
    expect(_step(steps, 'AMS').ok, isNull); // no AMS in this report: information, not a failure
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('a refused access code on the file transfer fails that step and the SD card, and says why', () async {
    final ftp = FakeFtp(refuseLogin: true);
    await ftp.start();
    addTearDown(ftp.stop);
    final c = PrinterClient(transport: () => FakePrinter(ams: true, start: 'fail'));
    addTearDown(c.dispose);
    final steps = await PrinterDiagnostic(client: c, uploader: FtpsUploader(secure: false, port: ftp.port))
        .run(_p, 'x', (_) {});
    expect(_step(steps, 'Transfert d\'un petit fichier (FTPS)').ok, isFalse);
    expect(_step(steps, 'Transfert d\'un petit fichier (FTPS)').detail, contains('Code d\'acces refuse'));
    expect(_step(steps, 'Stockage (SD ou USB)').ok, isFalse);
    // the link itself and the commands still work
    expect(_step(steps, 'Connexion a l\'imprimante').ok, isTrue);
    expect(_step(steps, 'Reponse a une commande').ok, isTrue);
  });

  test('when the printer cannot be reached the diagnostic stops at the first step', () async {
    final c = PrinterClient(transport: () => FakePrinter(fail: 'Imprimante introuvable : verifiez l\'adresse IP.'));
    addTearDown(c.dispose);
    final steps = await PrinterDiagnostic(client: c, uploader: FtpsUploader(secure: false, port: 1))
        .run(_p, 'x', (_) {});
    expect(steps.length, 1);
    expect(steps.single.ok, isFalse);
    expect(steps.single.detail, contains('introuvable'));
  });

  test('during a print nothing that could disturb it is sent', () async {
    final ftp = FakeFtp();
    await ftp.start();
    addTearDown(ftp.stop);
    final fake = FakePrinter(ams: true);
    final c = PrinterClient(transport: () => fake);
    addTearDown(c.dispose);
    await c.connect(_p, 'x');
    fake.say({'print': {'gcode_state': 'RUNNING'}});
    await Future<void>.delayed(Duration.zero);
    final steps = await PrinterDiagnostic(client: c, uploader: FtpsUploader(secure: false, port: ftp.port))
        .run(_p, 'x', (_) {});
    expect(_step(steps, 'Reponse a une commande').ok, isTrue);
    expect(fake.sent.any((m) => m.contains('project_file')), isFalse);
  });

  testWidgets('the page runs it, shows the steps and offers to copy the report', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    await PrinterStore.save(_p, 'Zx9Qw3Lm');
    final c = PrinterClient(transport: () => FakePrinter(ams: true, start: 'fail'));
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: PrinterDiagnosticPage(printer: c, uploader: FtpsUploader(secure: false, port: ftp.port))));
    expect(find.text('Lancer le diagnostic'), findsOneWidget);
    await tester.tap(find.text('Lancer le diagnostic'));
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('AMS'), findsOneWidget);
    expect(find.text('Stockage (SD ou USB)'), findsOneWidget);
    expect(find.text('Relancer'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Copier le rapport'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Copier le rapport'), findsOneWidget);
  });

  testWidgets('without a saved printer the page says so', (tester) async {
    final c = PrinterClient(transport: () => FakePrinter());
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(home: PrinterDiagnosticPage(printer: c)));
    await tester.tap(find.text('Lancer le diagnostic'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Aucune imprimante enregistree'), findsOneWidget);
  });
}

void developerModeTests() {
  test('"failed" with a signature complaint is a refusal, and says the developer mode is off', () async {
    final fake = FakePrinter(start: 'verify');
    final c = PrinterClient(transport: () => fake);
    addTearDown(c.dispose);
    await c.connect(_p, 'x');
    final r = await c.sendStart('{"print":{"command":"project_file"}}', wait: const Duration(seconds: 2));
    expect(r, StartOutcome.refused);
    expect(c.lastRefusal, 'mqtt message verify failed');
    expect(developerModeHint(c.lastRefusal), contains('mode developpeur'));
    expect(developerModeHint('file not found'), isNull);
    expect(developerModeHint(null), isNull);
    expect(developerModeHint('84033543'), isNotNull);
  });

  test('the diagnostic tells the developer mode is the problem', () async {
    final ftp = FakeFtp();
    await ftp.start();
    addTearDown(ftp.stop);
    final c = PrinterClient(transport: () => FakePrinter(ams: true, start: 'verify'));
    addTearDown(c.dispose);
    final steps = await PrinterDiagnostic(client: c, uploader: FtpsUploader(secure: false, port: ftp.port))
        .run(_p, 'x', (_) {});
    final cmd = _step(steps, 'Reponse a une commande');
    expect(cmd.ok, isFalse);
    expect(cmd.detail, contains('mode developpeur'));
    expect(cmd.detail, contains('Reglages > Reseau'));
  });
}

void sdCardTests() {
  test('the SD card state is read from the report', () {
    expect(const PrinterStatus().sdCard, isNull);
    expect(const PrinterStatus().merged({'sdcard': false}).sdCard, isFalse);
    expect(const PrinterStatus().merged({'sdcard': true}).sdCard, isTrue);
    expect(const PrinterStatus().merged({'sdcard': false}).merged({'mc_percent': 3}).sdCard, isFalse); // kept
    expect(const PrinterStatus().merged({'sdcard': 'x'}).sdCard, isNull);
  });

  test('no SD card: the diagnostic says so at once and does not wait on transfers that cannot work', () async {
    final ftp = FakeFtp();
    await ftp.start();
    addTearDown(ftp.stop);
    final c = PrinterClient(transport: () => FakePrinter(ams: true, sdcard: false, start: 'verify'));
    addTearDown(c.dispose);
    final steps = await PrinterDiagnostic(client: c, uploader: FtpsUploader(secure: false, port: ftp.port))
        .run(_p, 'x', (_) {});
    final sd = _step(steps, 'Stockage (SD ou USB)');
    expect(sd.ok, isFalse);
    expect(sd.detail, contains('ni carte SD ni cle USB'));
    expect(steps.any((s) => s.title.startsWith('Transfert')), isFalse);
    expect(ftp.commands, isEmpty); // not even a connection to the file server
    expect(_step(steps, 'Rapport de l\'imprimante').detail, contains('ABSENTE'));
    // the command test still runs, and finds the developer mode off
    expect(_step(steps, 'Reponse a une commande').detail, contains('mode developpeur'));
  });
}
