import 'dart:convert';
import 'dart:typed_data';

import 'package:caliper_app/ai/gear_vision.dart';
import 'package:caliper_app/ai/plate_vision.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _gearAnswer = {
  'gear_found': true,
  'gear_type': 'helical',
  'teeth_count': 25,
  'teeth_confidence': 'high',
  'helix_hand': 'right',
  'helix_angle_guess_deg': 15,
  'helical_evidence': 'Les dents sont inclinees sur la tranche.',
  'has_hub': true,
  'has_keyway': true,
  'notes': '',
};

void main() {
  group('models and prices', () {
    test('three levels, the best one is the default', () {
      expect(AiModel.all.map((m) => m.id),
          ['claude-sonnet-5-5', 'claude-opus-5-5', 'claude-fable-5-2']);
      expect(AiModel.byId(null), AiModel.maximum);
      expect(AiModel.byId('claude-opus-5-5'), AiModel.standard);
      expect(AiModel.byId('nope'), AiModel.maximum);
    });

    test('price = tokens x published rate', () {
      // 1076 tokens in and 1364 out on the best model: what the real call used
      expect(AiModel.maximum.cost(1076, 1364),
          closeTo(1076 * 8 / 1e6 + 1364 * 40 / 1e6, 1e-9));
      expect(AiModel.standard.cost(1000000, 0), 4);
      expect(AiModel.fast.cost(0, 1000000), 10);
    });
  });

  group('the request sent to the API', () {
    late Map<String, dynamic> sent;
    late http.BaseRequest req;
    http.Client fake() => MockClient((request) async {
          req = request;
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'stop_reason': 'end_turn',
              'usage': {'input_tokens': 3300, 'output_tokens': 1200},
              'content': [
                {'type': 'text', 'text': jsonEncode(_gearAnswer)},
              ],
            }),
            200,
          );
        });

    test(
        '3 photos, the best model: images in order with their captions, effort high, fallbacks',
        () async {
      final photos = [
        for (var i = 0; i < 3; i++) Uint8List.fromList([1, 2, 3, i])
      ];
      final a = await GearVision.analyze(photos, 'sk-ant-test', client: fake());

      expect(req.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(req.headers['x-api-key'], 'sk-ant-test');
      expect(req.headers['anthropic-version'], '2023-06-01');
      expect(req.headers['anthropic-beta'], 'server-side-fallback-2026-07-01');
      expect(sent['model'], 'claude-fable-5-2');
      expect(sent['fallbacks'], 'default');
      expect((sent['output_config'] as Map)['effort'], 'high');
      expect(((sent['output_config'] as Map)['format'] as Map)['type'],
          'json_schema');
      // thinking is left to the model, and no sampling parameters (they are rejected on these models)
      expect(sent.containsKey('thinking'), isFalse);
      expect(sent.containsKey('temperature'), isFalse);
      expect(sent.containsKey('tool_choice'), isFalse);

      final content =
          ((sent['messages'] as List).single as Map)['content'] as List;
      final images =
          content.where((b) => (b as Map)['type'] == 'image').toList();
      expect(images.length, 3);
      final texts = content
          .where((b) => (b as Map)['type'] == 'text')
          .map((b) => (b as Map)['text'] as String)
          .toList();
      expect(texts.first, startsWith('Photo 1 sur 3'));
      expect(texts[1], startsWith('Photo 2 sur 3'));
      expect(texts[1], contains('de cote'));
      expect(((images.first as Map)['source'] as Map)['data'],
          base64Encode([1, 2, 3, 0]));

      expect(a.photos, 3);
      expect(a.model, AiModel.maximum);
      expect(a.info.helical, isTrue);
      expect(a.info.teeth, 25);
      expect(a.info.hasKeyway, isTrue);
      expect(a.info.helicalEvidence, contains('tranche'));
      expect(a.costUsd, closeTo(3300 * 8 / 1e6 + 1200 * 40 / 1e6, 1e-9));
    });

    test('the plate analysis uses the chosen model too', () async {
      final client = MockClient((request) async {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'stop_reason': 'end_turn',
            'usage': {'input_tokens': 1000, 'output_tokens': 500},
            'content': [
              {
                'type': 'text',
                'text': jsonEncode({
                  'plate_found': true,
                  'outline': 'rectangle',
                  'aspect_ratio': 1.0,
                  'holes': [],
                  'notes': ''
                }),
              },
            ],
          }),
          200,
        );
      });
      final a = await PlateVision.analyze(Uint8List.fromList([9]), 'k',
          model: AiModel.fast, client: client);
      expect(sent['model'], 'claude-sonnet-5-5');
      expect(a.model, AiModel.fast);
      expect(a.costUsd, closeTo(1000 * 2 / 1e6 + 500 * 10 / 1e6, 1e-9));
    });

    test('a refusal or a cut answer gives a clear message', () {
      String body(String stop) =>
          jsonEncode({'stop_reason': stop, 'content': [], 'usage': {}});
      expect(() => GearVision.parseResponse(200, body('refusal')),
          throwsA(isA<PlateVisionException>()));
      expect(() => GearVision.parseResponse(200, body('max_tokens')),
          throwsA(isA<PlateVisionException>()));
    });
  });
}
