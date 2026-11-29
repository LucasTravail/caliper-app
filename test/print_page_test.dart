import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:caliper_app/printer/bambu.dart';
import 'package:caliper_app/printer/bambu_print.dart';
import 'package:caliper_app/printer/printer_client.dart';
import 'package:caliper_app/printer/slicer.dart';
import 'package:caliper_app/ui/print_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'printer_send_test.dart' show FakeFtp;
import 'printer_test.dart' show FakePrinter;

// the printer is "at" the loopback address so that the transfer reaches the fake server
const _p = BambuPrinter(modelId: 'h2s', ip: '127.0.0.1', serial: '094000000000000');

final _parts = [
  SlicePart('Socle', buildPlateMesh(24, 20, 6, []).tris),
  SlicePart('Couvercle', buildPlateMesh(24, 20, 2, []).tris),
];

Future<SliceResult> _sliceNow(List<SlicePart> p, SliceSettings s, void Function(double) f) async =>
    slice(p, s, onProgress: f);

Future<PrinterClient> _connected(FakePrinter fake) async {
  await PrinterStore.save(_p, 'Zx9Qw3Lm');
  final c = PrinterClient(transport: () => fake);
  await c.connect(_p, 'Zx9Qw3Lm');
  return c;
}

Future<void> _open(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1080, 3000);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: page));
  await tester.pumpAndSettle();
}

