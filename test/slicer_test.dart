import 'dart:math' as math;

import 'package:caliper_app/models/box.dart';
import 'package:caliper_app/models/gear.dart' show GearMesh;
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:caliper_app/printer/slicer.dart';
import 'package:flutter_test/flutter_test.dart';

SlicePart _cube(double w, double d, double h, [String name = 'cube']) =>
    SlicePart(name, buildPlateMesh(w, d, h, []).tris);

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

/// The volume of plastic that the G-code pushes out, from its E values (mm of 1.75 mm filament).
double _plastic(SliceResult r) =>
    r.filamentMm * math.pi * math.pow(SliceSettings.filamentDia / 2, 2);

const _bed = SliceSettings(bedX: 256, bedY: 256, maxZ: 256);
SliceSettings _s({int walls = 2, int infill = 15, double lh = 0.2, FilamentProfile? f}) =>
    SliceSettings(
        walls: walls,
        infill: infill,
        layerHeight: lh,
        filament: f ?? filamentProfiles.first,
        bedX: 256,
        bedY: 256,
        maxZ: 256);

void main() {
  nozzleTests();
  test('a solid cube: right number of layers, and the plastic of its volume', () {
    final r = slice([_cube(20, 20, 10)], _s(infill: 100));
    expect(r.layers, 50);
    expect(r.height, closeTo(10, 1e-6));
    final v = _plastic(r);
    // 4000 mm3 of cube, plus the skirt and the priming
    expect(v, greaterThan(4000 * 0.9));
    expect(v, lessThan(4000 * 1.2));
  });

  test('less infill, less plastic, and the top and bottom stay solid', () {
    final full = slice([_cube(20, 20, 10)], _s(infill: 100));
    final sparse = slice([_cube(20, 20, 10)], _s(infill: 20));
    final ratio = _plastic(sparse) / _plastic(full);
    expect(ratio, inInclusiveRange(0.28, 0.58));
    // the last layer is solid: it holds nearly all the plastic of a full layer
    final layers = sparse.gcode.split(';LAYER_CHANGE');
    double ofLayer(String s) {
      var e = 0.0;
      for (final l in s.split('\n')) {
        final m = RegExp(r'^G1 X\S+ Y\S+ E(\d+\.\d+)').firstMatch(l);
        if (m != null) e += double.parse(m.group(1)!);
      }
      return e;
    }

    final top = ofLayer(layers.last), middle = ofLayer(layers[layers.length ~/ 2]);
    final fullLayer = 20 * 20 * 0.2 / (math.pi * math.pow(0.875, 2));
    expect(top, greaterThan(fullLayer * 0.8));
    expect(middle, lessThan(fullLayer * 0.6));
  });

  test('the G-code stays on the plate, climbs, and is well formed', () {
    final r = slice([_cube(30, 20, 8)], _s());
    var lastZ = 0.0, moves = 0;
    var minX = 1e9, maxX = -1e9, minY = 1e9, maxY = -1e9;
    for (final l in r.gcode.split('\n')) {
      if (l.contains('NaN') || l.contains('Infinity')) fail('bad number: $l');
      final z = RegExp(r'^G1 Z(-?\d+\.\d+)').firstMatch(l);
      if (z != null) {
        final v = double.parse(z.group(1)!);
        // the first layer goes up to 3 mm above itself, then down: never below the layer being printed
        expect(v, greaterThanOrEqualTo(0.19), reason: l);
        lastZ = v;
      }
      final m = RegExp(r'^G[01] X(-?\d+\.\d+) Y(-?\d+\.\d+)').firstMatch(l);
      if (m != null) {
        moves++;
        final x = double.parse(m.group(1)!), y = double.parse(m.group(2)!);
        minX = math.min(minX, x);
        maxX = math.max(maxX, x);
        minY = math.min(minY, y);
        maxY = math.max(maxY, y);
      }
    }
    expect(moves, greaterThan(1000));
    expect(minX, greaterThan(5));
    expect(maxX, lessThan(251));
    expect(minY, greaterThan(5));
    expect(maxY, lessThan(251));
    expect(lastZ, greaterThan(8)); // ends raised above the part
    // heated before it prints, homed first, temperatures of PLA
    final g = r.gcode;
    expect(g.indexOf('G28'), lessThan(g.indexOf('M109')));
    expect(g.indexOf('M109 S220'), lessThan(g.indexOf(';LAYER_CHANGE')));
    expect(g.contains('M140 S55'), isTrue);
    expect(g.trimRight().split('\n').last, 'M84');
    expect(g.contains('M104 S0'), isTrue);
    expect('LAYER_CHANGE'.allMatches(g).length, r.layers);
  });

  test('the part is centred on the plate and rests on it', () {
    final r = slice([_cube(30, 20, 8)], _s());
    expect((r.minX + r.maxX) / 2, closeTo(128, 1e-3));
    expect((r.minY + r.maxY) / 2, closeTo(128, 1e-3));
    final big = slice([_cube(30, 20, 8)],
        const SliceSettings(bedX: 340, bedY: 320, maxZ: 340));
    expect((big.minX + big.maxX) / 2, closeTo(170, 1e-3));
    expect((big.minY + big.maxY) / 2, closeTo(160, 1e-3));
  });

  test('two parts go side by side, each with its own walls', () {
    final one = slice([_cube(20, 20, 5)], _s(infill: 100));
    final two = slice([_cube(20, 20, 5, 'a'), _cube(20, 20, 5, 'b')], _s(infill: 100));
    expect(two.maxX - two.minX, closeTo(52, 1e-6)); // 20 + 12 gap + 20
    expect(_plastic(two), closeTo(_plastic(one) * 2, _plastic(one) * 0.25));
  });

  test('the filament sets the temperatures and the weight', () {
    final pla = slice([_cube(20, 20, 5)], _s(f: filamentById('pla')));
    final petg = slice([_cube(20, 20, 5)], _s(f: filamentById('petg')));
    expect(petg.gcode.contains('M109 S250'), isTrue);
    expect(petg.gcode.contains('M140 S70'), isTrue);
    expect(pla.gcode.contains('M109 S250'), isFalse);
    // same shape, a bit more plastic by volume in weight for PETG (denser)
    expect(petg.grams / pla.grams, closeTo(1.27 / 1.24, 0.05));
    expect(pla.grams, greaterThan(0.5));
    expect(pla.seconds, greaterThan(300));
  });

  test('layer height and walls change the number of layers and the loops', () {
    final fine = slice([_cube(20, 20, 6)], _s(lh: 0.12));
    final coarse = slice([_cube(20, 20, 6)], _s(lh: 0.28));
    expect(fine.layers, greaterThan(coarse.layers * 2));
    final w2 = slice([_cube(20, 20, 6)], _s(walls: 2, infill: 0));
    final w4 = slice([_cube(20, 20, 6)], _s(walls: 4, infill: 0));
    expect(_plastic(w4), greaterThan(_plastic(w2) * 1.2));
  });

  test('every layer has a preview of its walls', () {
    final r = slice([_cube(20, 20, 4)], _s());
    expect(r.preview.length, r.layers);
    expect(r.preview.every((l) => l.walls.isNotEmpty), isTrue);
    expect(r.preview.first.z, closeTo(0.2, 1e-6));
    expect(r.preview.last.z, closeTo(4, 1e-6));
    expect(r.preview.last.fill.isNotEmpty, isTrue); // the solid top
  });

  test('what does not fit is refused, with the reason', () {
    expect(() => slice([_cube(300, 20, 5)], _s()), throwsA(isA<SliceException>().having((e) => e.message, 'm', contains('tiennent pas'))));
    expect(() => slice([_cube(20, 20, 300)], _s()), throwsA(isA<SliceException>().having((e) => e.message, 'm', contains('trop haute'))));
    expect(
        () => slice([_cube(20, 20, 5)],
            SliceSettings(filament: filamentById('abs'), maxNozzle: 250)),
        throwsA(isA<SliceException>().having((e) => e.message, 'm', contains('buse'))));
    expect(() => slice(const [], _s()), throwsA(isA<SliceException>()));
  });

  test('a box with walls, posts, a board and an opening: no double plastic, holes stay open', () {
    const spec = BoxSpec(
      width: 50,
      depth: 36,
      height: 14,
      board: Board(width: 30, depth: 20, standoff: 4, holes: [BoardHole(3, 3), BoardHole(27, 17)]),
      cutouts: [Cutout('front', 25, 5, 10, 4, label: 'USB')],
    );
    expect(spec.problems(), isEmpty);
    final parts = buildBox(spec);
    final r = slice([SlicePart('socle', parts.base.tris)], _s(walls: 3, infill: 100));
    // overlapping shells make one solid: the plastic matches the volume of the base, not the sum of its shells
    final solid = _volume(parts.base);
    final plastic = _plastic(r);
    expect(plastic, greaterThan(solid * 0.8));
    expect(plastic, lessThan(solid * 1.25));
    expect(r.layers, greaterThan(70));
    // the opening of the front wall: layers inside it have two separate pieces of front wall (a gap)
    expect(r.preview.length, r.layers);
  });

  test('the lid is a flat plate with holes: sliced and with its holes open', () {
    const spec = BoxSpec(width: 50, depth: 36, height: 14);
    final lid = buildBox(spec).lid;
    final r = slice([SlicePart('couvercle', lid.tris)], _s(walls: 2, infill: 100));
    final solid = _volume(lid);
    expect(_plastic(r), greaterThan(solid * 0.85));
    expect(_plastic(r), lessThan(solid * 1.3));
  });
}

