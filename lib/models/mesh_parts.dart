import 'dart:typed_data';

import 'gear.dart' show GearMesh;

/// The separate pieces of a mesh (an STL of several solids): triangles that share a corner belong to the same piece.
/// [of] gives the piece of each triangle; pieces are numbered from the biggest (most triangles) to the smallest.
class MeshParts {
  MeshParts._(this.of, this.count);

  final Uint16List of;
  final int count;

  static final _cache = Expando<MeshParts>();

  static MeshParts split(GearMesh m) => _cache[m] ??= _split(m);

  static MeshParts _split(GearMesh m) {
    final n = m.count;
    final v = m.tris;
    // one id per distinct corner position (rounded to 1/1000 mm)
    final ids = <(int, int, int), int>{};
    final corner = Int32List(n * 3);
    for (var i = 0; i < n * 3; i++) {
      final k = (
        (v[i * 3] * 1000).round(),
        (v[i * 3 + 1] * 1000).round(),
        (v[i * 3 + 2] * 1000).round()
      );
      corner[i] = ids.putIfAbsent(k, () => ids.length);
    }
    final parent = Int32List(ids.length);
    for (var i = 0; i < parent.length; i++) {
      parent[i] = i;
    }
    int find(int a) {
      while (parent[a] != a) {
        parent[a] = parent[parent[a]];
        a = parent[a];
      }
      return a;
    }

    for (var t = 0; t < n; t++) {
      final a = find(corner[t * 3]);
      for (var q = 1; q < 3; q++) {
        final b = find(corner[t * 3 + q]);
        if (a != b) parent[b] = a;
      }
    }
    final root = Int32List(n);
    final size = <int, int>{};
    for (var t = 0; t < n; t++) {
      root[t] = find(corner[t * 3]);
      size[root[t]] = (size[root[t]] ?? 0) + 1;
    }
    final order = size.keys.toList()
      ..sort((a, b) => size[b]!.compareTo(size[a]!));
    final rank = {for (var i = 0; i < order.length; i++) order[i]: i};
    final of = Uint16List(n);
    for (var t = 0; t < n; t++) {
      of[t] = rank[root[t]]!.clamp(0, 65535);
    }
    return MeshParts._(of, order.length);
  }
}
