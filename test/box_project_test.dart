import 'dart:convert';

import 'package:caliper_app/ai/ai_common.dart';
import 'package:caliper_app/ai/box_chat.dart';
import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/models/box_project.dart';
import 'package:caliper_app/ui/board_schematic.dart';
import 'package:caliper_app/ui/box_page.dart';
import 'package:caliper_app/ui/figure_diagram.dart';
import 'package:caliper_app/ui/library_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _reply({bool measures = true, bool photo = false}) => {
      'message': 'Je vois 5 prises RJ45 sur le bord gauche.',
      'questions': [
        if (photo)
          {
            'id': 'ph',
            'text': 'Photo du dessous de la carte, a plat.',
            'kind': 'photo',
            'options': [],
            'unit': '',
            'arrow': null
          },
        if (measures) ...[
          {
            'id': 'w',
            'text': 'Largeur de la carte (bord a bord)',
            'kind': 'measure',
            'options': [],
            'unit': 'mm',
            'arrow': {'x0': 0.0, 'y0': 1.0, 'x1': 1.0, 'y1': 1.0}
          },
          {
            'id': 'd',
            'text': 'Profondeur de la carte',
            'kind': 'measure',
            'options': [],
            'unit': 'mm',
            'arrow': {'x0': 0.0, 'y0': 0.0, 'x1': 0.0, 'y1': 1.0}
          },
          {
            'id': 'h',
            'text': 'Hauteur des prises RJ45',
            'kind': 'measure',
            'options': [],
            'unit': 'mm',
            'arrow': null
          },
        ],
      ],
      'ready': false,
      'layout': {
        'aspect': 1.4,
        'parts': [
          for (var i = 0; i < 5; i++)
            {
              'id': 'rj$i',
              'label': 'RJ45',
              'kind': 'connector',
              'shape': 'rect',
              'x0': 0.0,
              'y0': 0.1 + i * 0.17,
              'x1': 0.2,
              'y1': 0.24 + i * 0.17
            },
          {
            'id': 'h1',
            'label': 'M3',
            'kind': 'hole',
            'shape': 'circle',
            'x0': 0.9,
            'y0': 0.05,
            'x1': 0.95,
            'y1': 0.09
          },
        ],
      },
      'spec': {
        'width': null,
        'depth': null,
        'height': null,
        'wall': 2.0,
        'floor': 2.0,
        'lid': 2.5,
        'screw': 'M3',
        'fixing': 'self_tap',
        'lid_screws': true,
        'board': null,
        'cutouts': [],
      },
    };

String _envelope(Map<String, dynamic> reply) => jsonEncode({
      'content': [
        {'type': 'text', 'text': jsonEncode(reply)}
      ],
      'stop_reason': 'end_turn',
      'usage': {'input_tokens': 1000, 'output_tokens': 500},
    });

MockClient _fake(Map<String, dynamic> Function() reply) =>
    MockClient((req) async => http.Response(_envelope(reply()), 200,
        headers: {'content-type': 'application/json; charset=utf-8'}));

Future<void> _open(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1080, 2640);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: KeyedSubtree(key: UniqueKey(), child: page))); // a new page each time
  await tester.pumpAndSettle();
}

