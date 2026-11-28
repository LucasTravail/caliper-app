import 'package:caliper_app/models/measurement.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses a Measure payload (little-endian)', () {
    // 1234 (0x04D2) = 12.34 mm, flags = 2 (charging), battery 87, seq 258 (0x0102)
    final m =
        Measurement.tryParse([0xD2, 0x04, 0x00, 0x00, 0x02, 87, 0x02, 0x01])!;
    expect(m.mm100, 1234);
    expect(m.inch, false);
    expect(m.charging, true);
    expect(m.battery, 87);
    expect(m.seq, 258);
    expect(m.text, '12.34');
  });

  test('negative values and inches', () {
    // -2540 = -25.4 mm = -1.000 in, flags = 1 (inch)
    final m =
        Measurement.tryParse([0x14, 0xF6, 0xFF, 0xFF, 0x01, 100, 0x00, 0x00])!;
    expect(m.mm100, -2540);
    expect(m.inch, true);
    expect(m.text, '-1.000');
    expect(m.unit, 'in');
  });

  test('rejects a short payload', () {
    expect(Measurement.tryParse([1, 2, 3]), isNull);
  });
}
