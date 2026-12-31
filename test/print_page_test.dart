import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:caliper_app/printer/bambu.dart';
import 'package:caliper_app/printer/bambu_print.dart';
import 'package:caliper_app/printer/bambu_slicer.dart';
import 'package:caliper_app/printer/printer_client.dart';
import 'package:caliper_app/printer/slicer.dart';
import 'package:caliper_app/ui/gear_widgets.dart' show GearViewer;
import 'package:caliper_app/ui/print_page.dart';
import 'package:caliper_app/ui/printer_parts_art.dart';
import 'package:crypto/crypto.dart';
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

/// Bambu Studio on the server, played by the test: a few profiles, and a .gcode.3mf that says what it was asked.
class FakeSlicer implements BambuSlicerApi {
  FakeSlicer({this.fail});
  final String? fail;
  BambuSliceJob? job;
  final asked = <String>[];
  Uint8List? file;

  static const all = [
    BambuFilament('Bambu PLA Basic @BBL H2S', 'Bambu PLA Basic', 'GFA00', 'Bambu Lab', 'PLA', 220),
    BambuFilament('Bambu PETG Basic @BBL H2S', 'Bambu PETG Basic', 'GFG00', 'Bambu Lab', 'PETG', 255),
    BambuFilament('Bambu ABS @BBL H2S', 'Bambu ABS', 'GFB00', 'Bambu Lab', 'ABS', 270),
    BambuFilament('Generic PLA', 'Generic PLA', 'GFL99', 'Generic', 'PLA', 220),
    BambuFilament('Generic PETG', 'Generic PETG', 'GFG99', 'Generic', 'PETG', 255),
    BambuFilament('Polymaker PolyLite PLA @BBL H2S', 'PolyLite PLA', 'GFL00', 'Polymaker', 'PLA', 215),
  ];

  @override
  Future<List<BambuFilament>> filaments(String model, double nozzle) async {
    asked.add('$model/$nozzle');
    return all;
  }

  @override
  Future<BambuSlice> slice(BambuSliceJob j) async {
    if (fail != null) throw SliceException(fail!);
    job = j;
    final info = utf8.encode('<filament tray_info_idx="${j.infoIdx}" color="#${j.colorHex}" profile="${j.filament}"/>');
    final a = Archive()
      ..addFile(ArchiveFile('Metadata/slice_info.config', info.length, info))
      ..addFile(ArchiveFile('Metadata/plate_1.gcode', 4, utf8.encode('G28\n')));
    file = Uint8List.fromList(ZipEncoder().encode(a));
    return BambuSlice(file: file!, seconds: 1500, grams: 12.4, layers: 50, filament: j.filament ?? '');
  }
}

Future<PrinterClient> _connected(FakePrinter fake) async {
  await PrinterStore.save(_p, 'Zx9Qw3Lm');
  final c = PrinterClient(transport: () => fake);
  await c.connect(_p, 'Zx9Qw3Lm');
  return c;
}

Future<void> _open(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1080, 3200);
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

Finder get _printButton => find.widgetWithText(FilledButton, 'Imprimer');

Future<void> _scrollToPrint(WidgetTester tester, [Finder? f]) =>
    tester.scrollUntilVisible(f ?? _printButton, 300, scrollable: find.byType(Scrollable).first);

Future<void> _tapPrint(WidgetTester tester) async {
  await tester.scrollUntilVisible(_printButton, 300, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(_printButton);
  await tester.pumpAndSettle();
  await tester.tap(_printButton);
  await tester.pumpAndSettle();
}

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Imprimer')));
  await tester.pump();
}

