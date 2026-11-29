import 'dart:math' as math;

import 'package:caliper_app/models/solid.dart';
import 'package:flutter_test/flutter_test.dart';

({double x, double y, double z}) size(List<double> t) {
  var x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9, z0 = 1e9, z1 = -1e9;
  for (var i = 0; i < t.length; i += 3) {
    x0 = math.min(x0, t[i]);
    x1 = math.max(x1, t[i]);
    y0 = math.min(y0, t[i + 1]);
    y1 = math.max(y1, t[i + 1]);
    z0 = math.min(z0, t[i + 2]);
    z1 = math.max(z1, t[i + 2]);
  }
  return (x: x1 - x0, y: y1 - y0, z: z1 - z0);
}

void main() {
  test('a block has its sizes and its volume', () {
    final r = buildSolid('+ box c=0,0,0 s=20,10,5', resolution: 0.5);
    expect(r.ok, isTrue);
    final m = r.meshes.single;
    final s = size(m.tris);
    expect(s.x, closeTo(20, 0.1));
    expect(s.y, closeTo(10, 0.1));
    expect(s.z, closeTo(5, 0.1));
    expect(meshVolume(m), closeTo(1000, 20));
    // rests on the bed
    var zmin = 1e9;
    for (var i = 2; i < m.tris.length; i += 3) {
      zmin = math.min(zmin, m.tris[i]);
    }
    expect(zmin, closeTo(0, 0.001));
  });

  test('a round hole through a cylinder: volume of a tube', () {
    final r = buildSolid('+ cyl c=0,0,0 r=20 h=30\n- cyl c=0,0,0 r=12 h=40', resolution: 0.5);
    expect(r.ok, isTrue);
    final v = meshVolume(r.meshes.single);
    expect(v, closeTo(math.pi * (400 - 144) * 30, 0.02 * math.pi * 256 * 30));
  });

  test('rounded edges take material off the corners', () {
    final sharp = meshVolume(buildSolid('+ box s=20,20,20', resolution: 0.5).meshes.single);
    final round = meshVolume(buildSolid('+ box s=20,20,20 round=4', resolution: 0.5).meshes.single);
    expect(round, lessThan(sharp - 100));
    final ball = meshVolume(buildSolid('+ sphere r=10', resolution: 0.5).meshes.single);
    expect(ball, closeTo(4 / 3 * math.pi * 1000, 100));
  });

  test('several pieces, a polygon, a rotation', () {
    final r = buildSolid('part Socle\n+ box s=10,10,4\npart Anneau\n+ torus rb=10 r=2\npart Triangle\n+ ext pts=0,0/10,0/0,10 z0=0 z1=3 rz=30');
    expect(r.ok, isTrue);
    expect(r.names, ['Socle', 'Anneau', 'Triangle']);
    expect(meshVolume(r.meshes[2]), closeTo(50 * 3, 8));
    expect(previewOfSolids(r.meshes).count, greaterThan(r.meshes.first.count));
  });

  test('a text that makes no sense says why', () {
    final r = buildSolid('hello\n+ blob r=3\n- box s=1,1,1');
    expect(r.ok, isFalse);
    expect(r.problems.length, greaterThanOrEqualTo(3));
    expect(r.meshes, isEmpty);
  });
}
