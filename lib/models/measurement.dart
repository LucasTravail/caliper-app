import 'dart:typed_data';

/// One "Measure" notification of the Caliper service (see docs/BLE_PROTOCOL.md).
///
/// 8 bytes, little-endian: int32 position in 1/100 mm, uint8 flags (bit0 = inch,
/// bit1 = charging), uint8 battery %, uint16 sequence number.
class Measurement {
  const Measurement({
    required this.mm100,
    required this.inch,
    required this.charging,
    required this.battery,
    required this.seq,
  });

  final int mm100;
  final bool inch;
  final bool charging;
  final int battery;
  final int seq;

  double get mm => mm100 / 100.0;
  double get inches => mm100 / 2540.0;

  /// The value as the caliper shows it: 2 decimals in mm, 3 in inches.
  String get text => inch ? inches.toStringAsFixed(3) : mm.toStringAsFixed(2);
  String get unit => inch ? 'in' : 'mm';

  /// Returns null if [bytes] is not a complete Measure payload.
  static Measurement? tryParse(List<int> bytes) {
    if (bytes.length < 8) return null;
    final d = ByteData.sublistView(Uint8List.fromList(bytes));
    final flags = d.getUint8(4);
    return Measurement(
      mm100: d.getInt32(0, Endian.little),
      inch: (flags & 1) != 0,
      charging: (flags & 2) != 0,
      battery: d.getUint8(5),
      seq: d.getUint16(6, Endian.little),
    );
  }

  Measurement copyWith({int? mm100, bool? inch, int? seq}) => Measurement(
        mm100: mm100 ?? this.mm100,
        inch: inch ?? this.inch,
        charging: charging,
        battery: battery,
        seq: seq ?? this.seq,
      );
}
