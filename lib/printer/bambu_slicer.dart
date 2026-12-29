import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../ai/cad_client.dart' show CadServerStore;
import '../models/gear.dart' show GearMesh, writeBinaryStl;
import 'slicer.dart' show SlicePart, SliceException;

/// A filament profile of Bambu Studio (Bambu Lab, Generic or another brand), as offered for one printer.
class BambuFilament {
  const BambuFilament(this.name, this.label, this.id, this.vendor, this.type,
      [this.temp = 0]);

  /// The full profile name ("Bambu PLA Basic @BBL P1S 0.4 nozzle"), what the server is given back.
  final String name;

  /// Shown: "Bambu PLA Basic".
  final String label;

  /// The filament id, the one the AMS reports for a Bambu spool (tray_info_idx: GFA00...).
  final String id, vendor, type;
  final int temp;

  factory BambuFilament.fromJson(Map j) => BambuFilament(
        '${j['name'] ?? ''}',
        '${j['label'] ?? j['name'] ?? ''}',
        '${j['id'] ?? ''}',
        '${j['vendor'] ?? 'Generic'}',
        '${j['type'] ?? ''}',
        (j['temp'] as num?)?.toInt() ?? 0,
      );
}

/// The profile Bambu Studio uses for a spool: the one with the same filament id, else the Generic one of its type.
BambuFilament? profileForSpool(
    List<BambuFilament> all, String infoIdx, String type) {
  if (all.isEmpty) return null;
  if (infoIdx.isNotEmpty) {
    for (final f in all) {
      if (f.id == infoIdx) return f;
    }
  }
  final k = (type.isEmpty ? 'PLA' : type).toUpperCase();
  final tests = <bool Function(BambuFilament)>[
    (f) => f.vendor == 'Generic' && f.label.toUpperCase() == 'GENERIC $k',
    (f) => f.vendor == 'Generic' && f.type.toUpperCase() == k,
    (f) => f.type.toUpperCase() == k,
    (f) => f.label == 'Generic PLA',
  ];
  for (final t in tests) {
    for (final f in all) {
      if (t(f)) return f;
    }
  }
  return all.first;
}

/// What to slice, and how.
class BambuSliceJob {
  const BambuSliceJob({
    required this.model,
    required this.nozzle,
    required this.parts,
    this.filament,
    this.infoIdx = '',
    this.type = '',
    this.colorHex,
    this.layer,
    this.walls,
    this.infill,
    this.supports = false,
    this.thumb,
    this.thumbSmall,
  });

  /// The part drawn by the phone (PNG 512 and 128): Bambu Studio draws none without a screen, the printer shows this one.
  final Uint8List? thumb, thumbSmall;

  /// The app's printer id (p1s, x1c, a1m...).
  final String model;
  final double nozzle;
  final List<SlicePart> parts;

  /// A profile name chosen by the user; else the profile of the AMS spool ([infoIdx], [type]).
  final String? filament;
  final String infoIdx, type;
  final String? colorHex;
  final double? layer;
  final int? walls, infill;
  final bool supports;
}

/// The plate sliced by Bambu Studio: the .gcode.3mf ready for the printer, and what it costs.
class BambuSlice {
  const BambuSlice({
    required this.file,
    this.png,
    required this.seconds,
    required this.grams,
    this.layers,
    this.filament = '',
    this.process = '',
    this.plate = '',
  });

  final Uint8List file;
  final Uint8List? png;
  final double seconds, grams;
  final int? layers;

  /// The profile names used.
  final String filament, process, plate;
}

/// Slicing is done on the CAD server, by the Bambu Studio program with the official Bambu Lab profiles.
abstract class BambuSlicerApi {
  Future<List<BambuFilament>> filaments(String model, double nozzle);
  Future<BambuSlice> slice(BambuSliceJob job);
}

class BambuServerSlicer implements BambuSlicerApi {
  BambuServerSlicer({http.Client? client}) : _http = client ?? http.Client();
  final http.Client _http;
  final Map<String, List<BambuFilament>> _cache = {};

  Future<({String url, String token})> _server() async {
    final s = await CadServerStore.read();
    if (s == null) {
      throw SliceException(
          'Serveur non configure : le decoupage Bambu Studio se fait sur le serveur.');
    }
    return s;
  }

  static String _detail(http.Response r) {
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map && j['detail'] != null) return '${j['detail']}';
    } catch (_) {}
    return 'Erreur du serveur (${r.statusCode}).';
  }

  @override
  Future<List<BambuFilament>> filaments(String model, double nozzle) async {
    final key = '$model/$nozzle';
    final hit = _cache[key];
    if (hit != null) return hit;
    final s = await _server();
    final uri = Uri.parse('${s.url}/slicer/filaments')
        .replace(queryParameters: {'model': model, 'nozzle': '$nozzle'});
    final http.Response r;
    try {
      r = await _http.get(uri, headers: {
        'Authorization': 'Bearer ${s.token}'
      }).timeout(const Duration(seconds: 40));
    } catch (_) {
      throw SliceException('Serveur injoignable.');
    }
    if (r.statusCode != 200) throw SliceException(_detail(r));
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
    final out = [
      for (final f in (j['filaments'] as List? ?? const []))
        if (f is Map) BambuFilament.fromJson(f)
    ];
    return _cache[key] = out;
  }

  @override
  Future<BambuSlice> slice(BambuSliceJob job) async {
    final s = await _server();
    final body = jsonEncode({
      'model': job.model,
      'nozzle': job.nozzle,
      'parts': [
        for (final p in job.parts)
          {
            'name': p.name,
            'stl_b64': base64Encode(
                writeBinaryStl(GearMesh(p.tris), header: 'Linea ${p.name}'))
          }
      ],
      if (job.filament != null) 'filament': job.filament,
      'info_idx': job.infoIdx,
      'type': job.type,
      if (job.colorHex != null) 'colour': job.colorHex,
      if (job.layer != null) 'layer': job.layer,
      if (job.walls != null) 'walls': job.walls,
      if (job.infill != null) 'infill': job.infill,
      'supports': job.supports,
      if (job.thumb != null) 'thumb_b64': base64Encode(job.thumb!),
      if (job.thumbSmall != null) 'thumb_small_b64': base64Encode(job.thumbSmall!),
    });
    final http.Response r;
    try {
      r = await _http
          .post(Uri.parse('${s.url}/slice'),
              headers: {
                'Authorization': 'Bearer ${s.token}',
                'Content-Type': 'application/json'
              },
              body: body)
          .timeout(const Duration(minutes: 10));
    } catch (_) {
      throw SliceException('Serveur injoignable pour le decoupage.');
    }
    if (r.statusCode != 200) throw SliceException(_detail(r));
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
    final png = '${j['png_b64'] ?? ''}';
    final fil = j['filament'];
    return BambuSlice(
      file: base64Decode('${j['file_b64']}'),
      png: png.isEmpty ? null : base64Decode(png),
      seconds: (j['time_s'] as num? ?? 0).toDouble(),
      grams: (j['grams'] as num? ?? 0).toDouble(),
      layers: (j['layers'] as num?)?.toInt(),
      filament: fil is Map ? '${fil['label'] ?? fil['name']}' : '',
      process: '${j['process'] ?? ''}',
      plate: '${j['plate'] ?? ''}',
    );
  }
}
