import 'dart:convert';
import 'dart:typed_data';

import 'package:caliper_app/ai/ai_common.dart' show PlateVisionException;
import 'package:caliper_app/ai/cad_client.dart';
import 'package:caliper_app/models/box_project.dart';
import 'package:caliper_app/models/cad_files.dart';
import 'package:caliper_app/models/gear.dart' show GearMesh, writeBinaryStl;
import 'package:caliper_app/printer/printer_client.dart';
import 'package:caliper_app/ui/print_page.dart';
import 'package:caliper_app/ui/gear_widgets.dart' show GearViewer;
import 'package:caliper_app/ui/cad_page.dart';
import 'package:caliper_app/ui/ref_diagram.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Uint8List _cubeStl() => writeBinaryStl(GearMesh(Float32List.fromList([0, 0, 0, 10, 0, 0, 0, 10, 0, 10, 0, 0, 10, 10, 0, 0, 10, 0])));

String _okBody({String message = 'Un cube.', String? title, Uint8List? stl, List<Map>? parts}) => jsonEncode({
      'message': message,
      if (title != null) 'title': title,
      'code': 'import cadquery as cq\nresult = cq.Workplane().box(10,10,10)',
      'tries': 2,
      'volume': 1000.0,
      'bbox': [10.0, 10.0, 10.0],
      'solids': 1,
      'stl_b64': base64Encode(stl ?? _cubeStl()),
      if (parts != null) 'parts': parts,
      'step_b64': base64Encode(utf8.encode('ISO-10303-21;')),
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CadFiles.testMemory = {};
  });

  test('the address is made complete', () {
    expect(CadServerStore.normalizeUrl(' cao.exemple.fr/ '), 'https://cao.exemple.fr');
    expect(CadServerStore.normalizeUrl('http://192.168.1.5:8765'), 'http://192.168.1.5:8765');
    expect(CadServerStore.normalizeUrl(''), '');
  });

  test('the STL of the server is read back', () {
    final m = parseBinaryStl(_cubeStl());
    expect(m.count, 2);
    expect(m.tris[3], 10);
    expect(parseBinaryStl(Uint8List(10)).count, 0);
    expect(parseBinaryStl(Uint8List.fromList([...List.filled(80, 0), 255, 255, 0, 0])).count, 0); // lies about its size
  });

  test('the answers of the server', () {
    final r = CadClient.parse(200, _okBody());
    expect(r.bbox, [10.0, 10.0, 10.0]);
    expect(r.tries, 2);
    expect(utf8.decode(r.step!), startsWith('ISO-10303'));
    expect(r.hasPart, isTrue);
    expect(r.questions, isEmpty);
    expect(() => CadClient.parse(401, '{}'), throwsA(isA<PlateVisionException>().having((e) => e.message, 'message', contains('Jeton'))));
    expect(() => CadClient.parse(422, jsonEncode({'detail': 'Pas reussi.'})), throwsA(isA<PlateVisionException>().having((e) => e.message, 'message', 'Pas reussi.')));
    expect(() => CadClient.parse(200, 'oops'), throwsA(isA<PlateVisionException>()));
  });

  test('the request: token, history and the current code', () async {
    late http.Request seen;
    final c = MockClient((req) async {
      seen = req;
      return http.Response(_okBody(), 200);
    });
    await CadClient.design(
      url: 'cao.exemple.fr/',
      token: 'abc',
      messages: [
        {'role': 'user', 'content': 'un cube'}
      ],
      code: 'result = 1',
      images: [Uint8List.fromList([1, 2, 3])],
      client: c,
    );
    expect(seen.url.toString(), 'https://cao.exemple.fr/cad');
    expect(seen.headers['Authorization'], 'Bearer abc');
    final b = jsonDecode(seen.body) as Map;
    expect(b['code'], 'result = 1');
    expect(b['images'], [base64Encode([1, 2, 3])]);
    expect((b['messages'] as List).single['content'], 'un cube');
    final down = MockClient((_) async => throw Exception('no network'));
    expect(
        () => CadClient.design(url: 'x', token: 't', messages: [
              {'role': 'user', 'content': 'a'}
            ], client: down),
        throwsA(isA<PlateVisionException>().having((e) => e.message, 'message', contains('injoignable'))));
  });

  testWidgets('the page: ask for a part, see it, then change it (the code goes back)', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final bodies = <Map>[];
    final c = MockClient((req) async {
      bodies.add(jsonDecode(req.body) as Map);
      return http.Response(_okBody(message: 'Cube ${bodies.length}'), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'un cube de 10');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Cube 1'), findsOneWidget);
    expect(find.textContaining('10.0 x 10.0 x 0.0 mm'), findsOneWidget); // the size, over the view
    await tester.tap(find.byTooltip('Exporter'));
    await tester.pumpAndSettle();
    expect(find.text('STEP'), findsOneWidget);
    expect(find.text('STL'), findsOneWidget);
    await tester.tapAt(const Offset(5, 300)); // closes the menu
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mesurer'), findsOneWidget);
    expect(find.byTooltip('Plein ecran'), findsOneWidget);
    expect(bodies.first.containsKey('code'), isFalse);

    await tester.enterText(find.byType(TextField), 'plus grand');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Cube 2'), findsOneWidget);
    expect(bodies.last['code'], contains('cadquery'));
    expect((bodies.last['messages'] as List).length, 3); // user, assistant, user
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow phone with the keyboard open: nothing overflows', (tester) async {
    // Galaxy Z Flip 5 (1080 x 2640, x3) with the keyboard up and a long message.
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final c = MockClient((req) async => http.Response(_okBody(message: 'Cube'), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'un cube de 10');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choisir des faces'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 1100);
    await tester.enterText(find.byType(TextField), List.filled(30, 'une ligne de texte').join('\n'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the tools of the view: measure mode, full screen and back', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final c = MockClient((req) async => http.Response(_okBody(message: 'Cube'), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'un cube de 10');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Arete'), findsNothing);
    await tester.tap(find.byTooltip('Mesurer'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Arete'), findsOneWidget); // the measure tools, at the bottom of the view
    expect(find.byTooltip('Face'), findsOneWidget);
    expect(find.textContaining('Touchez une face'), findsOneWidget); // a face by default
    await tester.tap(find.byTooltip('Arete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Touchez une arete'), findsOneWidget);
    await tester.tap(find.byTooltip('Aire'));
    await tester.pumpAndSettle();
    expect(find.textContaining('noter sa surface'), findsOneWidget);

    await tester.tap(find.byTooltip('Plein ecran'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing); // the chat is hidden
    expect(find.byTooltip('Face'), findsOneWidget); // the tools stay
    await tester.tap(find.byTooltip('Quitter le plein ecran'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
    // one tool at a time: the section stops the measure, the measure stops the section
    await tester.tap(find.byTooltip('Couper'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Arete'), findsNothing);
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).cut, isNotNull);
    await tester.tap(find.byTooltip('Mesurer'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Arete'), findsOneWidget);
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).cut, isNull);
  });

  testWidgets('several pieces: each its colour, and the eye shows or hides each one', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final two = writeBinaryStl(GearMesh(Float32List.fromList([
      0, 0, 0, 10, 0, 0, 0, 10, 0, 10, 0, 0, 10, 10, 0, 0, 10, 0,
      30, 0, 0, 40, 0, 0, 30, 10, 0,
    ])));
    final c = MockClient((req) async => http.Response(_okBody(message: 'Deux pieces', stl: two), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'deux pieces');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    final viewer = tester.widget<GearViewer>(find.byType(GearViewer));
    expect(viewer.partOf!.toList(), [0, 0, 1]);
    expect(viewer.partColors.length, greaterThan(1));
    expect(find.text('Piece 1'), findsNothing);
    await tester.tap(find.byTooltip('Pieces'));
    await tester.pumpAndSettle();
    expect(find.text('Piece 1'), findsOneWidget);
    expect(find.text('Piece 2'), findsOneWidget);
    await tester.tap(find.text('Piece 2'));
    await tester.pumpAndSettle();
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).hiddenParts, {1});
    await tester.tap(find.text('Piece 2'));
    await tester.pumpAndSettle();
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).hiddenParts, isEmpty);
  });

  testWidgets('the pieces named by the assistant: their names in the eye, kept with the project; the eye and the cut make the view taller', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final two = writeBinaryStl(GearMesh(Float32List.fromList([
      0, 0, 0, 10, 0, 0, 0, 10, 0,
      0, 0, 5, 10, 0, 5, 0, 10, 5, // touches nothing but is named with the first
      30, 0, 0, 40, 0, 0, 30, 10, 0,
    ])));
    final c = MockClient((req) async => http.Response(
        _okBody(message: 'Boitier et carte', stl: two, parts: [
          {'name': 'Boitier', 'tris': 2},
          {'name': 'PCB', 'tris': 1}
        ]),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'un boitier pour une carte');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).partOf!.toList(), [0, 0, 1]); // as named, not as found
    double viewH() => tester.getSize(find.byType(GearViewer)).height;
    final small = viewH();
    await tester.tap(find.byTooltip('Pieces'));
    await tester.pumpAndSettle();
    expect(find.text('Boitier'), findsOneWidget);
    expect(find.text('PCB'), findsOneWidget);
    expect(viewH(), greaterThan(small + 50)); // the eye opens the view, like the other tools
    await tester.tap(find.byTooltip('Pieces'));
    await tester.pumpAndSettle();
    expect(viewH(), closeTo(small, 1));

    await tester.tap(find.byTooltip('Couper'));
    await tester.pumpAndSettle();
    expect(viewH(), greaterThan(small + 50));
    List<double> cut() => tester.widget<GearViewer>(find.byType(GearViewer)).cut!;
    expect(cut(), [0, 0, 1, 2.5]); // Z first, in the middle: what is above z = 2.5 is cut away
    await tester.tap(find.text('X'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Inverser'));
    await tester.pumpAndSettle();
    expect(cut(), [-1, 0, 0, -20]); // X in the middle, the other side kept
    // Face: no cut until a face is touched, then parallel to it
    await tester.tap(find.text('Face'));
    await tester.pumpAndSettle();
    expect(find.text('Touchez la face a suivre.'), findsOneWidget);
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).cut, isNull);
    tester.widget<GearViewer>(find.byType(GearViewer)).onTriangleTap!(0); // the face z = 0, facing +Z
    await tester.pumpAndSettle();
    final f = cut();
    expect(f[2].abs(), closeTo(1, 1e-6));
    expect(f[3] / f[2], closeTo(2.5, 1e-6)); // the plane z = 2.5
    expect(find.text('Touchez la face a suivre.'), findsNothing);
    await tester.tap(find.byTooltip('Couper'));
    await tester.pumpAndSettle();
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).cut, isNull);

    final saved = (await BoxProjectStore.load()).single;
    expect(saved.partNames, ['Boitier', 'PCB']);
    expect(saved.partTris, [2, 1]);
    expect(BoxProject.fromJson(saved.toJson()).partNames, ['Boitier', 'PCB']);
  });

  test('the real object: marked in the pieces, its code sent back until the part exists', () async {
    final r = CadResult.fromJson({
      'message': '',
      'ref_code': 'carte = 1',
      'parts': [
        {'name': 'Boitier', 'tris': 2},
        {'name': 'PCB', 'tris': 1, 'ref': true}
      ]
    });
    expect(r.partRef, [false, true]);
    expect(r.refCode, 'carte = 1');
    final bodies = <Map>[];
    final c = MockClient((req) async {
      bodies.add(jsonDecode(req.body) as Map);
      return http.Response(_okBody(), 200);
    });
    final m = [
      {'role': 'user', 'content': 'a'}
    ];
    await CadClient.design(url: 'x', token: 't', messages: m, refCode: 'carte = 1', client: c);
    await CadClient.design(url: 'x', token: 't', messages: m, code: 'result = 1', refCode: 'carte = 1', client: c);
    expect(bodies[0]['ref_code'], 'carte = 1');
    expect(bodies[1].containsKey('ref_code'), isFalse);
    final p = BoxProject.fromJson(BoxProject(id: 'a', name: 'b', updatedAt: DateTime(2026), partRef: const [false, true]).toJson());
    expect(p.partRef, [false, true]);
  });

  test('the colours of the elements become runs of triangles', () {
    expect(
        colorRuns([
          {'name': 'PCB', 'tris': 5, 'colors': [{'tris': 3, 'color': '#1E6B35'}, {'tris': 2, 'color': null}]},
          {'name': 'Boitier', 'tris': 4, 'colors': []},
        ]),
        [3, 0xFF1E6B35, 2, 0, 4, 0]);
    expect(colorRuns([{'name': 'A', 'tris': 4}]), isEmpty); // no colour at all
  });

  testWidgets('the colours given by the assistant are drawn and kept with the project', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final three = writeBinaryStl(GearMesh(Float32List.fromList([
      0, 0, 0, 10, 0, 0, 0, 10, 0,
      0, 0, 5, 10, 0, 5, 0, 10, 5,
      30, 0, 0, 40, 0, 0, 30, 10, 0,
    ])));
    final c = MockClient((req) async => http.Response(
        _okBody(message: 'Carte', stl: three, parts: [
          {'name': 'PCB', 'tris': 2, 'colors': [{'tris': 1, 'color': '#1E6B35'}, {'tris': 1, 'color': '#202020'}]},
          {'name': 'Boitier', 'tris': 1, 'colors': [{'tris': 1, 'color': null}]}
        ]),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'une carte');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(tester.widget<GearViewer>(find.byType(GearViewer)).colors!.toList(), [0xFF1E6B35, 0xFF202020, 0]);
    final saved = (await BoxProjectStore.load()).single;
    expect(BoxProject.fromJson(saved.toJson()).colors, [1, 0xFF1E6B35, 1, 0xFF202020, 1, 0]);
  });

  testWidgets('the title comes when the assistant knows what the object is, and not after the user renamed it', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    var n = 0;
    final c = MockClient((req) async {
      n++;
      return http.Response(_okBody(message: 'ok', title: n == 1 ? null : 'Boitier ESP32'), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'bonjour');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'un boitier pour ESP32');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Boitier ESP32'), findsOneWidget);
  });

  testWidgets('the part can be printed from its page: each piece, without the real object', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final three = writeBinaryStl(GearMesh(Float32List.fromList([
      0, 0, 0, 10, 0, 0, 0, 10, 0,
      0, 0, 5, 10, 0, 5, 0, 10, 5,
      30, 0, 0, 40, 0, 0, 30, 10, 0,
      60, 0, 0, 70, 0, 0, 60, 10, 0,
    ])));
    final c = MockClient((req) async => http.Response(
        _okBody(message: 'Boitier', stl: three, parts: [
          {'name': 'Boitier', 'tris': 2},
          {'name': 'Couvercle', 'tris': 1},
          {'name': 'Carte', 'tris': 1, 'ref': true},
        ]),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'}));
    final printer = PrinterClient();
    addTearDown(printer.dispose);
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c, printer: printer)));
    expect(find.byTooltip('Imprimer'), findsNothing); // nothing to print yet
    await tester.enterText(find.byType(TextField), 'un boitier pour une carte');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Imprimer'));
    await tester.pumpAndSettle();
    final page = tester.widget<PrintPage>(find.byType(PrintPage));
    expect(page.parts.map((p) => p.name), ['Boitier', 'Couvercle']);
    expect(page.parts.map((p) => p.tris.length), [18, 9]);
    expect(page.parts[1].tris[0], 30);
  });

  testWidgets('one piece: no eye', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final c = MockClient((req) async => http.Response(_okBody(), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'un cube');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pieces'), findsNothing);
  });

  testWidgets('without a server saved, the settings open first', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const CadPage()));
    await tester.enterText(find.byType(TextField), 'un cube');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Serveur CAO'), findsOneWidget);
  });

  testWidgets('the piece is kept in the library with its chat, named by the server, and can be opened again', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final c = MockClient((req) async => http.Response(_okBody(message: 'Cube fait', title: 'Cube test'), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'un cube de 10');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Cube test'), findsOneWidget); // the title of the bar
    final saved = await BoxProjectStore.load();
    expect(saved.length, 1);
    expect(saved.first.name, 'Cube test');
    expect(saved.first.cadCode, contains('cadquery'));
    expect(saved.first.log.map((l) => l['t']), ['un cube de 10', 'Cube fait']);
    expect(CadFiles.testMemory!.containsKey(saved.first.id), isTrue);

    // opened again from the library: chat, name and part are back, and the code goes along with the next message
    late Map body;
    final c2 = MockClient((req) async {
      body = jsonDecode(req.body) as Map;
      return http.Response(_okBody(message: 'Plus grand'), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(project: saved.first, network: c2)));
    await tester.pumpAndSettle();
    expect(find.text('un cube de 10'), findsOneWidget);
    expect(find.text('Cube fait'), findsOneWidget);
    expect(find.byTooltip('Exporter'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'plus grand');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(body['code'], contains('cadquery'));
    expect((body['messages'] as List).length, 3);
    final again = await BoxProjectStore.load();
    expect(again.length, 1); // the same project, not a second one
    expect(again.first.log.length, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a project opened from the library shows the end of its chat', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final p = BoxProject(id: 'long', name: 'Long', updatedAt: DateTime(2026), model: 'cad', log: [
      for (var i = 0; i < 30; i++) {'u': i.isEven, 't': 'Message numero $i\n\navec plusieurs lignes\npour remplir'}
    ]);
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(project: p)));
    await tester.pumpAndSettle();
    expect(find.text('Message numero 29\n\navec plusieurs lignes\npour remplir'), findsOneWidget);
    expect(find.text('Message numero 0\n\navec plusieurs lignes\npour remplir'), findsNothing);
  });

  testWidgets('the piece is deleted from its page, after a confirmation', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final c = MockClient((req) async => http.Response(_okBody(message: 'Cube fait', title: 'Cube test'), 200, headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
            builder: (ctx) => TextButton(
                onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => CadPage(network: c))),
                child: const Text('ouvrir')))));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Supprimer'), findsNothing); // nothing to delete yet
    await tester.enterText(find.byType(TextField), 'un cube de 10');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    final id = (await BoxProjectStore.load()).single.id;

    await tester.tap(find.byTooltip('Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Supprimer « Cube test » ?'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(await BoxProjectStore.load(), hasLength(1));

    await tester.tap(find.byTooltip('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle();
    expect(await BoxProjectStore.load(), isEmpty);
    expect(CadFiles.testMemory!.containsKey(id), isFalse);
    expect(find.text('ouvrir'), findsOneWidget); // back to the library
  });

  testWidgets('a failing server brings the text back and says why', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final c = MockClient((req) async => http.Response(jsonEncode({'detail': 'Je n\'ai pas reussi.'}), 422, headers: {'content-type': 'application/json; charset=utf-8'}));
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'une piece impossible');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Je n\'ai pas reussi.'), findsOneWidget);
    expect(find.text('une piece impossible'), findsWidgets);
    expect(await BoxProjectStore.load(), isEmpty);
  });

  test('the size of a mesh', () {
    expect(meshBox(parseBinaryStl(_cubeStl())), [10.0, 10.0, 0.0]);
    expect(meshBox(GearMesh(Float32List(0))), isEmpty);
  });

  testWidgets('the assistant asks for measures; the answers go back, then the part comes', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'cad_server_url': 'https://cao.exemple.fr', 'cad_server_token': 'tok'});
    final bodies = <Map>[];
    final c = MockClient((req) async {
      bodies.add(jsonDecode(req.body) as Map);
      final headers = {'content-type': 'application/json; charset=utf-8'};
      if (bodies.length == 1) {
        return http.Response(
            jsonEncode({
              'message': 'Il me faut deux cotes.',
              'code': null,
              'title': 'Equerre murale',
              'questions': [
                {'id': 'q1', 'text': 'Diametre de la tige de la vis', 'kind': 'measure', 'unit': 'mm', 'options': [], 'figure': 'diameter screw outer'},
                {'id': 'q2', 'text': 'Materiau', 'kind': 'choice', 'unit': '', 'options': ['PLA', 'PETG'], 'figure': null},
              ],
            }),
            200,
            headers: headers);
      }
      return http.Response(_okBody(message: 'Equerre faite'), 200, headers: headers);
    });
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: CadPage(network: c)));
    await tester.enterText(find.byType(TextField), 'une equerre');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(find.text('Il me faut deux cotes.'), findsOneWidget);
    expect(find.textContaining('A. Diametre de la tige'), findsOneWidget);
    expect(find.text('Mesurer avec le pied a coulisse'), findsNothing); // no caliper given: values are typed
    expect(find.text('Equerre murale'), findsOneWidget);
    expect(await BoxProjectStore.load(), isEmpty); // nothing to keep before there is a part
    final send = find.widgetWithText(FilledButton, 'Envoyer les reponses');
    expect(tester.widget<FilledButton>(send).onPressed, isNull); // nothing answered yet

    await tester.enterText(find.byType(TextField).at(0), '4.2');
    await tester.tap(find.text('PETG'));
    await tester.pump();
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    final msgs = bodies.last['messages'] as List;
    expect(msgs.length, 3);
    expect(msgs.last['content'], contains('A. Diametre de la tige de la vis : 4.2 mm'));
    expect(msgs.last['content'], contains('B. Materiau : PETG'));
    expect(msgs[1]['content'], contains('Questions posees'));
    expect(find.text('Equerre faite'), findsOneWidget);
    expect(find.textContaining('A. Diametre de la tige'), findsOneWidget); // the bubble with the answers, the card is gone
    expect(find.byTooltip('Exporter'), findsOneWidget);
    expect((await BoxProjectStore.load()).length, 1);
    expect(tester.takeException(), isNull);
  });

  test('a measure carries its two points on the model of the real object', () {
    final r = CadResult.fromJson({
      'message': 'm',
      'questions': [
        {'id': 'q1', 'text': 'Largeur', 'kind': 'measure', 'dim': {'a': [0, -15, 22], 'b': [0, 15, 22], 'view': 'top'}},
        {'id': 'q2', 'text': 'Vis', 'kind': 'choice', 'options': ['M3', 'M4'], 'dim': null},
      ],
      'ref_stl_b64': base64Encode(Uint8List(84)),
    });
    expect(r.reference, isNotNull);
    expect(r.questions[0].dim!.b, [0, 15, 22]);
    expect(r.questions[0].dim!.view, 'top');
    expect(r.questions[1].dim, isNull);
    expect(CadDim.tryParse({'a': [0, 1], 'b': [0, 0, 0]}), isNull);
  });

  testWidgets('the measure picture flies from one dimension to the next', (t) async {
    final mesh = parseBinaryStl(_cubeStl());
    Widget at(CadDim d) => MaterialApp(home: Scaffold(body: RefDiagram(mesh: mesh, dim: d, letter: 'A')));
    await t.pumpWidget(at(const CadDim([0, 0, 0], [10, 0, 0], 'top')));
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpWidget(at(const CadDim([0, 0, 0], [0, 2, 0], 'front')));
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  test('each answer says what it cost (Rapide model prices)', () {
    final r = CadResult.fromJson({'message': 'm', 'tokens_in': 1000000, 'tokens_out': 100000});
    expect(r.costUsd, closeTo(3.0, 1e-9));
  });
}
