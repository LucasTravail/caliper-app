import 'dart:math' as math;
import 'dart:typed_data';

import 'package:caliper_app/models/mesh_smooth.dart';
import 'package:flutter_test/flutter_test.dart';

double _area(Float32List t) {
  var a = 0.0;
  for (var i = 0; i < t.length; i += 9) {
    final ux = t[i + 3] - t[i], uy = t[i + 4] - t[i + 1], uz = t[i + 5] - t[i + 2];
    final wx = t[i + 6] - t[i], wy = t[i + 7] - t[i + 1], wz = t[i + 8] - t[i + 2];
    final nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
    a += math.sqrt(nx * nx + ny * ny + nz * nz) / 2;
  }
  return a;
}

void main() {
  test('a long thin triangle is cut into small ones, same surface, same side', () {
    final src = Float32List.fromList([0, 0, 0, 100, 0, 0, 0, 2, 0]);
    final s = smoothMesh(src, maxEdge: 10);
    expect(s.count, greaterThan(10));
    expect(_area(s.tris), closeTo(100, 0.01));
    for (var i = 0; i < s.tris.length; i += 9) {
      for (var e = 0; e < 3; e++) {
        final a = e * 3, b = ((e + 1) % 3) * 3;
        final l = math.sqrt(math.pow(s.tris[i + a] - s.tris[i + b], 2) + math.pow(s.tris[i + a + 1] - s.tris[i + b + 1], 2));
        expect(l, lessThanOrEqualTo(10.0001));
      }
    }
    // all of them still face +Z
    for (var i = 0; i < s.normals.length; i += 3) {
      expect(s.normals[i + 2], closeTo(1, 1e-5));
    }
    expect(s.origin.toSet(), {0});
  });

  test('a cube keeps its sharp edges, a round hole is shaded smoothly', () {
    // two faces of a cube corner at 90 degrees: each corner keeps the normal of its own face
    final cube = Float32List.fromList([
      0, 0, 0, 1, 0, 0, 0, 1, 0, // z = 0 face, normal -Z (clockwise seen from +Z)
      0, 0, 0, 0, 0, 1, 1, 0, 0, // y = 0 face, normal -Y
    ]);
    final c = smoothMesh(cube, maxEdge: 10);
    expect(c.count, 2);
    expect(c.normals[2].abs(), closeTo(1, 1e-5));
    expect(c.normals[9 + 1].abs(), closeTo(1, 1e-5));

    // a 24-sided prism (a cylinder): the normal at a corner points away from the axis, between the two facets
    const sides = 24;
    final tri = <double>[];
    for (var i = 0; i < sides; i++) {
      final a0 = 2 * math.pi * i / sides, a1 = 2 * math.pi * (i + 1) / sides;
      final x0 = math.cos(a0), y0 = math.sin(a0), x1 = math.cos(a1), y1 = math.sin(a1);
      tri.addAll([x0, y0, 0, x1, y1, 0, x1, y1, 5, x0, y0, 0, x1, y1, 5, x0, y0, 5]);
    }
    final s = smoothMesh(Float32List.fromList(tri), maxEdge: 100);
    for (var i = 0; i < s.count * 3; i++) {
      final x = s.tris[i * 3], y = s.tris[i * 3 + 1];
      final r = math.sqrt(x * x + y * y);
      expect(s.normals[i * 3] * x / r + s.normals[i * 3 + 1] * y / r, closeTo(1, 1e-3), reason: 'corner $i');
    }
  });

  test('empty mesh and a limit on the number of triangles', () {
    expect(smoothMesh(Float32List(0)).count, 0);
    final src = Float32List.fromList([0, 0, 0, 1000, 0, 0, 0, 1000, 0]);
    final s = smoothMesh(src, maxEdge: 0.5, maxTriangles: 2000);
    expect(s.count, lessThanOrEqualTo(2000 * 2));
    expect(_area(s.tris), closeTo(500000, 5));
  });
}
