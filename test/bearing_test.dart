import 'package:caliper_app/models/bearing.dart';
import 'package:flutter_test/flutter_test.dart';

const _all = [
  Bearing(ref: '6204', series: '62xx', bore: 20, outer: 47, width: 14),
  Bearing(ref: '6004', series: '60xx', bore: 20, outer: 42, width: 12),
  Bearing(ref: '6304', series: '63xx', bore: 20, outer: 52, width: 15),
];

void main() {
  test('three measures give the right reference', () {
    final r = findBearings(_all, bore: 20.02, outer: 46.95, width: 14.05);
    expect(r.first.bearing.ref, '6204');
    expect(r.length, 1);
  });

  test('a single measure keeps every compatible bearing', () {
    expect(findBearings(_all, bore: 20.0).length, 3);
  });

  test('best match first, out-of-tolerance excluded', () {
    final r = findBearings(_all, bore: 20, outer: 42.2);
    expect(r.map((m) => m.bearing.ref), ['6004']);
  });

  test('no measure gives nothing', () {
    expect(findBearings(_all), isEmpty);
  });
}