void main() {
  nozzlePageTests();
  startAddressTests();
  sdWarning();
  sendOnlyTests();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PrintPage.drawPicture = (m, size, c) async => Uint8List.fromList([137, 80, 78, 71, size ~/ 128]);
  });

  testWidgets('the part is shown in 3D on the plate, and the AMS filaments are offered', (tester) async {
    final c = await _connected(FakePrinter(ams: true));
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 'Boitier', slicer: FakeSlicer()));

    expect(find.text('Bambu Lab H2S'), findsOneWidget);
    // the 3D view with a plate under the part
    final viewer = tester.widget<GearViewer>(find.byType(GearViewer));
    expect(viewer.plate, isNotNull);
    expect(find.textContaining('Sur le plateau H2S'), findsOneWidget);
    expect(find.textContaining('340 x 320'), findsOneWidget);

    // the slots read from the printer: the empty one is not offered, the external spool is
    expect(find.text('Filament'), findsOneWidget);
    expect(find.text('PLA'), findsWidgets);
    expect(find.text('ABS'), findsWidgets);
    expect(find.text('Bobine externe'), findsOneWidget);
    expect(find.text('AMS 1  -  1'), findsOneWidget);
    expect(find.text('AMS 1  -  2'), findsOneWidget);
    expect(find.text('AMS 1  -  3'), findsNothing); // empty
    expect(find.text('AMS 1  -  4'), findsOneWidget);
    // the slot in use is picked: PETG, in the temperature range of the spool
    expect(viewer.color, const Color(0xFF1976D2));
    // and its Bambu Studio profile, found by the filament id the AMS reports
    expect(find.text('Bambu PETG Basic'), findsOneWidget);
    expect(find.textContaining('buse 255'), findsOneWidget);
    // the colour comes from the spool, so no colour swatches
    expect(find.byTooltip('Rouge'), findsNothing);
  });

  testWidgets('touching another slot changes the material, its temperature and the colour', (tester) async {
    final c = await _connected(FakePrinter(ams: true));
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 'Boitier', slicer: FakeSlicer()));
    await tester.tap(find.text('AMS 1  -  4')); // the ABS
    await tester.pumpAndSettle();
    expect(find.text('Bambu ABS'), findsOneWidget);
    expect(find.textContaining('buse 270'), findsOneWidget);
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).color, const Color(0xFFD32F2F));
    await tester.tap(find.text('AMS 1  -  1')); // the PLA
    await tester.pumpAndSettle();
    expect(find.text('Bambu PLA Basic'), findsOneWidget);
    expect(find.textContaining('buse 220'), findsOneWidget);
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).color, const Color(0xFFFFFFFF));
  });

  testWidgets('without AMS data: Generic PLA, another profile to pick (Bambu, Generic, other brands), and a colour',
      (tester) async {
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 'Boitier', slicer: FakeSlicer()));
    expect(find.textContaining('Lecture de l\'AMS'), findsOneWidget);
    expect(find.text('Bobine externe'), findsNothing);
    expect(find.text('Generic PLA'), findsOneWidget);
    await tester.tap(find.text('Changer'));
    await tester.pumpAndSettle();
    for (final t in ['Bambu Lab', 'Generique', 'Autres marques', 'PolyLite PLA', 'Bambu ABS']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    await tester.enterText(find.byType(TextField), 'petg');
    await tester.pump();
    expect(find.text('Bambu ABS'), findsNothing);
    await tester.tap(find.text('Generic PETG'));
    await tester.pumpAndSettle();
    expect(find.text('Generic PETG'), findsOneWidget);
    expect(find.textContaining('buse 255'), findsOneWidget);
    await tester.tap(find.byTooltip('Rouge'));
    await tester.pump();
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).color, const Color(0xFFD32F2F));
  });

  testWidgets('choosing the parts changes what is on the plate; one part always stays', (tester) async {
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    final fs = FakeSlicer();
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: fs));
    final both = tester.widget<GearViewer>(find.byType(GearViewer)).mesh;
    await tester.tap(find.widgetWithText(FilterChip, 'Couvercle'));
    await tester.pump();
    final one = tester.widget<GearViewer>(find.byType(GearViewer)).mesh;
    expect(one.count, lessThan(both.count));
    await tester.tap(find.widgetWithText(FilterChip, 'Socle')); // the last one cannot be removed
    await tester.pump();
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).mesh.count, one.count);
    await _tapPrint(tester);
    expect(fs.job!.parts.map((p) => p.name), ['Socle']);
  });

  testWidgets('one button: cut, a last go with the filament, the file goes, the print starts on the chosen slot',
      (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final fake = FakePrinter(start: 'run', ams: true);
    final c = await _connected(fake);
    addTearDown(c.dispose);
    final fs = FakeSlicer();
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Boitier switch',
            slicer: fs,
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await tester.tap(find.text('AMS 1  -  2')); // the PETG
    await tester.pumpAndSettle();
    await _tapPrint(tester);

    // the last go: what, with which filament, how long
    expect(find.text('Lancer l\'impression ?'), findsOneWidget);
    expect(find.textContaining('PETG'), findsWidgets);
    expect(find.textContaining('ams 1'), findsWidgets);
    expect(find.textContaining(' couches'), findsOneWidget);
    expect(find.textContaining('premiere couche'), findsOneWidget);
    await _confirm(tester);
    await _network(tester);

    // Bambu Studio was asked for the PETG profile of the spool, its colour, and the settings
    final j = fs.job!;
    expect(j.model, 'h2s');
    expect(j.filament, 'Bambu PETG Basic @BBL H2S');
    expect(j.infoIdx, 'GFG00');
    expect(j.colorHex, '1976D2');
    expect(j.walls, 3);
    expect(j.infill, 15);
    expect(j.supports, isFalse);
    expect(j.thumb, [137, 80, 78, 71, 4]); // the picture for the printer's screen, 512 and 128
    expect(j.thumbSmall, [137, 80, 78, 71, 1]);
    // and its file is the one that arrived on the printer, as it is
    expect(ftp.storedName, 'linea_boitier_switch.gcode.3mf');
    final bytes = ftp.received.takeBytes();
    expect(bytes, fs.file);

    // the start command carries the slot: AMS 0, slot 1, and the md5 of the file that was sent
    final cmd = (jsonDecode(fake.published['device/094000000000000/request']!) as Map)['print'] as Map;
    expect(cmd['command'], 'project_file');
    expect(cmd['use_ams'], true);
    expect(cmd['ams_mapping'], [1]);
    expect(cmd['ams_mapping2'], [
      {'ams_id': 0, 'slot_id': 1}
    ]);
    expect(cmd['md5'], md5.convert(bytes).toString());
    expect(cmd['url'], 'ftp:///linea_boitier_switch.gcode.3mf');
    // the H2 series starts only with a task number and the file name (else it says nothing and stays idle)
    expect(cmd['file'], 'linea_boitier_switch.gcode.3mf');
    expect(cmd['task_id'], isNot('0'));
    expect(cmd['subtask_id'], cmd['task_id']);
    expect(cmd['project_id'], cmd['task_id']);
    // no calibration unless asked: the start is faster
    expect(cmd['bed_leveling'], false);
    expect(cmd['vibration_cali'], false);
    expect(cmd['flow_cali'], false);

    // the live view, then the pause
    expect(find.text('Prepare l\'impression'), findsOneWidget);
    fake.say({
      'print': {'gcode_state': 'RUNNING', 'mc_percent': 12, 'mc_remaining_time': 40, 'layer_num': 5, 'total_layer_num': 50}
    });
    await tester.pumpAndSettle();
    expect(find.text('Imprime'), findsOneWidget);
    expect(find.textContaining('12 %'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    await tester.pump();
    expect(fake.published['device/094000000000000/request'], contains('"pause"'));
  });

  testWidgets('cancelling the last go sends nothing', (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final c = await _connected(FakePrinter(ams: true));
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 't',
            slicer: FakeSlicer(),
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await _tapPrint(tester);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(ftp.commands, isEmpty);
    await _scrollToPrint(tester);
    expect(_printButton, findsOneWidget); // back to the settings
  });

  testWidgets('a printer that does not start is explained, with the exchanges to show', (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final fake = FakePrinter(start: 'fail', ams: true);
    final c = await _connected(fake);
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Essai',
            slicer: FakeSlicer(),
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await _tapPrint(tester);
    await _confirm(tester);
    await _network(tester);

    expect(find.text('Fichier envoye, impression non demarree'), findsOneWidget);
    expect(find.textContaining('file not found'), findsWidgets);
    expect(find.textContaining('Regardez l\'ecran'), findsOneWidget);
    expect(find.textContaining('Fichiers > cle USB'), findsOneWidget);
    expect(find.text('Reessayer le demarrage'), findsOneWidget);
    // the technical details: what was sent and what came back
    await tester.ensureVisible(find.text('Details techniques'));
    await tester.tap(find.text('Details techniques'));
    await tester.pumpAndSettle();
    // the three addresses were tried in turn, each refused with "file not found"
    expect(find.textContaining('envoye :'), findsNWidgets(3));
    expect(find.textContaining('recu :'), findsNWidgets(3));
    final urls = [
      for (final m in fake.sent)
        if (m.contains('project_file')) (jsonDecode(m)['print']['url'] as String)
    ];
    expect(urls, [
      'ftp:///linea_essai.gcode.3mf',
      'file:///sdcard/linea_essai.gcode.3mf',
      'file:///usb/linea_essai.gcode.3mf',
    ]);
    expect(find.textContaining('project_file'), findsWidgets);
  });

  testWidgets('a refused access code during the transfer is reported', (tester) async {
    final ftp = FakeFtp(refuseLogin: true);
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final c = await _connected(FakePrinter(ams: true));
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Essai',
            slicer: FakeSlicer(),
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await _tapPrint(tester);
    await _confirm(tester);
    await _network(tester);
    expect(find.text('Envoi impossible'), findsOneWidget);
    expect(find.textContaining('Code d\'acces refuse'), findsOneWidget);
    expect(find.text('Partager le fichier 3MF'), findsOneWidget);
  });

  testWidgets('without a connected printer the button waits', (tester) async {
    final c = PrinterClient(transport: () => FakePrinter());
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: FakeSlicer()));
    expect(find.text('Aucune imprimante'), findsOneWidget);
    final waiting = find.widgetWithText(FilledButton, 'Imprimante non connectee');
    await _scrollToPrint(tester, waiting);
    final btn = tester.widget<FilledButton>(waiting);
    expect(btn.onPressed, isNull);
  });

  testWidgets('a part too big for the plate is said at once, and cannot be sent', (tester) async {
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: [SlicePart('Grand', buildPlateMesh(400, 20, 5, []).tris)],
            title: 't',
            slicer: FakeSlicer()));
    expect(find.textContaining('Ne tient pas sur le plateau'), findsOneWidget);
    await _scrollToPrint(tester);
    final btn = tester.widget<FilledButton>(_printButton);
    expect(btn.onPressed, isNull);
  });

  testWidgets('if the cutting fails the reason shows and the settings stay', (tester) async {
    final c = await _connected(FakePrinter());
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 't',
            slicer: FakeSlicer(fail: 'Decoupage impossible pour ce test.')));
    await _tapPrint(tester);
    expect(find.textContaining('Decoupage impossible pour ce test'), findsOneWidget);
    await _scrollToPrint(tester);
    expect(_printButton, findsOneWidget);
  });
}

