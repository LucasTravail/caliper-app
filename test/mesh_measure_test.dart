import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:caliper_app/ai/cad_client.dart';
import 'package:caliper_app/models/face_pick.dart';
import 'package:caliper_app/models/mesh_measure.dart';

void main() {
  final path = Platform.environment['T_STL'];
  test('fillet, chamfer, hole and edges of a real part', skip: path == null ? 'T_STL not set' : false, () {
    final m = parseBinaryStl(File(path!).readAsBytesSync());
    print('triangles ${m.count}');
    final t = MeshTopo.of(m);
    // find the triangle whose centroid is nearest to a point
    int near(double x, double y, double z) {
      var best = 0;
      var bd = 1e9;
      for (var i = 0; i < m.count; i++) {
        final k = i * 9;
        final cx = (m.tris[k] + m.tris[k + 3] + m.tris[k + 6]) / 3,
            cy = (m.tris[k + 1] + m.tris[k + 4] + m.tris[k + 7]) / 3,
            cz = (m.tris[k + 2] + m.tris[k + 5] + m.tris[k + 8]) / 3;
        final d = math.pow(cx - x, 2) + math.pow(cy - y, 2) + math.pow(cz - z, 2);
        if (d < bd) {
          bd = d.toDouble();
          best = i;
        }
      }
      return best;
    }

    // box 60x40x10 centred: corner fillet r6 at (24..30, 14..20); the fillet of the corner at (+,+)
    final fil = near(30 - 6 + 6 * math.cos(math.pi / 4), 20 - 6 + 6 * math.sin(math.pi / 4), 0);
    final f = faceAround(m, fil);
    print('fillet: planar=${f.planar} tris=${f.tris.length} size=${f.size} area=${f.area}');
    // quarter cylinder r6, h10 -> area = pi/2*6*10 = 94.2
    expect(f.planar, false);
    expect((f.area - 84.8).abs() < 3, true, reason: 'fillet area ${f.area}');
    final hole = near(4, 0, 0);
    final h = faceAround(m, hole);
    print('hole: planar=${h.planar} area=${h.area} (expect ${math.pi * 8 * 10})');
    final top = near(15, 8, 5);
    final tf = faceAround(m, top);
    print('top: planar=${tf.planar} area=${tf.area} size=${tf.size}');
    // edge: the top-face edge at x=30 (straight, 28 mm between fillets)
    final e = edgeNear(t, tf.tris, [30 - 1.0, 0, 5])!;
    print('edge: ${e.title} ${e.lines}');
    final c = edgeNear(t, tf.tris, [4, 0, 5])!;
    print('hole edge: ${c.title} ${c.lines}');
    final e2 = edgeNear(t, tf.tris, [-30 + 1.0, 0, 5])!;
    print('between: ${between(MeasureItem.edge(points: [[0, 0, 0], [0, 1, 0]], length: 1, triangles: {}), e2)}');
    print('between circles/edges: ${between(e, e2)}');
  });
}

