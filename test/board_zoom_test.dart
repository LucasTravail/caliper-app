import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:caliper_app/models/box_project.dart';
import 'package:caliper_app/ui/board_schematic.dart';

void main() {
  final layout = BoardLayout.tryParse({
    'aspect': 1.4,
    'parts': [
      {'id': 'a', 'label': 'SD', 'kind': 'connector', 'shape': 'rect', 'x0': 0.4, 'y0': 0.9, 'x1': 0.5, 'y1': 0.96},
    ],
  })!;

  test('a small arrow gets a close-up around it, inside the board', () {
    final z = BoardSchematic.closeUp(layout, const MeasureArrow(Offset(0.4, 0.93), Offset(0.5, 0.93)));
    expect(z, isNotNull);
    expect(z!.left, greaterThanOrEqualTo(0));
    expect(z.right, lessThanOrEqualTo(1));
    expect(z.bottom, lessThanOrEqualTo(1));
    expect(z.width, lessThan(0.5));
    expect(z.contains(const Offset(0.45, 0.93)), isTrue);
  });

  test('a big arrow gets none', () {
    expect(BoardSchematic.closeUp(layout, const MeasureArrow(Offset(0.05, 0.5), Offset(0.95, 0.5))), isNull);
  });

  testWidgets('the close-up draws', (t) async {
    const arrow = MeasureArrow(Offset(0.4, 0.93), Offset(0.5, 0.93));
    final z = BoardSchematic.closeUp(layout, arrow);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: Column(children: [
      BoardSchematic(layout: layout, arrows: const [arrow], current: 0, height: 150, mark: z),
      BoardSchematic(layout: layout, arrows: const [arrow], current: 0, height: 260, view: z),
    ]))));
    expect(tester(t), isTrue);
  });
}

bool tester(WidgetTester t) => t.takeException() == null;
