import 'dart:convert';

import 'package:caliper_app/ai/plate_vision.dart';
import 'package:caliper_app/dxf/dxf.dart';
import 'package:caliper_app/models/plate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('measurement plan', () {
    test('a square plate with one round hole needs A..E', () {
      final plan = PlatePlan.of(Plate.demo);
      expect(plan.items.map((i) => i.letter).join(), 'ABCDE');
      expect(plan.items.map((i) => i.kind), [
        MeasureKind.plateWidth,
        MeasureKind.plateHeight,
        MeasureKind.diameter,
        MeasureKind.edgeX,
        MeasureKind.edgeY,
      ]);
    });

    test('a slot adds its length and width', () {
      final plan = PlatePlan.of(const Plate(
          aspect: 1.5, holes: [Hole(HoleKind.slot, 0.3, 0.4, 0.7, 0.5)]));
      expect(plan.items.map((i) => i.kind), contains(MeasureKind.slotLength));
      expect(plan.items.map((i) => i.kind), contains(MeasureKind.slotWidth));
      expect(plan.items.length, 6);
    });
  });

  group('drawing from measures', () {
    // demo hole: left-top quarter, so the strips are measured from the left and the top edges
    final plan = PlatePlan.of(Plate.demo);
    // A width 100, B height 80, C diameter 20, D strip left 15, E strip top 10
    final v = {'A': 100.0, 'B': 80.0, 'C': 20.0, 'D': 15.0, 'E': 10.0};

    test('the circle is placed from the strips', () {
      final e = plan.build(v);
      final c = e.whereType<DxfCircle>().single;
      expect(c.r, 10);
      expect(c.cx, closeTo(25, 1e-9)); // 15 + 10
      expect(c.cy, closeTo(60, 1e-9)); // 80 - 10 - 10 (Y up)
      expect(e.whereType<DxfLine>().length, 4);
    });

    test('a hole outside the plate is reported', () {
      expect(plan.check(v), isEmpty);
      expect(plan.check({...v, 'D': 95.0}), isNotEmpty);
      expect(plan.check({'A': 100.0}), isNotEmpty);
    });

    test('a horizontal slot gives 2 lines and 2 arcs', () {
      final p = PlatePlan.of(const Plate(
          aspect: 1.5, holes: [Hole(HoleKind.slot, 0.2, 0.4, 0.5, 0.5)]));
      final e = p.build(
          {'A': 120.0, 'B': 80.0, 'C': 30.0, 'D': 10.0, 'E': 12.0, 'F': 25.0});
      expect(e.whereType<DxfArc>().length, 2);
      expect(e.whereType<DxfLine>().length, 6); // 4 outline + 2 straight sides
    });
  });

  group('identical holes', () {
    test('the 4 corner holes form one group', () {
      expect(Plate.demoFour.similarGroups(), [
        [0, 1, 2, 3]
      ]);
    });

    test('holes of different size or distance to the sides are not grouped',
        () {
      const p = Plate(aspect: 1, holes: [
        Hole(HoleKind.circle, 0.1, 0.1, 0.2, 0.2),
        Hole(HoleKind.circle, 0.7, 0.1, 0.9, 0.3), // bigger
        Hole(HoleKind.circle, 0.1, 0.4, 0.2,
            0.5), // same size, but not the same distance to the top/bottom
      ]);
      expect(p.similarGroups(), isEmpty);
    });

    test('measured once: 3 measures for the hole + A, B instead of 3 per hole',
        () {
      final all = PlatePlan.of(Plate.demoFour);
      expect(all.items.length, 2 + 4 * 3);
      final once = PlatePlan.of(Plate.demoFour, sameGroups: {0});
      expect(once.items.length, 2 + 3);
      // A width 100, B height 120, C diameter 12, D strip to the nearest side 10, E strip to the nearest top/bottom 15
      final v = {'A': 100.0, 'B': 120.0, 'C': 12.0, 'D': 10.0, 'E': 15.0};
      expect(once.check(v), isEmpty);
      final circles = once.build(v).whereType<DxfCircle>().toList();
      expect(circles.length, 4);
      expect(circles.map((c) => c.r).toSet(), {6.0});
      // mirrored on the four corners: x = 16 or 84, y = 21 or 99
      expect(circles.map((c) => '${c.cx.round()},${c.cy.round()}').toSet(),
          {'16,99', '84,99', '16,21', '84,21'});
    });
  });

  group('sketch editing', () {
    test('a circle stays round whatever the proportions of the plate', () {
      for (final aspect in [0.5, 1.0, 2.0]) {
        final h = Hole.circleAt(0.5, 0.5, 0.2, aspect);
        expect(h.wUnits(), closeTo(0.2, 1e-9));
        expect(h.hUnits(aspect), closeTo(0.2, 1e-9));
      }
    });

    test('moving a hole keeps its size and keeps it inside the plate', () {
      final h = Hole.circleAt(0.5, 0.5, 0.2, 1.5).movedTo(2, -3, 1.5);
      expect(h.x1, lessThanOrEqualTo(1));
      expect(h.y0, greaterThanOrEqualTo(0));
      expect(h.wUnits(), closeTo(0.2, 1e-9));
      expect(h.hUnits(1.5), closeTo(0.2, 1e-9));
    });

    test('changing the proportions keeps the circles round', () {
      final p = const Plate(aspect: 1, holes: [])
          .withHoles([Hole.circleAt(0.3, 0.3, 0.1, 1)]).withAspect(2);
      expect(p.aspect, 2);
      expect(p.holes.single.wUnits(), closeTo(p.holes.single.hUnits(2), 1e-9));
    });

    test('a slot can be vertical or horizontal', () {
      final v = Hole.slotAt(0.5, 0.5, 0.3, 0.1, false, 1);
      final h = Hole.slotAt(0.5, 0.5, 0.3, 0.1, true, 1);
      expect(const Plate(aspect: 1, holes: []).horizontal(v), isFalse);
      expect(const Plate(aspect: 1, holes: []).horizontal(h), isTrue);
    });

    test('many holes: the letters go on after Z (AA, AB...) instead of failing',
        () {
      final holes = [
        for (var i = 0; i < 12; i++) Hole.circleAt(0.1 + 0.07 * i, 0.5, 0.04, 1)
      ];
      final plan = PlatePlan.of(Plate(aspect: 1, holes: holes));
      expect(plan.items.length, 2 + 12 * 3);
      expect(plan.items[25].letter, 'Z');
      expect(plan.items[26].letter, 'AA');
      expect(plan.items.map((i) => i.letter).toSet().length,
          plan.items.length); // all different
    });
  });

  test('rounding of the measures', () {
    expect(roundTo(3.01, 0.1), 3.0);
    expect(roundTo(3.04, 0.1), 3.0);
    expect(roundTo(3.06, 0.1), 3.1);
    expect(roundTo(60.94, 0.5), 61.0);
    expect(roundTo(60.94, 1), 61.0);
    expect(roundTo(3.01, 0), 3.01);
  });

  test(
      'the DXF says it is in millimetres (otherwise SolidWorks reads 60.94 as inches: 1548 mm)',
      () {
    final t = writeDxf(const [DxfLine(0, 0, 1, 1)]);
    expect(t, contains('9\n\$INSUNITS\n70\n4\n'));
    expect(t, contains('9\n\$MEASUREMENT\n70\n1\n'));
  });

  test('price of an analysis: tokens x published rates', () {
    final a = PlateAnalysis(
        Plate.demo, 2000, 300); // 2000 in at 4 $/M + 300 out at 20 $/M
    expect(a.costUsd, closeTo(0.008 + 0.006, 1e-9));
  });

  test('the answer carries the usage that gives the price', () {
    final body = jsonEncode({
      'stop_reason': 'end_turn',
      'usage': {'input_tokens': 1500, 'output_tokens': 200},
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
    });
    final a = PlateVision.parseResponse(200, body);
    expect(a.inputTokens, 1500);
    expect(a.outputTokens, 200);
    expect(a.costUsd, closeTo(0.006 + 0.004, 1e-9));
  });

  test('DXF text has the right structure', () {
    final text = writeDxf(const [
      DxfLine(0, 0, 10, 0),
      DxfCircle(5, 5, 2),
      DxfArc(0, 0, 3, 270, 90)
    ]);
    expect(text, startsWith('0\nSECTION\n2\nHEADER'));
    expect(text, contains('0\nLINE\n8\n0\n10\n0.0000\n20\n0.0000'));
    expect(
        text,
        contains(
            '0\nCIRCLE\n8\n0\n10\n5.0000\n20\n5.0000\n30\n0.0\n40\n2.0000'));
    expect(text, contains('50\n270.0000\n51\n90.0000'));
    expect(text, endsWith('0\nENDSEC\n0\nEOF\n'));
  });

  group('vision answer', () {
    String ok(Map<String, dynamic> plate) => jsonEncode({
          'stop_reason': 'end_turn',
          'content': [
            {'type': 'thinking', 'thinking': ''},
            {'type': 'text', 'text': jsonEncode(plate)},
          ],
        });

    test('a good answer becomes a plate', () {
      final plate = PlateVision.parseResponse(
          200,
          ok({
            'plate_found': true,
            'outline': 'rectangle',
            'aspect_ratio': 1.2,
            'holes': [
              {'kind': 'circle', 'x0': 0.4, 'y0': 0.4, 'x1': 0.6, 'y1': 0.6},
            ],
            'notes': '',
          }));
      expect(plate.plate.aspect, 1.2);
      expect(plate.plate.holes.single.kind, HoleKind.circle);
    });

    test(
        'no plate / non rectangular outline / HTTP errors give a clear message',
        () {
      expect(
        () => PlateVision.parseResponse(
            200,
            ok({
              'plate_found': false,
              'outline': 'other',
              'aspect_ratio': 1,
              'holes': [],
              'notes': ''
            })),
        throwsA(isA<PlateVisionException>()
            .having((e) => e.message, 'message', contains('Aucune plaque'))),
      );
      expect(
        () => PlateVision.parseResponse(
            200,
            ok({
              'plate_found': true,
              'outline': 'other',
              'aspect_ratio': 1,
              'holes': [],
              'notes': ''
            })),
        throwsA(isA<PlateVisionException>()
            .having((e) => e.message, 'message', contains('rectangulaires'))),
      );
      expect(() => PlateVision.parseResponse(401, '{}'),
          throwsA(isA<PlateVisionException>()));
      expect(
          () => PlateVision.parseResponse(500, '{"error":{"message":"boom"}}'),
          throwsA(isA<PlateVisionException>()));
    });
  });
}
