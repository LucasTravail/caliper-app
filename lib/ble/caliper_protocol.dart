import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Constants of the Caliper BLE protocol. Single source of truth: docs/BLE_PROTOCOL.md.
class CaliperProtocol {
  static const String deviceName = 'Caliper';

  static final Guid service = Guid('7f3b0001-9c2e-4a52-8f1e-5b1c0a7d11e0');
  static final Guid measure = Guid('7f3b0002-9c2e-4a52-8f1e-5b1c0a7d11e0');
  static final Guid command = Guid('7f3b0003-9c2e-4a52-8f1e-5b1c0a7d11e0');
}

/// Opcodes of the Command characteristic (byte 0 of a write).
class CaliperCommand {
  static const int zero = 1; // zero the measurement
  static const int toggleUnit = 2; // mm <-> inch
  static const int beep = 3;
  // 0x10 and up: reserved for the planned guided-measurement messages.
}
