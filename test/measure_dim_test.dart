import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:caliper_app/models/face_pick.dart';
import 'package:caliper_app/models/mesh_measure.dart';
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:flutter_test/flutter_test.dart';

MeasureItem _face(List<double> c, List<double> n) =>
    MeasureItem.face(area: 100, planar: true, normal: n, size: const [10, 10, 0], centre: c, triangles: const {});

void main() {
  test('two parallel faces: the dimension is square to them (the planar gap), not centre to centre', () {
    final d = dimensionOf(_face([0, 0, 0], [0, 0, 1]), _face([30, 5, 12], [0, 0, -1]));
    expect(d.text, '12.00 mm');
    expect(d.a, [0, 0, 0]);
    expect(d.b[2], closeTo(12, 1e-9));
    expect(d.b[0], closeTo(0, 1e-9)); // straight up from the first face
  });

  test('two faces at an angle give the angle', () {
    expect(dimensionOf(_face([0, 0, 0], [0, 0, 1]), _face([5, 0, 5], [1, 0, 0])).text, '90.0°');
  });

  test('an edge and a face: the distance square to the face', () {
    final e = MeasureItem.edge(points: const [[0, 0, 8], [10, 0, 8]], length: 10, triangles: const {});
    final d = dimensionOf(e, _face([3, 3, 0], [0, 0, 1]));
    expect(d.text, '8.00 mm');
    expect(d.b[2], closeTo(0, 1e-9));
  });

  test('two straight edges: the shortest gap', () {
    final a = MeasureItem.edge(points: const [[0, 0, 0], [10, 0, 0]], length: 10, triangles: const {});
    final b = MeasureItem.edge(points: const [[0, 5, 0], [10, 5, 0]], length: 10, triangles: const {});
    expect(dimensionOf(a, b).text, '5.00 mm');
  });

  test('a face says its size, its area only on demand (written on the part)', () {
    final f = _face([0, 0, 0], [0, 0, 1]);
    expect(f.lines.join(' '), isNot(contains('Aire')));
    expect(f.areaText, '100 mm²');
  });

  group('a hole (a cylinder) and a face', () {
    // a 60 x 40 x 12 plate with a hole of diameter 18 at (30, 20)
    final plate = buildPlateMesh(60, 40, 12, [
      [for (var k = 0; k < 48; k++) Offset(30 + 9 * math.cos(k * math.pi / 24), 20 + 9 * math.sin(k * math.pi / 24))]
    ]);
    int triWhere(bool Function(List<double> c, List<double> n) ok) {
      for (var i = 0; i < plate.count; i++) {
        final f = faceAround(plate, i);
        final k = i * 9;
        final c = [for (var q = 0; q < 3; q++) (plate.tris[k + q] + plate.tris[k + 3 + q] + plate.tris[k + 6 + q]) / 3];
        if (ok(c, f.normal)) return i;
      }
      return -1;
    }

    MeasureItem item(int tri) {
      final f = faceAround(plate, tri);
      return MeasureItem.face(
          area: f.area,
          planar: f.planar,
          normal: f.normal,
          size: f.size,
          centre: f.centre,
          triangles: f.tris,
          cylinder: f.planar ? null : fitCylinder(plate, f.tris));
    }

    final hole = item(triWhere((c, n) => (math.sqrt(math.pow(c[0] - 30, 2) + math.pow(c[1] - 20, 2)) - 9).abs() < 0.5 && n[2].abs() < 0.1));
    final left = item(triWhere((c, n) => c[0].abs() < 1e-6 && n[0] < -0.9));

    test('the hole is seen as a cylinder: its axis and its diameter', () {
      final cy = hole.cylinder!;
      expect(cy.radius, closeTo(9, 0.01));
      expect(cy.axis[2].abs(), closeTo(1, 1e-6));
      expect(cy.point[0], closeTo(30, 0.01));
      expect(cy.point[1], closeTo(20, 0.01));
      expect(hole.title, 'Cylindre');
      expect(hole.lines.single, 'Diametre 18.00 mm');
      expect(left.cylinder, isNull);
    });

    test('centre distance (entraxe), nearest and farthest, as in a CAD program', () {
      expect(hasRoundChoice(left, hole), isTrue);
      expect(hasRoundChoice(left, left), isFalse);
      expect(measureOf(left, hole).text, '30.00 mm');
      expect(measureOf(left, hole, MeasureKind.min).text, '21.00 mm');
      expect(measureOf(left, hole, MeasureKind.max).text, '39.00 mm');
      final d = measureOf(left, hole);
      expect(d.a[0], closeTo(0, 1e-6)); // from the face (first picked) to the axis
      expect(d.b[0], closeTo(30, 0.01));
    });
  });
}