void sendOnlyTests() {
  testWidgets('send without starting: the file goes, nothing is launched, then it can be started', (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final fake = FakePrinter(start: 'run', ams: true);
    final c = await _connected(fake);
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Boitier switch',
            slicer: FakeSlicer(),
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    final sendOnly = find.text('Envoyer a l\'imprimante (sans lancer)');
    await tester.scrollUntilVisible(sendOnly, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(sendOnly);
    await tester.pump();
    // no last-go dialog: nothing physical happens
    expect(find.text('Lancer l\'impression ?'), findsNothing);
    await _network(tester);

    expect(ftp.storedName, 'linea_boitier_switch.gcode.3mf');
    expect(find.text('Fichier envoye'), findsOneWidget);
    expect(find.textContaining('rien n\'a ete lance'), findsOneWidget);
    expect(find.textContaining('Fichiers > cle USB'), findsOneWidget);
    // the printer was not told to start
    expect(fake.published.values.any((m) => m.contains('project_file')), isFalse);

    // starting it afterwards asks for the last go, then sends the start command for the same file
    await tester.tap(find.text('Lancer l\'impression maintenant'));
    await tester.pumpAndSettle();
    expect(find.text('Lancer l\'impression ?'), findsOneWidget);
    await _confirm(tester);
    await _network(tester, 300);
    final cmd = (jsonDecode(fake.published['device/094000000000000/request']!) as Map)['print'] as Map;
    expect(cmd['command'], 'project_file');
    expect(cmd['url'], 'ftp:///linea_boitier_switch.gcode.3mf');
    expect(find.text('Prepare l\'impression'), findsOneWidget);
    // the file was sent once, not again
    expect(ftp.commands.where((l) => l.startsWith('STOR')).length, 1);
  });

  testWidgets('both choices are offered, and both wait for a connected printer', (tester) async {
    final c = PrinterClient(transport: () => FakePrinter());
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: FakeSlicer()));
    final sendOnly = find.text('Envoyer a l\'imprimante (sans lancer)');
    await tester.scrollUntilVisible(sendOnly, 300, scrollable: find.byType(Scrollable).first);
    final btn = tester.widget<OutlinedButton>(find.ancestor(of: sendOnly, matching: find.byType(OutlinedButton)));
    expect(btn.onPressed, isNull);
  });
}