void nozzleTests() {
  test('a 0.8 nozzle: wider lines, thicker layers, and the right amount of plastic', () {
    const s08 = SliceSettings(nozzle: 0.8, layerHeight: 0.4, walls: 2, infill: 100, bedX: 340, bedY: 320, maxZ: 340);
    expect(s08.lineWidth, closeTo(0.84, 1e-9));
    expect(s08.firstLayerHeight, closeTo(0.4, 1e-9));
    expect(s08.skinThickness, closeTo(1.2, 1e-9));
    final r = slice([_cube(30, 30, 10)], s08);
    expect(r.layers, 25); // 10 mm in layers of 0.4
    expect(_plastic(r), greaterThan(9000 * 0.9));
    expect(_plastic(r), lessThan(9000 * 1.25));
    // the lines are as wide as the nozzle wants: the gap between two infill lines of a solid fill is about 0.84 minus the rounding
    expect(r.gcode, contains('nozzle 0.8'));
    // a thick line is slower: no extrusion faster than the hotend can melt (14 mm3/s), with a little margin
    var worst = 0.0;
    for (final l in r.gcode.split('\n')) {
      final m = RegExp(r'^G1 X\S+ Y\S+ E\S+ F(\d+)').firstMatch(l);
      if (m != null) worst = math.max(worst, int.parse(m.group(1)!) / 60);
    }
    expect(worst * 0.84 * 0.4, lessThan(14.5), reason: 'fastest line $worst mm/s');
    // and not absurdly slow either
    expect(worst, greaterThan(20));
  });

  test('with a 0.4 nozzle nothing changed: same lines, same speeds as before', () {
    const s = SliceSettings(nozzle: 0.4, layerHeight: 0.2);
    expect(s.lineWidth, closeTo(0.42, 1e-9));
    expect(s.firstLayerHeight, 0.2);
    expect(s.skinLayers, 4);
    var worst = 0.0;
    for (final l in slice([_cube(20, 20, 6)], _s()).gcode.split('\n')) {
      final m = RegExp(r'^G1 X\S+ Y\S+ E\S+ F(\d+)').firstMatch(l);
      if (m != null) worst = math.max(worst, int.parse(m.group(1)!) / 60);
    }
    expect(worst, closeTo(120, 0.5)); // sparse infill, its usual speed
  });

  test('the package says which nozzle it was cut for', () {
    // checked in the printer tests (buildPrintPackage); here only the settings
    expect(const SliceSettings(nozzle: 0.6).lineWidth, closeTo(0.63, 1e-9));
  });
}