void main() {
  growingField();
  figureAndResetTests();
  compactFormatTests();
  measuresGoToTheAssistantTests();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'anthropic_api_key': 'sk-ant-test'});
  });

  group('names', () {
    test('a project name is made from the first message', () {
      expect(BoxProjectStore.autoName('Une boite pour un ESP32 DevKit'),
          'ESP32 DevKit');
      expect(BoxProjectStore.autoName('Je veux une boite pour ma carte 5 RJ45'),
          'Carte 5 RJ45');
      expect(BoxProjectStore.autoName('   '), 'Boite');
      expect(BoxProjectStore.autoName('x' * 60).length, lessThan(35));
    });

    test('the caliper title is plain ASCII, 16 characters', () {
      expect(caliperTitle('Boîtier réseau éàç'), 'Boitier reseau e');
      expect(caliperTitle('é'), 'e');
      expect(caliperTitle('日本'), 'Boite');
    });
  });

  test('projects are saved, replaced, listed newest first and deleted', () async {
    await BoxProjectStore.save(BoxProject(
        id: 'a', name: 'Premier', updatedAt: DateTime(2026, 1, 1)));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await BoxProjectStore.save(BoxProject(
        id: 'b', name: 'Second', updatedAt: DateTime(2026, 1, 1)));
    await BoxProjectStore.save(BoxProject(
        id: 'a',
        name: 'Premier renomme',
        updatedAt: DateTime(2026, 1, 1),
        history: [
          {'role': 'user', 'content': 'salut'}
        ],
        spec: {'width': 60}));
    final l = await BoxProjectStore.load();
    expect(l.map((e) => e.name), ['Premier renomme', 'Second']);
    expect(l.first.history.single['content'], 'salut');
    expect(l.first.spec!['width'], 60);
    await BoxProjectStore.delete('a');
    expect((await BoxProjectStore.load()).map((e) => e.id), ['b']);
  });

  test('the flat view and the arrows are read from the reply', () {
    final r = BoxChat.parse(AiReply(jsonEncode(_reply(photo: true)), 1, 1));
    expect(r.layout!.aspect, 1.4);
    expect(r.layout!.parts.length, 6);
    expect(r.layout!.parts.first.kind, 'connector');
    expect(r.layout!.parts.last.round, isTrue);
    final m = r.questions.where((q) => q.isMeasure).toList();
    expect(m.length, 3);
    expect(m[0].arrow!.b.dx, 1.0);
    expect(m[2].arrow, isNull);
    expect(r.questions.first.isPhoto, isTrue);
  });

  testWidgets('the project is saved from the first message, with its name',
      (tester) async {
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester,
        BoxPage(client: client, network: _fake(() => _reply(measures: false))));

    await tester.enterText(find.widgetWithText(TextField, 'Votre message'), 'Une boite pour une carte avec 5 prises RJ45');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();

    final saved = await BoxProjectStore.load();
    expect(saved.length, 1);
    final name = saved.single.name; // the title the app gave from the first message
    expect(name, isNotEmpty);
    expect(saved.single.history.length, 2);
    expect(saved.single.lastReply, isNotNull);
    expect(find.text(name), findsOneWidget); // the title of the screen

    // the project is in the library (not on the box screen), and opens there with its conversation
    await _open(tester, BoxPage(client: client, network: _fake(() => _reply())));
    expect(find.text('Mes projets'), findsNothing);
    await _open(tester, LibraryPage(client: client));
    expect(find.text('3D (1)'), findsOneWidget);
    expect(find.text(name), findsOneWidget);
    expect(find.textContaining('IA : '), saved.single.spent > 0 ? findsOneWidget : findsNothing); // what the AI cost
    expect(find.textContaining('appui long'), findsNothing);
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    expect(find.text('Je vois 5 prises RJ45 sur le bord gauche.'), findsOneWidget);  });

  testWidgets('without a name the first message gives one', (tester) async {
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester,
        BoxPage(client: client, network: _fake(() => _reply(measures: false))));
    await tester.enterText(find.widgetWithText(TextField, 'Votre message'), 'Une boite pour un ESP32 DevKit');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    expect((await BoxProjectStore.load()).single.name, 'ESP32 DevKit');
  });

  testWidgets('the flat view shows the cotes without a lettered list, and photos can be asked for',
      (tester) async {
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester,
        BoxPage(client: client, network: _fake(() => _reply(photo: true))));
    await tester.enterText(find.widgetWithText(TextField, 'Votre message'), 'Une boite pour un ESP32 DevKit');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();

    expect(find.text('3 cotes a mesurer'), findsOneWidget);
    expect(find.byType(BoardSchematic), findsOneWidget);
    // no lettered list any more: just the drawing and the button
    for (final l in ['A', 'B', 'C']) {
      expect(find.text(l), findsNothing);
    }
    expect(find.text('Mesurer les 3 cotes avec le Caliper'), findsOneWidget);
    expect(find.text('Photo du dessous de la carte, a plat.'), findsOneWidget);
    expect(find.text('Ajouter la photo'), findsOneWidget);
    // the live bar of the caliper: not connected, with the way to connect it
    expect(find.text('Caliper non connecte'), findsOneWidget);
  });

  testWidgets('the measures open the guided flow with the flat view and the project name',
      (tester) async {
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester,
        BoxPage(client: client, network: _fake(() => _reply())));
    await tester.enterText(find.widgetWithText(TextField, 'Votre message'), 'Une boite pour une carte avec 5 prises RJ45');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Mesurer les 3 cotes avec le Caliper'));
    await tester.tap(find.text('Mesurer les 3 cotes avec le Caliper'));
    await tester.pumpAndSettle();
    // not connected: the flow goes straight to the first cote, on the board drawing
    expect(find.textContaining('Largeur de la carte (bord a bord)'), findsWidgets);
    expect(find.byType(BoardSchematic), findsOneWidget);
    await tester.enterText(find.byType(TextField), '55.6');
    await tester.tap(find.text('Suivant'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Profondeur de la carte'), findsWidgets);
  });

  testWidgets('a box project can be deleted from the library with a long press',
      (tester) async {
    await BoxProjectStore.save(BoxProject(
        id: 'z', name: 'A jeter', updatedAt: DateTime.now(), spec: {'width': 60}));
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester, LibraryPage(client: client));
    expect(find.text('A jeter'), findsOneWidget);
    await tester.longPress(find.text('A jeter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('A jeter'), findsNothing);
    expect(await BoxProjectStore.load(), isEmpty);
  });
}
void growingField() {
  testWidgets('the message field grows with what is typed, then scrolls at 40 % of the screen',
      (tester) async {
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester, BoxPage(client: client));
    final field = find.widgetWithText(TextField, 'Votre message');
    double h() => tester.getSize(find.ancestor(of: field, matching: find.byType(ConstrainedBox)).first).height;
    final one = tester.getSize(field).height;

    // eight lines: all of them show (the old field stopped at four)
    await tester.enterText(field, List.generate(8, (i) => 'Ligne numero ${i + 1}').join('\n'));
    await tester.pumpAndSettle();
    final eight = tester.getSize(field).height;
    expect(eight, greaterThan(one * 4.5), reason: 'one line $one, eight lines $eight');

    // a very long text stops at 40 % of the screen height and scrolls inside
    await tester.enterText(field, List.generate(80, (i) => 'Ligne $i').join('\n'));
    await tester.pumpAndSettle();
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final big = tester.getSize(field).height;
    expect(big, lessThanOrEqualTo(screen * 0.4 + 1));
    expect(big, greaterThan(screen * 0.3));

    // the buttons stay at the bottom, and sending still works the same
    expect(find.byTooltip('Envoyer'), findsOneWidget);
    expect(find.byTooltip('Dicter'), findsOneWidget);
    // emptying it brings it back to one line
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, closeTo(one, 1));
    expect(h(), greaterThan(0));
  });
}

