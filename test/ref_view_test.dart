import 'dart:math' as math;
import 'dart:typed_data';

import 'package:caliper_app/ai/cad_client.dart';
import 'package:caliper_app/models/gear.dart';
import 'package:caliper_app/ui/ref_diagram.dart';
import 'package:flutter_test/flutter_test.dart';

/// A closed box, 12 triangles.
GearMesh box(double x, double y, double z) {
  final c = [
    for (var k = 0; k < 8; k++)
      [k & 1 == 0 ? 0.0 : x, k & 2 == 0 ? 0.0 : y, k & 4 == 0 ? 0.0 : z]
  ];
  const f = [
    [0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]
  ];
  final t = <double>[];
  for (final q in f) {
    for (final i in [q[0], q[1], q[2], q[0], q[2], q[3]]) {
      t.addAll(c[i]);
    }
  }
  return GearMesh(Float32List.fromList(t));
}

void main() {
  final board = box(40, 20, 1.6);
  test('a dimension under the board is seen from below', () {
    final (_, pitch) = RefDiagram.clearView(
        board, const CadDim([5, 5, 0], [35, 5, 0], 'iso'));
    expect(pitch, greaterThan(math.pi / 2));
  });
  test('a dimension on top keeps the view asked for', () {
    const dim = CadDim([0, 0, 1.6], [40, 0, 1.6], 'top');
    expect(RefDiagram.clearView(board, dim), RefDiagram.viewOf('top'));
  });
}
