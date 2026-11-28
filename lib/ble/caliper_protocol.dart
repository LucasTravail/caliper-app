import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Constants of the Caliper BLE protocol. Single source of truth: docs/BLE_PROTOCOL.md.
class CaliperProtocol {
  static const String deviceName = 'Caliper';

  static final Guid service = Guid('7f3b0001-9c2e-4a52-8f1e-5b1c0a7d11e0');
  static final Guid measure = Guid('7f3b0002-9c2e-4a52-8f1e-5b1c0a7d11e0');
  static final Guid command = Guid('7f3b0003-9c2e-4a52-8f1e-5b1c0a7d11e0');

  /// Standard Device Information service (0x180A): name, model and version of the firmware, if the firmware has it.
  static final Guid deviceInfoService = Guid('180A');
  static final Guid manufacturerName = Guid('2A29');
  static final Guid modelNumber = Guid('2A24');
  static final Guid hardwareRevision = Guid('2A27');
  static final Guid firmwareRevision = Guid('2A26');

  /// Firmware update (proposal v3): control (write + notify) and data (write without response). See lib/ble/ota.dart.
  static final Guid otaControl = Guid('7f3b0005-9c2e-4a52-8f1e-5b1c0a7d11e0');
  static final Guid otaData = Guid('7f3b0006-9c2e-4a52-8f1e-5b1c0a7d11e0');

  /// Guided-measurement events (proposal v2, see docs/PROTOCOL_CHANGES.md: absent on older firmware).
  static final Guid capture = Guid('7f3b0004-9c2e-4a52-8f1e-5b1c0a7d11e0');

  /// `0x12 <title>`: context title shown on the guided screens (empty = clear).
  static List<int> encodeContext(String title) =>
      [CaliperCommand.context, ..._ascii(title, 16)];

  /// `0x10 <flags> <step> <total> <label>`: ask the user to measure dimension [label] (1..3 ASCII chars).
  static List<int> encodeRequest(
          {required String label,
          required int step,
          required int total,
          bool zeroFirst = true}) =>
      [
        CaliperCommand.request,
        zeroFirst ? 1 : 0,
        step & 0xFF,
        total & 0xFF,
        ..._ascii(label, 3)
      ];

  static List<int> _ascii(String s, int max) {
    final clean = s.runes
        .map((r) => r < 32 || r > 126 ? 0x3F : r)
        .take(max)
        .toList(); // non-ASCII -> '?'
    return clean;
  }
}

/// Opcodes of the Command characteristic (byte 0 of a write).
class CaliperCommand {
  static const int zero = 1; // zero the measurement
  static const int toggleUnit = 2; // mm <-> inch
  static const int beep = 3;
  static const int request =
      0x10; // guided measurement: measure dimension <label>
  static const int cancel = 0x11; // guided measurement: cancel / end of session
  static const int context =
      0x12; // guided measurement: title shown on the caliper
}

enum CaptureKind { zeroDone, captured, cancelled }

/// One notification of the Capture characteristic: `uint8 kind, int32 value (1/100 mm), uint8 label_len, label`.
class CaptureEvent {
  const CaptureEvent(this.kind, this.mm100, this.label);

  final CaptureKind kind;
  final int mm100;
  final String label;

  double get mm => mm100 / 100.0;

  static CaptureEvent? tryParse(List<int> bytes) {
    if (bytes.length < 6 || bytes[0] > 2) return null;
    final labelLen = bytes[5];
    if (bytes.length < 6 + labelLen) return null;
    final d = ByteData.sublistView(Uint8List.fromList(bytes));
    return CaptureEvent(
      CaptureKind.values[bytes[0]],
      d.getInt32(1, Endian.little),
      ascii.decode(bytes.sublist(6, 6 + labelLen), allowInvalid: true),
    );
  }
}
