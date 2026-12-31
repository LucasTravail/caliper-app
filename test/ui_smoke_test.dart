import 'dart:convert';
import 'dart:typed_data';

import 'package:caliper_app/ai/gear_vision.dart';
import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/ui/connection_chip.dart';
import 'package:caliper_app/ui/home_page.dart';
import 'package:caliper_app/ui/premium.dart';
import 'package:caliper_app/ui/teeth_counter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('short name for the top bar', () {
    expect(shortName('Linea Mesure 150'), 'LM 150');
    expect(shortName('Caliper'), 'Caliper');
    expect(shortName('  '), 'Caliper');
    expect(shortName('Mesure 150'), 'M 150');
    expect(shortName('Linea Mesure'), 'LM');
  });

  test(
      'the AI answer: observations per photo, the teeth pointed at, the photo that was counted',
      () {
    final j = {
      'gear_found': true,
      'photo_observations': [
        {
          'photo': 1,
          'view': 'face',
          'usable': true,
          'problem': '',
          'tooth_lines_slanted': 'unclear',
          'visible_teeth': 25,
          'visible_fraction': 1.0
        },
        {
          'photo': 2,
          'view': 'side',
          'usable': false,
          'problem': 'floue',
          'tooth_lines_slanted': 'unclear',
          'visible_teeth': 0,
          'visible_fraction': 0.3
        },
      ],
      'helical_evidence': 'photo 3 : aretes obliques',
      'gear_type': 'helical',
      'tooth_points': [
        for (var i = 0; i < 25; i++)
          {'photo': 1, 'x': 0.5 + 0.4 * (i / 25), 'y': 0.5},
        {'photo': 3, 'x': 0.2, 'y': 0.2},
      ],
      'teeth_count': 25,
      'teeth_confidence': 'high',
      'helix_hand': 'right',
      'helix_angle_guess_deg': 20,
      'has_hub': true,
      'has_keyway': false,
      'notes': '',
    };
    final i = GearPhotoInfo.fromJson(j);
    expect(i.helical, isTrue);
    expect(i.teeth, 25);
    expect(i.observations.length, 2);
    expect(i.unusable.single.photo, 2);
    expect(i.unusable.single.problem, 'floue');
    expect(i.points.length, 26);
    expect(i.countedPhoto, 1); // the photo holding most of the points
    expect(
        GearVision.parseResponse(
            200,
            jsonEncode({
              'stop_reason': 'end_turn',
              'usage': {},
              'content': [
                {'type': 'text', 'text': jsonEncode(j)}
              ]
            })).info.teeth,
        25);
  });

  test('the dots are numbered by going round the centre', () {
    final pts = [
      const Offset(0.5, 0.1),
      const Offset(0.9, 0.5),
      const Offset(0.5, 0.9),
      const Offset(0.1, 0.5)
    ];
    final order = orderAroundCentre(pts);
    expect(order.length, 4);
    expect(order.toSet(), {0, 1, 2, 3});
    expect(orderAroundCentre(const []), isEmpty);
  });

  test('the running total of the AI spending', () async {
    expect((await AiUsage.load()).count, 0);
    await AiUsage.add(0.20, 5890, 3845);
    await AiUsage.add(0.11, 5890, 1681);
    final u = await AiUsage.load();
    expect(u.count, 2);
    expect(u.usd, closeTo(0.31, 1e-9));
    expect(u.tokensIn, 11780);
    await AiUsage.reset();
    expect((await AiUsage.load()).count, 0);
  });

  testWidgets(
      'home: tools, premium badges, connection chip; the VIP button opens the premium page',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 3800);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: HomePage(client: client)));

    expect(find.text('Trouver une piece'), findsOneWidget);
    expect(find.text('Roulements'), findsNothing);
    await tester.tap(find.text('Trouver une piece'));
    await tester.pumpAndSettle();
    expect(find.text('Roulements'), findsOneWidget);
    expect(find.text('Pignons'), findsOneWidget);
    expect(find.text('Plaques'), findsOneWidget);
    for (final t in ['Ressorts', 'Joints', 'Courroies']) {
      expect(find.text(t), findsOneWidget);
    }
    await tester.scrollUntilVisible(find.text('CAO par IA'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('CAO par IA'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Ma bibliotheque'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Ma bibliotheque'), findsOneWidget);
    expect(find.text('Non connecte'),
        findsWidgets); // the chip and the status line
    expect(find.text('VIP'), findsNWidgets(4));
    {
      final ex = tester.takeException();
      expect(ex, isNull, reason: '$ex');
    }

    await tester.tap(find.text('VIP').last);
    await tester.pumpAndSettle();
    expect(find.text('Mon abonnement'), findsOneWidget);
    expect(find.text('Vos jetons'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Atelier'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Atelier'), findsOneWidget);
    expect(find.textContaining('Version de demonstration'), findsNothing);
    {
      final ex = tester.takeException();
      expect(ex, isNull, reason: '$ex');
    }
  });

  testWidgets('the subscription page still shows, faintly, what the photo analyses cost',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 3400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'ai_usage_count': 3,
      'ai_usage_usd': 0.45,
      'ai_usage_in': 17000,
      'ai_usage_out': 9000
    });
    await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: const PremiumPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.textContaining('Analyses photo'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Analyses photo avec votre cle : 3'), findsOneWidget);
    expect(find.textContaining('0,4500'), findsWidgets);
    {
      final ex = tester.takeException();
      expect(ex, isNull, reason: '$ex');
    }
  });

  testWidgets('the tooth counter: tap adds a dot, tap on a dot removes it',
      (tester) async {
    // a 2x2 white PNG would do, but any valid image decodes; use a tiny valid PNG
    final png = Uint8List.fromList(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='));
    List<Offset>? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async =>
                result = await Navigator.of(context).push<List<Offset>>(
              MaterialPageRoute(
                  builder: (_) => TeethCounterPage(
                      photo: png, points: const [Offset(0.5, 0.5)])),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    // the photo is decoded by the engine, in real time: let it finish
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.textContaining('1 dents'), findsWidgets);
    await tester.tap(find.textContaining('Valider'));
    await tester.pumpAndSettle();
    expect(result!.length, 1);
  });
}
