import 'dart:math' as math;
import 'dart:typed_data';

import 'package:caliper_app/models/gear.dart';
import 'package:flutter_test/flutter_test.dart';

const _spur = GearSpec(z: 20, mn: 2, faceWidth: 15, bore: 10);
const _helical = GearSpec(z: 20, mn: 2, beta: 15, faceWidth: 20, bore: 12);

/// True if the triangles form a closed, consistently oriented surface: each directed edge appears once, and so does its
/// reverse (so every edge is shared by exactly two triangles, walked in opposite directions).
bool _isClosedSurface(GearMesh m) {
  String key(int i) {
    final v = m.tris;
    String r(double x) => (x * 1e4).round().toString();
    return '${r(v[i])},${r(v[i + 1])},${r(v[i + 2])}';
  }

  final directed = <String, int>{};
  for (var t = 0; t < m.count; t++) {
    final k = [key(t * 9), key(t * 9 + 3), key(t * 9 + 6)];
    for (var e = 0; e < 3; e++) {
      final a = k[e], b = k[(e + 1) % 3];
      if (a == b) continue; // degenerate triangle
      directed['$a>$b'] = (directed['$a>$b'] ?? 0) + 1;
    }
  }
  for (final e in directed.entries) {
    if (e.value != 1) return false;
    final parts = e.key.split('>');
    if (directed['${parts[1]}>${parts[0]}'] != 1) return false;
  }
  return true;
}

