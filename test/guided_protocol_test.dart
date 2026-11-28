import 'package:caliper_app/ble/caliper_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('encodes a measure request', () {
    // 0x10, flags = zero first, step 1 of 3, label "d"
    expect(CaliperProtocol.encodeRequest(label: 'd', step: 1, total: 3),
        [0x10, 1, 1, 3, 0x64]);
    expect(
        CaliperProtocol.encodeRequest(
            label: 'DD', step: 2, total: 3, zeroFirst: false),
        [0x10, 0, 2, 3, 0x44, 0x44]);
  });

  test('label is cut to 3 bytes and made ASCII', () {
    expect(
        CaliperProtocol.encodeRequest(label: 'ABCDE', step: 1, total: 1).length,
        4 + 3);
    expect(
        CaliperProtocol.encodeContext('Alésage')[3], 0x3F); // 'e acute' -> '?'
  });

  test('encodes the context title (max 16 bytes)', () {
    final b = CaliperProtocol.encodeContext('Roulement a billes et plus');
    expect(b.first, 0x12);
    expect(b.length, 1 + 16);
  });

  test('parses a zero-done event', () {
    final e = CaptureEvent.tryParse([0, 0, 0, 0, 0, 1, 0x64])!;
    expect(e.kind, CaptureKind.zeroDone);
    expect(e.label, 'd');
  });

  test('parses a captured value (little-endian, negative ok)', () {
    final e = CaptureEvent.tryParse(
        [1, 0xD2, 0x07, 0, 0, 1, 0x44])!; // 2002 = 20.02 mm, label "D"
    expect(e.kind, CaptureKind.captured);
    expect(e.mm100, 2002);
    expect(e.mm, closeTo(20.02, 1e-9));
    expect(e.label, 'D');
    expect(CaptureEvent.tryParse([1, 0x2E, 0xFC, 0xFF, 0xFF, 0])!.mm100, -978);
  });

  test('rejects bad payloads', () {
    expect(CaptureEvent.tryParse([1, 2, 3]), isNull);
    expect(CaptureEvent.tryParse([9, 0, 0, 0, 0, 0]), isNull);
    expect(CaptureEvent.tryParse([1, 0, 0, 0, 0, 3, 0x41]),
        isNull); // label shorter than announced
  });
}
