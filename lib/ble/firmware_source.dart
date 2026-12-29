import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'ota.dart' show crc32;

/// The firmware of the caliper (the application .bin, not the radio one) as published in its GitHub repository.
class LatestFirmware {
  const LatestFirmware(this.name, this.label, this.bytes);

  /// File name, what it comes from ("version 1.2.0", "derniere version du depot") and the image itself.
  final String name, label;
  final Uint8List bytes;
}

class FirmwareDownloadException implements Exception {
  FirmwareDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Downloads the latest firmware of the caliper from GitHub (public repository, no key needed).
///
/// 1. the .bin attached to the latest GitHub *release* (what a release of the firmware repository should carry);
/// 2. otherwise a .bin in the `firmware/` folder of the main branch.
/// There is no version comparison: the user may install the same version again at any time.
class FirmwareSource {
  FirmwareSource({http.Client? client, this.repo = defaultRepo})
      : _http = client ?? http.Client();

  static const defaultRepo = 'LucasTravail/esp32p4-mipi-test';
  final String repo;
  final http.Client _http;

  static const _headers = {
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'linea-measure-app'
  };

  Future<dynamic> _json(String url) async {
    final r = await _http
        .get(Uri.parse(url), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200)
      throw FirmwareDownloadException('GitHub a repondu ${r.statusCode}.');
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  /// The .bin to take among [names]: the application one, never the radio (c2) or bootloader / partition images.
  static String? pickBin(Iterable<String> names) {
    final bins = names
        .where((n) => n.toLowerCase().endsWith('.bin'))
        .where((n) =>
            !RegExp(r'c2|bootloader|partition|clip', caseSensitive: false)
                .hasMatch(n))
        .toList()
      ..sort();
    return bins.isEmpty ? null : bins.last;
  }

  Future<Uint8List> _download(String url) async {
    final r = await _http.get(Uri.parse(url), headers: {
      'User-Agent': 'linea-measure-app'
    }).timeout(const Duration(minutes: 2));
    if (r.statusCode != 200)
      throw FirmwareDownloadException(
          'Telechargement impossible (${r.statusCode}).');
    return r.bodyBytes;
  }

  /// The manifest the firmware publishes in this app's repository: always the same link, describes the latest version
  /// (file, size, CRC-32). The download is checked against it.
  static const manifestUrl =
      'https://raw.githubusercontent.com/LucasTravail/caliper-app/main/firmware/latest.json';

  Future<LatestFirmware?> _fromManifest() async {
    final r = await _http.get(Uri.parse(manifestUrl), headers: {
      'User-Agent': 'linea-measure-app'
    }).timeout(const Duration(seconds: 20));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200)
      throw FirmwareDownloadException('GitHub a repondu ${r.statusCode}.');
    final m = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
    final bytes = await _download(m['url'] as String);
    final size = (m['size'] as num?)?.toInt(),
        crc = (m['crc32'] as num?)?.toInt();
    if (size != null && bytes.length != size) {
      throw FirmwareDownloadException(
          'Fichier incomplet (${bytes.length} octets au lieu de $size) : reessayez.');
    }
    if (crc != null && crc32(bytes) != crc) {
      throw FirmwareDownloadException(
          'Le fichier telecharge est abime (controle CRC different) : reessayez.');
    }
    return LatestFirmware(m['file'] as String? ?? 'firmware.bin',
        'version ${m['version']}', bytes);
  }

  Future<LatestFirmware> fetchLatest() async {
    try {
      final fromManifest = await _fromManifest();
      if (fromManifest != null) return fromManifest;
      final rel =
          await _json('https://api.github.com/repos/$repo/releases/latest');
      if (rel is Map) {
        final assets = [
          for (final a in (rel['assets'] as List? ?? const [])) a as Map
        ];
        final name = pickBin([for (final a in assets) a['name'] as String]);
        if (name != null) {
          final a = assets.firstWhere((a) => a['name'] == name);
          final bytes = await _download(a['browser_download_url'] as String);
          final tag = rel['tag_name'] ?? rel['name'] ?? '';
          return LatestFirmware(name, 'release $tag', bytes);
        }
      }
      final dir =
          await _json('https://api.github.com/repos/$repo/contents/firmware');
      if (dir is List) {
        final files = [for (final f in dir) f as Map];
        final name = pickBin([for (final f in files) f['name'] as String]);
        if (name != null) {
          final f = files.firstWhere((f) => f['name'] == name);
          final bytes = await _download(f['download_url'] as String);
          return LatestFirmware(name, 'derniere version du depot', bytes);
        }
      }
    } on FirmwareDownloadException {
      rethrow;
    } catch (e) {
      throw FirmwareDownloadException(
          'Pas de connexion a GitHub (${e.runtimeType}). Verifiez internet.');
    }
    throw FirmwareDownloadException(
        'Aucun firmware publie sur GitHub : il faut mettre le .bin dans une release du depot $repo, ou dans son dossier firmware/.');
  }
}
