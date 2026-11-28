import 'dart:math' as math;

import 'package:caliper_app/models/gear.dart';
import 'package:flutter_test/flutter_test.dart';

// 40 teeth, module 2, bore 10, hub 24 x 14: two M5 set screws (4.2 mm drill) in the hub, half way along it
const _base =
    GearSpec(z: 40, mn: 2, faceWidth: 10, bore: 10, hubDia: 24, hubLen: 14);
const _two = GearSpec(
    z: 40,
    mn: 2,
    faceWidth: 10,
    bore: 10,
    hubDia: 24,
    hubLen: 14,
    screwCount: 2,
    screwDia: 4.2);
bool _closed(GearMesh m) {
  String key(int i) {
    String r(double x) => (x * 1e3).round().toString();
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
  test('set screws need a hub, long enough, and must fit', () {
    expect(_two.hasScrews, isTrue);
    expect(_base.hasScrews, isFalse);
    expect(_two.screwAngles.length, 2);
    // no hub: nothing to drill into
    const noHub = GearSpec(
        z: 40, mn: 2, faceWidth: 10, bore: 10, screwCount: 2, screwDia: 4.2);
    expect(noHub.hasScrews, isFalse);
    expect(noHub.wantsScrews, isTrue);
    expect(noHub.problems(), isEmpty);
    // hub too short for the hole
    const short = GearSpec(
        z: 40,
        mn: 2,
        faceWidth: 10,
        bore: 10,
        hubDia: 24,
        hubLen: 4,
        screwCount: 1,
        screwDia: 4.2);
    expect(short.problems(), isNotEmpty);
    expect(_two.problems(), isEmpty);
  });

  test('saved and restored', () {
    final back = GearSpec.fromJson(_two.toJson());
    expect(back.screwCount, 2);
    expect(back.screwDia, 4.2);
    expect(GearSpec.fromJson(_base.toJson()).screwCount, isNull);
  });

  test('the 3D gear stays a closed solid, minus the volume of the holes', () {
    final plain = buildGearMesh(_base, steps: 4);
    final holed = buildGearMesh(_two, steps: 4);
    expect(_closed(holed), isTrue);
    final lost = _volume(plain) - _volume(holed);
    const hole = 3.141592653589793 * 2.1 * 2.1 * 7; // wall 7 mm thick
    expect(lost, closeTo(2 * hole, 2 * hole * 0.12));
  });

  test('one to four holes, with a keyway too', () {
    for (final n in [1, 2, 3, 4]) {
      final g = GearSpec(
          z: 40,
          mn: 2,
          beta: 15,
          faceWidth: 12,
          bore: 10,
          hubDia: 24,
          hubLen: 10,
          keyWidth: 3,
          keyTotal: 11.4,
          screwCount: n,
          screwDia: 3.3);
      expect(g.hasHub && g.hasKey && g.hasScrews, isTrue, reason: '$n holes');
      expect(_closed(buildGearMesh(g, steps: 4)), isTrue, reason: '$n holes');
    }
  });

  test('two screws are 90 degrees apart, never face to face', () {
    final a = _two.screwAngles;
    expect(a[1] - a[0], closeTo(1.5707963, 1e-6));
  });

  test('left hand helix twists the other way and stays a closed solid', () {
    const right = GearSpec(z: 24, mn: 2, beta: 20, faceWidth: 20, bore: 10);
    const left = GearSpec(
        z: 24, mn: 2, beta: 20, faceWidth: 20, bore: 10, leftHand: true);
    expect(left.twist, closeTo(-right.twist, 1e-12));
    expect(_closed(buildGearMesh(left, steps: 4)), isTrue);
    expect(GearSpec.fromJson(left.toJson()).leftHand, isTrue);
    expect(GearSpec.fromJson(right.toJson()).leftHand, isFalse);
  });

  group('helix angle from the imprint of the teeth', () {
    // the shift a gear leaves on paper: face x tan(beta) x tip radius / pitch radius
    double shiftOf(GearSpec g) =>
        g.faceWidth * math.tan(g.beta * math.pi / 180) * g.tipDia / g.pitchDia;

    test('recovers the angle from the shift, within a quarter degree', () {
      for (final beta in [10.0, 15.0, 20.0, 30.0, 45.0]) {
        final g = GearSpec(z: 25, mn: 2, beta: beta, faceWidth: 20, bore: 10);
        final back = helixAngleFromShift(
            shift: shiftOf(g), faceWidth: g.faceWidth, z: g.z);
        expect(back, closeTo(beta, 0.25), reason: '$beta');
      }
    });

    test('a reading a bit off snaps to the standard angle, a far one does not',
        () {
      expect(snapHelixAngle(14.6), 15);
      expect(snapHelixAngle(19.4), 20);
      expect(snapHelixAngle(22.5), 22.5);
    });

    test('the shift is one more measure, only when asked', () {
      final plain = gearMeasures(z: 25, hub: false);
      final withShift = gearMeasures(z: 25, hub: false, shift: true);
      expect(withShift.length, plain.length + 1);
      expect(withShift.any((m) => m.dim == GearDim.shift), isTrue);
      expect(plain.any((m) => m.dim == GearDim.shift), isFalse);
    });
  });
}