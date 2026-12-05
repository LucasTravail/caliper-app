import 'package:caliper_app/models/plate.dart';
import 'package:flutter_test/flutter_test.dart';

// 6 holes, 2 columns of 3: the three on the left are at the same distance of the left side, the three on the right too.
Plate _six() {
  const a = 0.5; // plate width / height
  Hole c(double cx, double cy) => Hole.circleAt(cx, cy, 0.08, a);
  return Plate(aspect: a, holes: [
    c(0.2, 0.2), c(0.2, 0.5), c(0.2, 0.8),
    c(0.8, 0.2), c(0.8, 0.5), c(0.8, 0.8),
  ]);
}

void main() {
  test('holes measured one by one at the same distance of a side are reported', () {
    final plan = PlatePlan.of(_six());
    final v = <String, double>{};
    for (final it in plan.items) {
      v[it.letter] = switch (it.kind) {
        MeasureKind.plateWidth => 100,
        MeasureKind.plateHeight => 50,
        MeasureKind.diameter => 6,
        // left column: 12.4 / 12.5 / 12.4 from the left; right column: 12.4 from the right
        MeasureKind.edgeX => it.hole == 1 ? 12.5 : 12.4,
        // rows: top 8 / middle 20 / bottom 8
        MeasureKind.edgeY => it.hole % 3 == 1 ? 20.0 : 8.0,
        _ => 1,
      };
    }
    final al = plan.alignments(v);
    final left = al.where((a) => a.vertical && a.nearFirstSide).single;
    expect(left.holes, [0, 1, 2]);
    expect(left.spread, closeTo(0.1, 1e-9));
    expect(left.message(), contains('1, 2 et 3'));
    expect(left.message(), contains('bord gauche'));
    final right = al.where((a) => a.vertical && !a.nearFirstSide).single;
    expect(right.holes, [3, 4, 5]);
    // rows: top holes 1 and 4 (8 mm), bottom holes 3 and 6 (8 mm from the bottom)
    expect(al.where((a) => !a.vertical).length, greaterThanOrEqualTo(2));
  });

  test('measures further apart than the tolerance are not reported', () {
    final plan = PlatePlan.of(_six());
    final v = {
      for (final it in plan.items)
        it.letter: it.kind == MeasureKind.edgeX ? 10.0 + it.hole * 3 : 20.0 + it.hole * 5,
    };
    expect(plan.alignments(v), isEmpty);
  });
}