void figureAndResetTests() {
  testWidgets('a measure without an arrow gets a drawn figure and the jaws to use', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FigureDiagram(
                figure: const MeasureFigure('diameter', 'hole', 'inner'), letter: 'A'))));
    expect(find.textContaining('Petits becs'), findsOneWidget);
    expect(FigureDiagram.drawingOf(const MeasureFigure('diameter', 'hole', 'inner')), 'hole');
    expect(FigureDiagram.drawingOf(const MeasureFigure('height', 'connector', 'outer')), 'side');
    expect(FigureDiagram.drawingOf(const MeasureFigure('diameter', 'screw', 'outer')), 'rod');
    expect(FigureDiagram.drawingOf(MeasureFigure.tryParse('distance holesfar inner motor')), 'holesfar');
    expect(MeasureFigure.tryParse('distance holesfar inner motor')!.ctx, 'motor');
    expect(FigureDiagram.drawingOf(MeasureFigure.tryParse('distance holesgap outer')), 'holesgap');
    expect(FigureDiagram.drawingOf(const MeasureFigure('length', 'screw', 'outer')), 'rodlen');
    expect(FigureDiagram.drawingOf(const MeasureFigure('thickness', 'board', 'outer')), 'slab');
    expect(FigureDiagram.drawingOf(null), 'generic');
  });

  testWidgets('the reset button empties the conversation after a confirmation', (tester) async {
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester, BoxPage(client: client, network: _fake(() => _reply())));
    await tester.enterText(find.widgetWithText(TextField, 'Votre message'), 'Une boite pour un ESP32 DevKit');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    expect(find.text('Mesurer les 3 cotes avec le Caliper'), findsOneWidget);
    await tester.tap(find.byTooltip('Remise a zero'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remettre a zero'));
    await tester.pumpAndSettle();
    expect(find.text('Mesurer les 3 cotes avec le Caliper'), findsNothing);
    expect(find.text('Quelle boite voulez-vous ?'), findsOneWidget);
  });
}

void compactFormatTests() {
  test('the figure, its drawing and the arrow can be written as short strings', () {
    final f = MeasureFigure.tryParse('diameter hole inner | ellipse 60 5 140 95; ellipse 90 35 110 65 fill; dim 60 50 140 50; cap vu du bout')!;
    expect((f.kind, f.shape, f.jaws), ('diameter', 'hole', 'inner'));
    expect(f.drawing!.shapes.length, 2);
    expect(f.drawing!.shapes.last.fill, isTrue);
    expect(f.drawing!.dim.x2, 140);
    expect(f.drawing!.caption, 'vu du bout');
    expect(MeasureFigure.tryParse(''), isNull);
    expect(MeasureFigure.tryParse('height connector depth')!.drawing, isNull);
    expect(FigureDrawing.tryParse('rect 1 2 3 4'), isNull); // no arrow: no drawing
  });
}

void measuresGoToTheAssistantTests() {
  testWidgets('when the last measure is taken, the values are sent to the assistant at once', (tester) async {
    final bodies = <String>[];
    final net = MockClient((req) async {
      bodies.add(req.body);
      return http.Response(_envelope(_reply()), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester, BoxPage(client: client, network: net));
    await tester.enterText(find.widgetWithText(TextField, 'Votre message'), 'Une boite pour une carte avec 5 prises RJ45');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Mesurer les 3 cotes avec le Caliper'));
    await tester.tap(find.text('Mesurer les 3 cotes avec le Caliper'));
    await tester.pumpAndSettle();
    for (final v in ['55.6', '30.2', '12.5']) {
      await tester.enterText(find.byType(TextField), v);
      await tester.tap(find.text(v == '12.5' ? 'Terminer' : 'Suivant'));
      await tester.pumpAndSettle();
    }
    expect(bodies.length, 3); // the message, the title, the measures
    expect(bodies.last, contains('55.60 mm'));
    expect(bodies.last, contains('12.50 mm'));
  });
}
