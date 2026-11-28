import 'dart:math' as math;

import 'package:caliper_app/models/gear.dart' show GearMesh, writeBinaryStl;
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:flutter_test/flutter_test.dart';

/// Closed and consistently oriented surface: each directed edge appears once and so does its reverse.
bool _closed(GearMesh m) {
  String key(int i) {
    String r(double x) => (x * 1e4).round().toString();
    return '${r(m.tris[i])},${r(m.tris[i + 1])},${r(m.tris[i + 2])}';
  }

  final e = <String, int>{};
  for (var t = 0; t < m.count; t++) {
    final k = [key(t * 9), key(t * 9 + 3), key(t * 9 + 6)];
    for (var i = 0; i < 3; i++) {
      final a = k[i], b = k[(i + 1) % 3];
      if (a == b) continue;
      e['$a>$b'] = (e['$a>$b'] ?? 0) + 1;
    }
  }
  for (final en in e.entries) {
    if (en.value != 1) return false;
    final p = en.key.split('>');
    if (e['${p[1]}>${p[0]}'] != 1) return false;
  }
  return true;
}

/// Volume of the solid from its triangles (divergence theorem): positive if the triangles face outwards.
double _volume(GearMesh m) {
  var v = 0.0;
  for (var t = 0; t < m.count; t++) {
    final k = t * 9, f = m.tris;
    v += (f[k] * (f[k + 4] * f[k + 8] - f[k + 5] * f[k + 7]) -
            f[k + 1] * (f[k + 3] * f[k + 8] - f[k + 5] * f[k + 6]) +
            f[k + 2] * (f[k + 3] * f[k + 7] - f[k + 4] * f[k + 6])) /
        6;
  }
  return v;
}

void main() {
  test('a plain plate: a box', () {
    final m = buildPlateMesh(100, 60, 5, const []);
    expect(_closed(m), isTrue);
    expect(_volume(m), closeTo(100 * 60 * 5, 1e-3));
    expect(m.count, 4 + 8); // 2 triangles top + 2 bottom + 8 for the four walls
  });

  test('one round hole: closed solid, volume = plate minus the hole', () {
    final m = buildPlateMesh(100, 80, 6, [circlePolygon(40, 50, 10)]);
    expect(_closed(m), isTrue);
    final hole =
        0.5 * 40 * 100 * math.sin(2 * math.pi / 40) * 10 * 10 / 100 * 0 +
            _polyArea(circlePolygon(40, 50, 10)) * 6;
    expect(_volume(m), closeTo(100 * 80 * 6 - hole, 1e-2));
  });

  test('four holes in the corners, as on a flange', () {
    final holes = [
      circlePolygon(15, 15, 4),
      circlePolygon(85, 15, 4),
      circlePolygon(15, 65, 4),
      circlePolygon(85, 65, 4),
    ];
    final m = buildPlateMesh(100, 80, 8, holes);
    expect(_closed(m), isTrue);
    expect(_volume(m),
        closeTo(100 * 80 * 8 - 4 * _polyArea(holes.first) * 8, 1e-2));
  });

  test('a slot, a hole close to the edge and a hole on top of another one row',
      () {
    final holes = [
      slotPolygon(
          const Offset(30, 40), const Offset(60, 40), 5), // horizontal slot
      slotPolygon(
          const Offset(80, 20), const Offset(80, 50), 4), // vertical slot
      circlePolygon(5, 5, 3), // almost touching the corner
      circlePolygon(20, 70, 3),
      circlePolygon(40, 70, 3),
      circlePolygon(60, 70, 3),
    ];
    final m = buildPlateMesh(100, 80, 4, holes);
    expect(_closed(m), isTrue);
    var holesArea = 0.0;
    for (final h in holes) {
      holesArea += _polyArea(h);
    }
    expect(_volume(m), closeTo((100 * 80 - holesArea) * 4, 1e-1));
  });

  test('a clockwise hole is accepted too', () {
    final m =
        buildPlateMesh(50, 50, 3, [circlePolygon(25, 25, 8).reversed.toList()]);
    expect(_closed(m), isTrue);
  });

  test('a square slot is a circle, no duplicate points', () {
    final p = slotPolygon(const Offset(20, 20), const Offset(20, 20), 5);
    expect(p.length, greaterThanOrEqualTo(3));
    final m = buildPlateMesh(60, 60, 3, [p]);
    expect(_closed(m), isTrue);
  });

  test('the STL of a plate', () {
    final m = buildPlateMesh(100, 60, 5, [circlePolygon(50, 30, 10)]);
    final stl = writeBinaryStl(m, header: 'plaque');
    expect(stl.length, 84 + 50 * m.count);
  });
}

double _polyArea(List<Offset> p) {
  var a = 0.0;
  for (var i = 0; i < p.length; i++) {
    final q = p[(i + 1) % p.length];
    a += p[i].dx * q.dy - q.dx * p[i].dy;
  }
  return a.abs() / 2;
}
