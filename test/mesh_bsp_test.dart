import 'dart:typed_data';

import 'package:caliper_app/models/mesh_bsp.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('far to near even where the depth of the centres is wrong', () {
    // a big floor at z = 0, and a small wall standing up at x = 9 facing -x. Seen from -x and above, the wall is in front of
    // the far part of the floor, but the centre of the floor triangle is nearer to the viewer than the centre of the wall.
    final tris = Float32List.fromList([
      // floor, facing up
      0, -50, 0, 100, 0, 0, 0, 50, 0,
      // wall, facing -x
      9, 0, 0, 9, 1, 0, 9, 0, 1,
    ]);
    final b = buildBsp(tris);
    // the viewer is towards -x and +z: the wall must be drawn after the floor
    final o = b.order(-0.7, 0, 0.7);
    expect(o.length, b.count);
    final wall = o.lastIndexWhere((t) => b.tris[t * 9] == 9 && b.tris[t * 9 + 3] == 9 && b.tris[t * 9 + 6] == 9);
    // the part of the floor behind the wall (x >= 9, cut along the plane of the wall) comes before it
    bool behind(int t) => b.origin[t] == 0 && [0, 3, 6].every((q) => b.tris[t * 9 + q] >= 9 - 1e-6);
    // (if the floor was not cut, all of it comes first)
    if (b.count == 2) {
      expect(o.indexWhere((t) => b.origin[t] == 0), lessThan(wall));
    } else {
      expect(o.where(behind), isNotEmpty);
      expect(o.lastIndexWhere(behind), lessThan(wall));
    }
    // and every piece comes from one of the two triangles given
    expect(b.origin.toSet(), {0, 1});
  });
}
