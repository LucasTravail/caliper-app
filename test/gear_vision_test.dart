import 'dart:convert';

import 'package:caliper_app/ai/gear_vision.dart';
import 'package:caliper_app/ai/plate_vision.dart';
import 'package:flutter_test/flutter_test.dart';

String _answer(Map<String, dynamic> gear, {Map<String, dynamic>? usage}) =>
    jsonEncode({
      'stop_reason': 'end_turn',
      'usage': usage ?? {'input_tokens': 1800, 'output_tokens': 120},
      'content': [
        {'type': 'text', 'text': jsonEncode(gear)},
      ],
    });

void main() {
  test('a helical gear with 24 teeth and a hub', () {
    final a = GearVision.parseResponse(
      200,
      _answer({
        'gear_found': true,
        'gear_type': 'helical',
        'teeth_count': 24,
        'teeth_confidence': 'medium',
        'helix_hand': 'right',
        'helix_angle_guess_deg': 15,
        'has_hub': true,
        'has_keyway': false,
        'notes': '',
      }),
    );
    expect(a.info.type, GearPhotoType.helical);
    expect(a.info.helical, isTrue);
    expect(a.info.teeth, 24);
    expect(a.info.confidence, 'medium');
    expect(a.info.hasHub, isTrue);
    expect(a.inputTokens, 1800);
    expect(a.costUsd, closeTo(1800 * 4 / 1e6 + 120 * 20 / 1e6, 1e-9));
  });

  test('no gear on the photo, HTTP errors: a clear message', () {
    expect(
      () => GearVision.parseResponse(
          200,
          _answer({
            'gear_found': false,
            'gear_type': 'other',
            'teeth_count': 0,
            'teeth_confidence': 'low',
            'helix_hand': 'unknown',
            'helix_angle_guess_deg': 0,
            'has_hub': false,
            'has_keyway': false,
            'notes': '',
          })),
      throwsA(isA<PlateVisionException>()
          .having((e) => e.message, 'message', contains('Aucun pignon'))),
    );
    expect(() => GearVision.parseResponse(401, '{}'),
        throwsA(isA<PlateVisionException>()));
    expect(() => GearVision.parseResponse(429, '{}'),
        throwsA(isA<PlateVisionException>()));
  });

  test('an absurd tooth count is clamped', () {
    final i = GearPhotoInfo.fromJson({
      'gear_found': true,
      'gear_type': 'spur',
      'teeth_count': 5000,
      'teeth_confidence': 'high',
      'helix_hand': 'unknown',
      'helix_angle_guess_deg': 0,
      'has_hub': false,
      'has_keyway': false,
      'notes': '',
    });
    expect(i.teeth, 400);
  });
}
