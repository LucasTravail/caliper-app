import 'dart:convert';

import 'package:caliper_app/ai/ai_common.dart';
import 'package:caliper_app/ai/box_chat.dart';
import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/ui/box_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _spec({bool full = true}) => {
      'width': full ? 60.0 : null,
      'depth': full ? 40.0 : null,
      'height': full ? 25.0 : null,
      'wall': 2.0,
      'floor': 2.0,
      'lid': 2.5,
      'screw': 'M3',
      'fixing': 'insert',
      'lid_screws': true,
      'board': {
        'width': 40.0,
        'depth': 20.0,
        'thickness': 1.6,
        'offset_x': null,
        'offset_y': null,
        'standoff': 5.0,
        'screw': 'M2.5',
        'holes': [
          {'x': 3.0, 'y': 3.0},
          {'x': 37.0, 'y': 17.0}
        ],
      },
      'cutouts': [
        {
          'face': 'front',
          'u': 20.0,
          'v': 10.0,
          'w': 9.0,
          'h': 3.5,
          'round': false,
          'label': 'USB-C'
        }
      ],
    };

String _envelope(Map<String, dynamic> reply) => jsonEncode({
      'content': [
        {'type': 'text', 'text': jsonEncode(reply)}
      ],
      'stop_reason': 'end_turn',
      'usage': {'input_tokens': 1000, 'output_tokens': 500},
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues(
        {'anthropic_api_key': 'sk-ant-test'});
  });

  test('the reply is read: questions, plan, ready', () {
    final r = BoxChat.parse(AiReply(
        jsonEncode({
          'message': 'Voici la boite.',
          'questions': [
            {
              'id': 'q1',
              'text': 'Largeur de la carte ?',
              'kind': 'measure',
              'options': [],
              'unit': 'mm'
            },
            {
              'id': 'q2',
              'text': 'Quelle vis ?',
              'kind': 'choice',
              'options': ['M2.5', 'M3'],
              'unit': ''
            },
          ],
          'ready': true,
          'spec': _spec(),
        }),
        10,
        20));
    expect(r.questions.length, 2);
    expect(r.questions.first.isMeasure, isTrue);
    expect(r.ready, isTrue);
    expect(r.spec!.width, 60);
    expect(r.spec!.board!.holes.length, 2);
    expect(r.spec!.board!.offsetX, isNull);
    expect(r.spec!.cutouts.single.label, 'USB-C');
    expect(r.costUsd, greaterThan(0));
  });

  test('without the three inside dimensions there is no plan and never ready',
      () {
    final r = BoxChat.parse(AiReply(
        jsonEncode({
          'message': 'Dites-moi en plus.',
          'questions': [],
          'ready': true,
          'spec': _spec(full: false),
        }),
        1,
        1));
    expect(r.spec, isNull);
    expect(r.ready, isFalse);
  });

  test('garbage from the model is reported, not thrown as a crash', () {
    expect(() => BoxChat.parse(const AiReply('pas du json', 1, 1)),
        throwsA(isA<PlateVisionException>()));
  });

  test('the schema asks for every field (strict output)', () {
    final s = BoxChat.schema;
    expect((s['required'] as List),
        containsAll(['message', 'questions', 'ready', 'spec']));
    final spec = (s['properties'] as Map)['spec'] as Map;
    for (final k in (spec['properties'] as Map).keys) {
      expect(spec['required'], contains(k));
    }
  });

  testWidgets('a conversation: describe, answer, the box appears',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2640);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final sent = <Map<String, dynamic>>[];
    var turn = 0;
    final fake = MockClient((req) async {
      sent.add(jsonDecode(req.body) as Map<String, dynamic>);
      turn++;
      final reply = turn == 1
          ? {
              'message': 'Je note une carte de 50 x 30.',
              'questions': [
                {
                  'id': 'vis',
                  'text': 'Quelle taille de vis ?',
                  'kind': 'choice',
                  'options': ['M2.5', 'M3'],
                  'unit': ''
                },
                {
                  'id': 'ep',
                  'text': 'Epaisseur des parois ?',
                  'kind': 'number',
                  'options': [],
                  'unit': 'mm'
                },
              ],
              'ready': false,
              'spec': _spec(full: false),
            }
          : {
              'message': 'Voila la boite.',
              'questions': [],
              'ready': true,
              'spec': _spec(),
            };
      return http.Response(_envelope(reply), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final client = CaliperClient();
    addTearDown(client.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: BoxPage(client: client, network: fake)));

    expect(find.text('Quelle boite voulez-vous ?'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Votre message'), 'Une boite pour un ESP32 DevKit');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();

    expect(find.text('Je note une carte de 50 x 30.'), findsOneWidget);
    expect(find.text('Quelle taille de vis ?'), findsOneWidget);
    expect((sent.first['messages'] as List).length, 1);

    // answer the two questions
    await tester.tap(find.text('M3'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '2');
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();

    // the second call carries the first turn, and the answers
    final msgs = sent.last['messages'] as List;
    expect(msgs.length, 3);
    expect(msgs[1]['role'], 'assistant');
    final last = jsonEncode(msgs.last);
    expect(last, contains('Quelle taille de vis ? : M3'));
    expect(last, contains('Epaisseur'));

    expect(find.text('Voila la boite.'), findsOneWidget);
    expect(find.textContaining('Boite 64,00 x 44,00'), findsOneWidget);
    expect(find.text('Socle (STL)'), findsOneWidget);
    expect(find.text('Couvercle (STL)'), findsOneWidget);
  });
}
