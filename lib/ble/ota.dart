import 'dart:async';
import 'dart:typed_data';

/// Firmware update over Bluetooth (protocol v3, see docs/PROTOCOL_CHANGES.md and docs/MESSAGE_POUR_FIRMWARE_OTA.md).
///
/// Control characteristic (write + notify), commands from the phone:
///   0x20 BEGIN  size u32, crc32 u32, chunk u16   (all little endian)
///   0x21 END    the caliper checks the image and restarts on it
///   0x22 ABORT
/// notifications from the caliper:
///   0x90 <0> <window>        BEGIN accepted: send [window] chunks, then wait for an acknowledgement
///   0x91 <error code>        refused / failed (see [OtaError])
///   0x92 <0>                 END accepted: image valid, the caliper restarts
///   0x93                     aborted
///   0x94 <next u16>          acknowledgement: every chunk before [next] is stored
///   0x95 <expected u16>      a chunk was missed: start again from [expected]
/// Data characteristic (write without response): `seq u16` then up to `chunk` bytes of the image.
class OtaOp {
  static const int begin = 0x20, end = 0x21, abort = 0x22;
  static const int ready = 0x90,
      failed = 0x91,
      finished = 0x92,
      aborted = 0x93,
      ack = 0x94,
      nak = 0x95;
}

/// What the caliper says when it refuses or fails.
class OtaError {
  static String text(int code) => switch (code) {
        1 => 'Le Caliper n\'est pas pret (mise a jour deja en cours ?).',
        2 => 'Le fichier est trop gros pour la memoire du Caliper.',
        3 => 'Batterie trop faible : branchez le Caliper ou chargez-le.',
        4 => 'Le Caliper n\'a pas pu ecrire dans sa memoire.',
        5 =>
          'Le fichier recu est different de celui envoye (somme de controle).',
        6 => 'Ce fichier n\'est pas un firmware valide pour ce Caliper.',
        7 => 'Le Caliper est occupe (mesure guidee en cours ?).',
        8 => 'Le Caliper n\'a plus rien recu : mise a jour abandonnee.',
        _ => 'Erreur du Caliper (code $code).',
      };
}

class OtaException implements Exception {
  OtaException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// CRC-32 (the zlib / Ethernet one), over the whole image.
int crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// The two characteristics, seen from the updater (the real one is made by the BLE client, a fake one by the tests).
abstract class OtaLink {
  /// Bytes of firmware per data write (the Bluetooth packet size minus the headers).
  int get chunkPayload;

  /// Notifications of the control characteristic.
  Stream<List<int>> get notifications;
  Future<void> writeControl(List<int> bytes);
  Future<void> writeData(List<int> bytes);
}

/// How far the update is.
class OtaProgress {
  const OtaProgress(this.sent, this.total, this.phase);
  final int sent, total;
  final String phase;
  double get fraction => total == 0 ? 0 : sent / total;
}

/// Basic checks on a file before sending it: it must look like an ESP32 application image (first byte 0xE9) and fit.
String? checkImage(Uint8List image, {int maxBytes = 6 * 1024 * 1024}) {
  if (image.length < 64 * 1024) {
    return 'Fichier trop petit pour etre un firmware.';
  }
  if (image.length > maxBytes) {
    return 'Fichier trop gros (${(image.length / 1048576).toStringAsFixed(1)} Mo).';
  }
  if (image[0] != 0xE9) {
    return 'Ce n\'est pas un firmware ESP32 (fichier .bin de l\'application attendu).';
  }
  return null;
}

class FirmwareUpdater {
  FirmwareUpdater(this.link,
      {this.ackTimeout = const Duration(seconds: 5),
      this.finishTimeout = const Duration(seconds: 20)});

  final OtaLink link;
  final Duration ackTimeout, finishTimeout;
  bool _cancel = false;

  void cancel() => _cancel = true;

