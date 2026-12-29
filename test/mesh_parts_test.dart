import 'dart:typed_data';

import 'package:caliper_app/models/gear.dart' show GearMesh;
import 'package:caliper_app/models/mesh_parts.dart';
import 'package:flutter_test/flutter_test.dart';

/// Two squares (two triangles each) that do not touch, the second one smaller and made of more triangles.
GearMesh _two() => GearMesh(Float32List.fromList([
      // piece 1: a square of 2 triangles
      0, 0, 0, 10, 0, 0, 0, 10, 0, 10, 0, 0, 10, 10, 0, 0, 10, 0,
      // piece 2: 3 triangles, far away
      50, 0, 0, 52, 0, 0, 50, 2, 0, 52, 0, 0, 52, 2, 0, 50, 2, 0, 52, 0, 0, 54, 0, 0, 52, 2, 0,
    ]));

void main() {
  test('separate pieces are found, the biggest (most triangles) first', () {
    final p = MeshParts.split(_two());
    expect(p.count, 2);
    expect(p.of.toList(), [1, 1, 0, 0, 0]);
  });

  test('one piece stays one piece', () {
    final p = MeshParts.split(GearMesh(Float32List.fromList([0, 0, 0, 10, 0, 0, 0, 10, 0, 10, 0, 0, 10, 10, 0, 0, 10, 0])));
    expect(p.count, 1);
  });
}