void main() {
  group('tooth geometry', () {
    test('diameters follow the module', () {
      expect(_spur.pitchDia, 40);
      expect(_spur.tipDia, 44);
      expect(_spur.rootDia, 35);
      expect(_helical.mt, closeTo(2 / math.cos(15 * math.pi / 180), 1e-9));
      expect(_helical.tipDia,
          closeTo(2 * (20 / math.cos(15 * math.pi / 180) + 2), 1e-9));
    });

    test('the outline stays between the root and the tip circles', () {
      for (final g in [_spur, _helical]) {
        final r =
            gearOutline(g).map((p) => math.sqrt(p.dx * p.dx + p.dy * p.dy));
        expect(r.reduce(math.max), closeTo(g.tipDia / 2, 1e-6));
        expect(r.reduce(math.min), closeTo(g.rootDia / 2, 1e-6));
      }
    });

    test('the outline is counter-clockwise (positive area)', () {
      final p = gearOutline(_spur);
      var a = 0.0;
      for (var i = 0; i < p.length; i++) {
        final q = p[(i + 1) % p.length];
        a += p[i].dx * q.dy - q.dx * p[i].dy;
      }
      expect(a, greaterThan(0));
    });

    test('a helical gear turns over its width, a spur gear does not', () {
      expect(_spur.twist, 0);
      expect(
          _helical.twist,
          closeTo(20 * math.tan(15 * math.pi / 180) / (_helical.pitchDia / 2),
              1e-9));
    });
  });

  group('3D solid', () {
    test('spur gear: closed surface',
        () => expect(_isClosedSurface(buildGearMesh(_spur)), isTrue));
    test('helical gear: closed surface',
        () => expect(_isClosedSurface(buildGearMesh(_helical)), isTrue));
    test('odd number of teeth', () {
      expect(
          _isClosedSurface(buildGearMesh(
              const GearSpec(z: 17, mn: 1.5, faceWidth: 8, bore: 6))),
          isTrue);
    });
    test('with a hub', () {
      const g = GearSpec(
          z: 24,
          mn: 2,
          beta: 20,
          faceWidth: 12,
          bore: 10,
          hubDia: 24,
          hubLen: 14);
      expect(g.hasHub, isTrue);
      expect(g.height, 26);
      expect(_isClosedSurface(buildGearMesh(g)), isTrue);
    });
    test('with a keyway in the bore: closed surface, notch of the right size',
        () {
      const g = GearSpec(
          z: 20, mn: 2, faceWidth: 15, bore: 12, keyWidth: 4, keyTotal: 13.8);
      expect(g.hasKey, isTrue);
      expect(_isClosedSurface(buildGearMesh(g)), isTrue);
      final ring = gearBoreRing(g);
      final far = ring.map((p) => p.dx).reduce(math.max);
      expect(
          far,
          closeTo(13.8 - 6,
              1e-9)); // bottom of the keyway: d + t2 from the opposite wall
      expect(ring.map((p) => p.dy.abs()).reduce(math.max), closeTo(6, 1e-3));
    });

    test('with a hub and a keyway through both', () {
      const g = GearSpec(
          z: 24,
          mn: 2,
          beta: 20,
          faceWidth: 12,
          bore: 10,
          hubDia: 24,
          hubLen: 14,
          keyWidth: 3,
          keyTotal: 11.4);
      expect(_isClosedSurface(buildGearMesh(g)), isTrue);
    });

    test('an impossible keyway is refused, not drawn', () {
      const wide = GearSpec(
          z: 20, mn: 2, faceWidth: 15, bore: 10, keyWidth: 11, keyTotal: 12);
      expect(wide.hasKey, isFalse);
      expect(wide.problems(), isNotEmpty);
      const shallow = GearSpec(
          z: 20, mn: 2, faceWidth: 15, bore: 10, keyWidth: 4, keyTotal: 10);
      expect(shallow.hasKey, isFalse);
    });

    test('without a bore', () {
      expect(
          _isClosedSurface(buildGearMesh(
              const GearSpec(z: 20, mn: 2, faceWidth: 10, bore: 0))),
          isTrue);
    });
    test('the solid has the right size', () {
      final v = buildGearMesh(_spur).tris;
      var maxR = 0.0, maxZ = 0.0;
      for (var i = 0; i < v.length; i += 3) {
        maxR = math.max(maxR, math.sqrt(v[i] * v[i] + v[i + 1] * v[i + 1]));
        maxZ = math.max(maxZ, v[i + 2]);
      }
      expect(maxR, closeTo(22, 1e-3));
      expect(maxZ, closeTo(15, 1e-6));
    });
  });

  test('binary STL: 84 bytes of header + 50 per triangle', () {
    final m = buildGearMesh(_spur, steps: 4);
    final stl = writeBinaryStl(m);
    expect(stl.length, 84 + 50 * m.count);
    expect(stl.buffer.asByteData().getUint32(80, Endian.little), m.count);
  });

  group('module from the measures', () {
    test('spur gear: z=20, tip 44 -> module 2', () {
      final c = gearCandidates(z: 20, tipDia: 44.05, helical: false);
      expect(c.first.mn, 2);
      expect(c.first.beta, 0);
    });

    test(
        'with the root diameter the module comes from the tooth height, whatever the helix angle',
        () {
      const g = _helical; // mn 2, beta 15
      final c = gearCandidates(
          z: 20,
          tipDia: g.tipDia + 0.04,
          rootDia: g.rootDia - 0.05,
          helical: true);
      expect(c.first.mn, 2);
      expect(c.first.beta, closeTo(15, 0.5));
      expect(c.first.typicalBeta, 15);
      expect(c.first.betaUsed, 15);
    });

    test(
        'without the root diameter: each module comes with the helix angle it would need',
        () {
      final c = gearCandidates(z: 20, tipDia: _helical.tipDia, helical: true);
      final m2 = c.firstWhere((e) => e.mn == 2);
      expect(m2.beta, closeTo(15, 0.1));
      expect(m2.typicalBeta, 15);
      expect(
          c.first.typicalBeta, isNotNull); // standard angles are listed first
    });

    test('known helix angle: only the module is searched', () {
      final c = gearCandidates(
          z: 20, tipDia: _helical.tipDia, helical: true, betaKnown: 15);
      expect(c.first.mn, 2);
      expect(c.every((e) => e.beta == 15), isTrue);
    });

    test('an odd number of teeth reads a little short across tip and gap', () {
      expect(oddToothCorrection(20), 1);
      expect(oddToothCorrection(21), greaterThan(1));
      // true tip diameter 44.0 mm, z = 21: reading = 44 * cos(pi/42)
      final reading = 44 * math.cos(math.pi / 42);
      expect(reading * oddToothCorrection(21), closeTo(44, 1e-9));
    });
  });

  group('what to measure', () {
    test('even teeth: tip, root, bore, width', () {
      final m = gearMeasures(z: 20, hub: false);
      expect(m.map((e) => e.dim),
          [GearDim.tip, GearDim.root, GearDim.bore, GearDim.face]);
      expect(m.map((e) => e.letter).join(), 'ABCD');
    });

    test('a keyway adds its width and the "d + t2" measure', () {
      final m = gearMeasures(z: 20, hub: false, key: true);
      expect(m.map((e) => e.dim), [
        GearDim.tip,
        GearDim.root,
        GearDim.bore,
        GearDim.face,
        GearDim.keyWidth,
        GearDim.keyTotal
      ]);
      expect(m.last.how, contains('EN FACE'));
    });

    test('odd teeth have no root measure; a hub adds two', () {
      final m = gearMeasures(z: 21, hub: true);
      expect(m.map((e) => e.dim), [
        GearDim.tip,
        GearDim.bore,
        GearDim.face,
        GearDim.hubDia,
        GearDim.hubLen
      ]);
    });
  });
}