  /// Sends [image]. Completes when the caliper has accepted it and restarts; throws [OtaException] otherwise.
  Future<void> run(
      Uint8List image, void Function(OtaProgress) onProgress) async {
    final problem = checkImage(image);
    if (problem != null) throw OtaException(problem);
    final chunk = link.chunkPayload.clamp(16, 512);
    final total = image.length;
    final queue = StreamController<List<int>>();
    final sub = link.notifications.listen(queue.add);
    final events = StreamIterator<List<int>>(queue.stream);

    // the next notification, whatever it is, within [timeout]
    Future<List<int>> next(Duration timeout, String what) async {
      final ok =
          await events.moveNext().timeout(timeout, onTimeout: () => false);
      if (!ok) throw OtaException('Le Caliper ne repond plus ($what).');
      return events.current;
    }

    Never fail(List<int> n) =>
        throw OtaException(OtaError.text(n.length > 1 ? n[1] : 0));

    try {
      onProgress(OtaProgress(0, total, 'Preparation'));
      final head = ByteData(11)
        ..setUint8(0, OtaOp.begin)
        ..setUint32(1, total, Endian.little)
        ..setUint32(5, crc32(image), Endian.little)
        ..setUint16(9, chunk, Endian.little);
      await link.writeControl(head.buffer.asUint8List());
      var window = 8;
      while (true) {
        final n = await next(ackTimeout, 'debut');
        if (n.isEmpty) continue;
        if (n[0] == OtaOp.ready) {
          if (n.length > 2 && n[2] > 0) window = n[2];
          break;
        }
        if (n[0] == OtaOp.failed) fail(n);
      }

      final chunks = (total + chunk - 1) ~/ chunk;
      if (chunks > 0xFFFF) throw OtaException('Fichier trop gros.');
      var seq = 0; // next chunk to send
      var acked = 0; // chunks the caliper says are stored
      Future<void> sendFrom(int from, int to) async {
        for (var s = from; s < to; s++) {
          if (_cancel) throw OtaException('Annule.');
          final a = s * chunk, b = (a + chunk) > total ? total : a + chunk;
          final msg = Uint8List(2 + b - a)
            ..[0] = s & 0xFF
            ..[1] = (s >> 8) & 0xFF
            ..setRange(2, 2 + b - a, image, a);
          await link.writeData(msg);
        }
      }

      while (acked < chunks) {
        final upTo = (acked + window) > chunks ? chunks : acked + window;
        await sendFrom(seq, upTo);
        seq = upTo;
        // wait for the acknowledgement of this window
        while (true) {
          final n = await next(ackTimeout, 'envoi');
          if (n.isEmpty) continue;
          if (n[0] == OtaOp.failed) fail(n);
          if (n[0] == OtaOp.ack && n.length >= 3) {
            final got = n[1] | (n[2] << 8);
            if (got >= upTo) {
              acked = got;
              break;
            }
            continue; // an older acknowledgement
          }
          if (n[0] == OtaOp.nak && n.length >= 3) {
            // a chunk was lost: start again from the one the caliper expects
            acked = n[1] | (n[2] << 8);
            seq = acked;
            break;
          }
        }
        final done = acked * chunk > total ? total : acked * chunk;
        onProgress(OtaProgress(done, total, 'Envoi'));
      }

      onProgress(OtaProgress(total, total, 'Verification'));
      await link.writeControl([OtaOp.end]);
      while (true) {
        final n = await next(finishTimeout, 'verification');
        if (n.isEmpty) continue;
        if (n[0] == OtaOp.failed) fail(n);
        if (n[0] == OtaOp.finished) break;
      }
      onProgress(OtaProgress(total, total, 'Redemarrage'));
    } catch (e) {
      // best effort: tell the caliper to forget this update
      try {
        await link.writeControl([OtaOp.abort]);
      } catch (_) {}
      if (e is OtaException) rethrow;
      throw OtaException('Echec de la mise a jour : $e');
    } finally {
      await sub.cancel();
      await events.cancel();
      unawaited(queue.close());
    }
  }
}