/// Lets the real sockets of the fake FTP server run: each step of the transfer needs real time, then a frame.
Future<void> _network(WidgetTester tester, [int ms = 1200]) async {
  for (var i = 0; i < ms ~/ 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('settings, cutting, the summary and the layer picture', (tester) async {
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 'Boitier test', slicer: _sliceNow));

    expect(find.text('Bambu Lab H2S'), findsOneWidget);
    expect(find.textContaining('Connectee'), findsOneWidget);
    // what to print: both parts by default
    expect(find.text('Socle'), findsOneWidget);
    expect(find.text('Couvercle'), findsOneWidget);
    for (final t in ['PLA', 'PETG', 'ABS', 'ASA', 'TPU', 'Fine', 'Standard', 'Rapide']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    await tester.tap(find.text('PETG'));
    await tester.pump();
    expect(find.textContaining('buse 250'), findsOneWidget);

    await tester.ensureVisible(find.text('Preparer l\'impression'));
    await tester.tap(find.text('Preparer l\'impression'));
    await tester.pumpAndSettle();

    // the summary
    expect(find.text('couches'), findsOneWidget);
    expect(find.text('duree'), findsOneWidget);
    expect(find.textContaining('PETG'), findsWidgets);
    expect(find.textContaining('Couche '), findsOneWidget);
    expect(find.byType(LayerView), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Imprimer'), findsOneWidget);
    // the slider moves the layer shown
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(0);
    await tester.pump();
    expect(find.textContaining('Couche 1 sur'), findsOneWidget);
  });

  testWidgets('one part only can be picked, and at least one stays', (tester) async {
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    SliceSettings? got;
    List<SlicePart>? gotParts;
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 't',
            slicer: (p, s, f) async {
              got = s;
              gotParts = p;
              return slice(p, s);
            }));
    await tester.tap(find.widgetWithText(FilterChip, 'Couvercle'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilterChip, 'Socle')); // the last one cannot be removed
    await tester.pump();
    await tester.ensureVisible(find.text('Preparer l\'impression'));
    await tester.tap(find.text('Preparer l\'impression'));
    await tester.pumpAndSettle();
    expect(gotParts!.map((p) => p.name), ['Socle']);
    // the plate of the H2S
    expect(got!.bedX, 340);
    expect(got!.bedY, 320);
    expect(got!.filament.id, 'pla');
    expect(got!.layerHeight, 0.2);
    expect(got!.walls, 3);
  });

  testWidgets('print: the file goes to the printer, then the print starts', (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final fake = FakePrinter(start: 'run');
    final c = await _connected(fake);
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Boitier switch',
            slicer: _sliceNow,
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await tester.tap(find.text('PETG'));
    await tester.ensureVisible(find.text('Preparer l\'impression'));
    await tester.tap(find.text('Preparer l\'impression'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Imprimer'));
    await tester.tap(find.widgetWithText(FilledButton, 'Imprimer'));
    await tester.pumpAndSettle();
    // the checklist before it goes
    expect(find.text('Lancer l\'impression ?'), findsOneWidget);
    expect(find.textContaining('premiere couche'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Imprimer')));
    await tester.pump();
    await _network(tester);

    // the file arrived, with the plate G-code for PETG inside
    expect(ftp.storedName, 'linea_boitier_switch.gcode.3mf');
    final zip = ZipDecoder().decodeBytes(ftp.received.takeBytes());
    final gcode = String.fromCharCodes(zip.findFile('Metadata/plate_1.gcode')!.content as List<int>);
    expect(gcode.contains('M109 S250'), isTrue);
    expect(gcode.contains('G28'), isTrue);
    // and the printer was told to start it
    expect(fake.published['device/094000000000000/request'], contains('file:///sdcard/linea_boitier_switch.gcode.3mf'));
    // the live view
    expect(find.text('Prepare l\'impression'), findsOneWidget);
    expect(find.text('Pause'), findsOneWidget);
    expect(find.text('Arreter'), findsOneWidget);

    // the print runs: progress, then pause is sent
    fake.say({
      'print': {'gcode_state': 'RUNNING', 'mc_percent': 12, 'mc_remaining_time': 40, 'layer_num': 5, 'total_layer_num': 50}
    });
    await tester.pumpAndSettle();
    expect(find.text('Imprime'), findsOneWidget);
    expect(find.textContaining('12 %'), findsOneWidget);
    expect(find.textContaining('reste 40 min'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    await tester.pump();
    expect(fake.published['device/094000000000000/request'], contains('"pause"'));
  });

  testWidgets('an arrived file the printer does not start is explained, with the way to start it',
      (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final fake = FakePrinter(start: 'fail');
    final c = await _connected(fake);
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Essai',
            slicer: _sliceNow,
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await tester.ensureVisible(find.text('Preparer l\'impression'));
    await tester.tap(find.text('Preparer l\'impression'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Imprimer'));
    await tester.tap(find.widgetWithText(FilledButton, 'Imprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Imprimer')));
    await tester.pump();
    await _network(tester);

    expect(find.text('Fichier envoye, impression non demarree'), findsOneWidget);
    expect(find.textContaining('file not found'), findsOneWidget);
    expect(find.textContaining('Fichiers > carte SD'), findsOneWidget);
    expect(find.textContaining('linea_essai.gcode.3mf'), findsWidgets);
    expect(find.text('Reessayer'), findsOneWidget);
  });

  testWidgets('a refused access code during the transfer is reported', (tester) async {
    final ftp = FakeFtp(refuseLogin: true);
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Essai',
            slicer: _sliceNow,
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await tester.ensureVisible(find.text('Preparer l\'impression'));
    await tester.tap(find.text('Preparer l\'impression'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Imprimer'));
    await tester.tap(find.widgetWithText(FilledButton, 'Imprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Imprimer')));
    await tester.pump();
    await _network(tester);

    expect(find.text('Envoi impossible'), findsOneWidget);
    expect(find.textContaining('Code d\'acces refuse'), findsOneWidget);
    // the file can still be shared for Bambu Studio
    expect(find.text('Partager le fichier 3MF'), findsOneWidget);
  });

  testWidgets('without a connected printer the print button waits', (tester) async {
    final c = PrinterClient(transport: () => FakePrinter());
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: _sliceNow));
    expect(find.text('Aucune imprimante'), findsOneWidget);
    expect(find.text('Connecter'), findsOneWidget);
    await tester.ensureVisible(find.text('Preparer l\'impression'));
    await tester.tap(find.text('Preparer l\'impression'));
    await tester.pumpAndSettle();
    final btn = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Imprimante non connectee'));
    expect(btn.onPressed, isNull);
  });

  testWidgets('a part that does not fit shows why, and the settings stay', (tester) async {
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 't',
            slicer: (p, s, f) async => throw SliceException('Les pieces ne tiennent pas sur le plateau.')));
    await tester.ensureVisible(find.text('Preparer l\'impression'));
    await tester.tap(find.text('Preparer l\'impression'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ne tiennent pas'), findsOneWidget);
    expect(find.text('Preparer l\'impression'), findsOneWidget);
  });
}