void sdWarning() {
  testWidgets('a printer without an SD card is flagged on the print page', (tester) async {
    final c = await _connected(FakePrinter(ams: true, sdcard: false));
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: FakeSlicer()));
    expect(find.text('Ni carte SD ni cle USB dans l\'imprimante'), findsOneWidget);
    expect(find.textContaining('microSD'), findsOneWidget);
  });

  testWidgets('with a card there is no warning', (tester) async {
    final c = await _connected(FakePrinter(ams: true, sdcard: true));
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: FakeSlicer()));
    expect(find.text('Ni carte SD ni cle USB dans l\'imprimante'), findsNothing);
  });

  testWidgets('a start refused for a missing signature says to enable the developer mode', (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final c = await _connected(FakePrinter(ams: true, start: 'verify'));
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Essai',
            slicer: FakeSlicer(),
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await _tapPrint(tester);
    await _confirm(tester);
    await _network(tester);
    expect(find.text('Fichier envoye, impression non demarree'), findsOneWidget);
    expect(find.textContaining('mode developpeur n\'est pas active'), findsOneWidget);
    expect(find.textContaining('Mode developpeur'), findsOneWidget);
  });
}

void startAddressTests() {
  testWidgets('the second address is the right one: the print starts there, and the others are not tried', (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final fake = FakePrinter(start: 'run', ams: true, acceptUrl: 'file:///sdcard/');
    final c = await _connected(fake);
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Essai',
            slicer: FakeSlicer(),
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    await _tapPrint(tester);
    await _confirm(tester);
    await _network(tester);
    final urls = [
      for (final m in fake.sent)
        if (m.contains('project_file')) (jsonDecode(m)['print']['url'] as String)
    ];
    expect(urls, ['ftp:///linea_essai.gcode.3mf', 'file:///sdcard/linea_essai.gcode.3mf']);
    expect(find.text('Prepare l\'impression'), findsOneWidget);
  });

  testWidgets('an error state stops after one try, says so, and the error can be cleared', (tester) async {
    final ftp = FakeFtp();
    await tester.runAsync(ftp.start);
    addTearDown(() => tester.runAsync(ftp.stop));
    final fake = FakePrinter(start: 'errorstate', ams: true, printError: 0x5004002);
    final c = await _connected(fake);
    addTearDown(c.dispose);
    await _open(
        tester,
        PrintPage(
            printer: c,
            parts: _parts,
            title: 'Essai',
            slicer: FakeSlicer(),
            uploader: FtpsUploader(secure: false, port: ftp.port)));
    // the error is shown before anything is tried
    expect(find.textContaining('signale une erreur (0x5004002)'), findsOneWidget);
    await _tapPrint(tester);
    await _confirm(tester);
    await _network(tester);
    expect(fake.sent.where((m) => m.contains('project_file')).length, 1); // another address would not help
    expect(find.textContaining('etat d\'erreur'), findsOneWidget);

    // clearing it sends the command with the job identifier and the code, and the card goes away
    await tester.tap(find.text('Retour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Effacer'));
    await tester.pump();
    final clear = fake.sent.firstWhere((m) => m.contains('clean_print_error'));
    final p = (jsonDecode(clear) as Map)['print'] as Map;
    expect(p['subtask_id'], '42');
    expect(p['print_error'], 0x5004002);
    await tester.pumpAndSettle();
    expect(find.textContaining('signale une erreur'), findsNothing);
  });
}
void nozzlePageTests() {
  testWidgets('the nozzle of the printer sets the line width and the layers, and is shown', (tester) async {
    final c = await _connected(FakePrinter(ams: true, nozzle: '0.8'));
    addTearDown(c.dispose);
    final fs = FakeSlicer();
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: fs));
    expect(find.text('Buse 0,8 mm'), findsOneWidget);
    expect(find.byType(NozzleArt), findsOneWidget);
    expect(find.text('PEI texturee'), findsOneWidget);
    expect(find.textContaining('Couches de 0,40 mm'), findsOneWidget); // "standard" is half the nozzle
    await tester.tap(find.text('Fine'));
    await tester.pump();
    expect(find.textContaining('Couches de 0,24 mm'), findsOneWidget);
    await tester.tap(find.text('Standard'));
    await _tapPrint(tester);
    expect(fs.job!.nozzle, 0.8);
    expect(fs.job!.layer, 0.4);
    expect(fs.asked, contains('h2s/0.8')); // the profiles of the 0.8 nozzle
  });

  testWidgets('without a nozzle in the report the usual 0.4 is used', (tester) async {
    final c = await _connected(FakePrinter(ams: true));
    addTearDown(c.dispose);
    await _open(tester, PrintPage(printer: c, parts: _parts, title: 't', slicer: FakeSlicer()));
    expect(find.text('Buse 0,4 mm'), findsOneWidget);
    expect(find.textContaining('Couches de 0,20 mm'), findsOneWidget);
  });
}
