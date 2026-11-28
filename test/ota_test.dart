import 'dart:async';
import 'dart:typed_data';

import 'package:caliper_app/ble/ota.dart';
import 'package:flutter_test/flutter_test.dart';

/// A caliper that follows docs/MESSAGE_POUR_FIRMWARE_OTA.md, with a few ways to misbehave.
class FakeCaliper implements OtaLink {
  FakeCaliper(
      {this.chunk = 100,
      this.window = 4,
      this.dropSeq = -1,
      this.refuseWith = 0,
      this.corrupt = false,
      this.silent = false});

  final int chunk, window;
  final int dropSeq; // this chunk is lost once
  final int refuseWith; // BEGIN refused with this error code
  final bool corrupt; // the stored image differs: END fails with 5
  final bool silent; // never answers
  bool _dropped = false;
  final _notes = StreamController<List<int>>.broadcast();
  int size = 0, crc = 0, expected = 0, sinceAck = 0, chunks = 0;
  bool nakSent = false, ended = false, aborted = false;
  final List<int> received = [];
  final List<int> log = [];

  @override
  int get chunkPayload => chunk;
  @override
  Stream<List<int>> get notifications => _notes.stream;

  void _say(List<int> b) {
    if (silent) return;
    scheduleMicrotask(() => _notes.add(b));
  }

  @override
  Future<void> writeControl(List<int> b) async {
    log.add(b[0]);
    final d = ByteData.sublistView(Uint8List.fromList(b));
    switch (b[0]) {
      case OtaOp.begin:
        if (refuseWith != 0) return _say([OtaOp.failed, refuseWith]);
        size = d.getUint32(1, Endian.little);
        crc = d.getUint32(5, Endian.little);
        expect(d.getUint16(9, Endian.little), chunk);
        chunks = (size + chunk - 1) ~/ chunk;
        _say([OtaOp.ready, 0, window]);
      case OtaOp.end:
        ended = true;
        final ok = !corrupt && received.length == size && crc32(received) == crc;
        _say(ok ? [OtaOp.finished, 0] : [OtaOp.failed, 5]);
      case OtaOp.abort:
        aborted = true;
        _say([OtaOp.aborted]);
    }
  }

  @override
  Future<void> writeData(List<int> b) async {
    final seq = b[0] | (b[1] << 8);
    if (seq == dropSeq && !_dropped) {
      _dropped = true;
      return;
    }
    if (seq != expected) {
      if (!nakSent) {
        nakSent = true;
        sinceAck = 0; // the window starts again after a NAK
        _say([OtaOp.nak, expected & 0xFF, expected >> 8]);
      }
      return;
    }
    nakSent = false;
    received.addAll(b.sublist(2));
    expected++;
    sinceAck++;
    if (sinceAck >= window || expected == chunks) {
      sinceAck = 0;
      _say([OtaOp.ack, expected & 0xFF, expected >> 8]);
    }
  }
}

Uint8List _image(int n) {
  final b = Uint8List(n);
  for (var i = 0; i < n; i++) {
    b[i] = (i * 7 + 3) & 0xFF;
  }
  b[0] = 0xE9; // an ESP32 image starts with 0xE9
  return b;
}

void main() {
  test('crc32 matches the known value', () {
    // "123456789" -> 0xCBF43926
    expect(crc32('123456789'.codeUnits), 0xCBF43926);
  });

  test('the file is checked before anything is sent', () {
    expect(checkImage(Uint8List(100)), isNotNull);
    expect(checkImage(Uint8List(70000)), contains('pas un firmware'));
    expect(checkImage(_image(70000)), isNull);
    expect(checkImage(_image(7 * 1024 * 1024)), contains('trop gros'));
  });

  test('a whole image goes through and arrives intact', () async {
    final dev = FakeCaliper();
    final img = _image(100 * 1024 + 37); // not a multiple of the chunk size
    final steps = <String>[];
    var last = 0.0;
    await FirmwareUpdater(dev).run(img, (p) {
      if (steps.isEmpty || steps.last != p.phase) steps.add(p.phase);
      expect(p.fraction, greaterThanOrEqualTo(last - 1e-9));
      last = p.fraction;
    });
    expect(dev.received, img);
    expect(dev.ended, isTrue);
    expect(steps, ['Preparation', 'Envoi', 'Verification', 'Redemarrage']);
  });

  test('a lost chunk is sent again from where the caliper asks', () async {
    final dev = FakeCaliper(dropSeq: 10);
    final img = _image(80 * 1024);
    await FirmwareUpdater(dev).run(img, (_) {});
    expect(dev.received, img);
  });

  test('a refusal is reported in words, nothing else is sent', () async {
    final dev = FakeCaliper(refuseWith: 3);
    await expectLater(
        FirmwareUpdater(dev).run(_image(70000), (_) {}),
        throwsA(isA<OtaException>()
            .having((e) => e.message, 'message', contains('Batterie'))));
    expect(dev.received, isEmpty);
  });

  test('a bad checksum at the end fails and aborts', () async {
    final dev = FakeCaliper(corrupt: true);
    await expectLater(
        FirmwareUpdater(dev).run(_image(70000), (_) {}),
        throwsA(isA<OtaException>()
            .having((e) => e.message, 'message', contains('somme'))));
    expect(dev.aborted, isTrue);
  });

  test('a caliper that stops answering ends the update', () async {
    final dev = FakeCaliper(silent: true);
    await expectLater(
        FirmwareUpdater(dev, ackTimeout: const Duration(milliseconds: 100))
            .run(_image(70000), (_) {}),
        throwsA(isA<OtaException>()
            .having((e) => e.message, 'message', contains('repond'))));
  });
}
