import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/models/box_project.dart';
import 'package:caliper_app/ui/figure_diagram.dart';
import 'package:caliper_app/ui/library_page.dart';
import 'package:caliper_app/ui/model_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  setUp(() => SharedPreferences.setMockInitialValues({}));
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

  testWidgets('an old "Modelisation 3D" project opens from the library: its part, the STL of each piece, delete', (tester) async {
    await BoxProjectStore.save(BoxProject(
        id: 'old', name: 'Ancienne boite', updatedAt: DateTime.now(),
        spec: {'width': 60, 'depth': 40, 'height': 25, 'wall': 2.0, 'floor': 2.0, 'lid': 2.0}));
    final client = CaliperClient();
    addTearDown(client.dispose);
    await _open(tester, LibraryPage(client: client));
    await tester.tap(find.text('Ancienne boite'));
    await tester.pump();
    for (var i = 0; i < 50 && find.text('Socle (STL)').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200))); // built in the background
      await tester.pump();
    }
    await tester.pumpAndSettle(); // the page has slid in
    expect(find.byType(ModelDetailPage), findsOneWidget);
    expect(find.text('Socle (STL)'), findsOneWidget);
    expect(find.text('Couvercle (STL)'), findsOneWidget);
    await tester.tap(find.byTooltip('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Ancienne boite'), findsNothing); // back to the library, gone
    expect(await BoxProjectStore.load(), isEmpty);
  });

  test('a free-form old project is built again from its text', () {
    final r = buildOldParts(BoxProject(id: 's', name: 'S', updatedAt: DateTime.now(), solid: 'part Bloc\n+ box c=0,0,5 s=20,20,10'));
    expect(r.problems, isEmpty);
    expect(r.names, ['Bloc']);
    expect(r.meshes.single.count, greaterThan(0));
  });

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
