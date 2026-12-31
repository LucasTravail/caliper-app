import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/box_project.dart' show MeasureFigure;
import '../models/gear.dart' show GearMesh;
import 'ai_common.dart' show AiModel, PlateVisionException;

/// Address and access token of the CAD server, in the phone's secure storage (never in the code or in git).
class CadServerStore {
  static const _urlKey = 'cad_server_url', _tokenKey = 'cad_server_token';
  static const _storage = FlutterSecureStorage();

  /// Address and token built into the app at compile time (`--dart-define-from-file=private/cad.json`, a file that is not in git):
  /// for a private build nothing has to be typed.
  static const builtInUrl = String.fromEnvironment('CAD_URL');
  static const builtInToken = String.fromEnvironment('CAD_TOKEN');
  static bool get hasBuiltIn =>
      builtInUrl.isNotEmpty && builtInToken.isNotEmpty;

  static Future<({String url, String token})?> read() async {
    if (hasBuiltIn) return (url: normalizeUrl(builtInUrl), token: builtInToken);
    final u = (await _storage.read(key: _urlKey))?.trim() ?? '';
    final t = (await _storage.read(key: _tokenKey))?.trim() ?? '';
    return (u.isEmpty || t.isEmpty) ? null : (url: u, token: t);
  }

  static Future<void> save(String url, String token) async {
    await _storage.write(key: _urlKey, value: normalizeUrl(url));
    await _storage.write(key: _tokenKey, value: token.trim());
  }

  static Future<void> clear() async {
    await _storage.delete(key: _urlKey);
    await _storage.delete(key: _tokenKey);
  }

  /// "serveur.exemple.fr/" -> "https://serveur.exemple.fr"
  static String normalizeUrl(String u) {
    var s = u.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isNotEmpty && !s.contains('://')) s = 'https://$s';
    return s;
  }
}

/// A question the assistant asks before building: a dimension to measure on the real object, a number, a choice or free text.
/// Where a dimension is measured on the reference model of the real object: two points (mm, the model's axes) and the best view.
class CadDim {
  const CadDim(this.a, this.b, this.view);
  final List<double> a, b;

  /// `iso`, `top`, `front` or `side`.
  final String view;

  static CadDim? tryParse(Object? j) {
    if (j is! Map) return null;
    List<double>? p(Object? v) =>
        v is List && v.length == 3 && v.every((e) => e is num)
            ? [for (final e in v) (e as num).toDouble()]
            : null;
    final a = p(j['a']), b = p(j['b']);
    if (a == null || b == null) return null;
    return CadDim(a, b, (j['view'] ?? 'iso').toString());
  }
}

class CadQuestion {
  const CadQuestion(
      this.id, this.text, this.kind, this.unit, this.options, this.figure,
      [this.dim, this.illus = const {}, this.previous]);

  /// A value already known for this question (sent by the test bench only).
  final String? previous;

  /// For a choice: a small 3D scene per answer that shows its principle (binary STL and colour runs as [CadResult.colors]).
  final Map<String, ({Uint8List stl, List<int> colors})> illus;

  final String id, text;

  /// `measure` (with the Caliper, in mm), `number`, `choice` or `text`.
  final String kind, unit;
  final List<String> options;

  /// For a measure: what the picture shows (kind of dimension, object, jaws).
  final MeasureFigure? figure;

  /// For a measure: where it is taken on the reference model ([CadResult.reference]); null without one.
  final CadDim? dim;

  bool get isMeasure => kind == 'measure';

  factory CadQuestion.fromJson(Map<String, dynamic> j) => CadQuestion(
        (j['id'] ?? '').toString(),
        (j['text'] ?? '').toString(),
        (j['kind'] ?? 'text').toString(),
        (j['unit'] ?? '').toString(),
        [for (final o in (j['options'] as List? ?? const [])) o.toString()],
        MeasureFigure.tryParse(j['figure']),
        CadDim.tryParse(j['dim']),
        {
          if (j['illus'] is Map)
            for (final e in (j['illus'] as Map).entries)
              if (e.value is Map && (e.value as Map)['stl_b64'] is String)
                e.key.toString(): (
                  stl: base64Decode((e.value as Map)['stl_b64'] as String),
                  colors: colorRuns([e.value])
                ),
        },
        j['previous']?.toString(),
      );
}

/// What the server answered: either a part (STL for display, STEP for CAD software, the code that made it), or questions, or both
/// a message only.
class CadResult {
  const CadResult({
    required this.message,
    this.code,
    this.stl,
    this.step,
    this.bbox = const [],
    this.volume = 0,
    this.tries = 1,
    this.title,
    this.questions = const [],
    this.reference,
    this.tokensIn = 0,
    this.tokensOut = 0,
    this.partNames = const [],
    this.partTris = const [],
    this.colors = const [],
    this.referenceColors = const [],
    this.partRef = const [],
    this.refCode,
    this.aiVersion,
    this.aiName,
    this.details = '',
  });

  /// The full explanation, shown on demand under the short [message] (from Vernier 0.3; empty before).
  final String details;

  /// The version of the AI that answered: "0.2", and its name "Vernier 0.2" (null from an older server).
  final String? aiVersion, aiName;

  /// For each of [partNames]: whether it is the real object the part is built on (a board, a motor), shown but not exported.
  final List<bool> partRef;

  /// With questions: the code of the model of the real object, sent back with the answers (the part is built on it).
  final String? refCode;

  /// The colours of the elements of [reference], as [colors].
  final List<int> referenceColors;

  /// The colours of the part, in the order of the triangles of [stl]: pairs (number of triangles, 0xAARRGGBB or 0 for none),
  /// flat. Empty: no colours given.
  final List<int> colors;

  /// The named pieces of the part, in the order of the triangles of [stl] (empty: one piece, or not named).
  final List<String> partNames;
  final List<int> partTris;

  /// What the call used (the server always works with the "Rapide" model, [AiModel.fast]).
  final int tokensIn, tokensOut;
  double get costUsd => AiModel.fast.cost(tokensIn, tokensOut);

  final String message;
  final String? code;
  final Uint8List? stl, step;
  final List<double> bbox; // mm
  final double volume; // mm3
  final int tries;

  /// A 2-3 word name for the project, sent with the first answer.
  final String? title;
  final List<CadQuestion> questions;

  /// With questions: a simplified model (binary STL) of the real object to measure, on which each measure is drawn.
  final Uint8List? reference;

  bool get hasPart => code != null && stl != null && step != null;

  factory CadResult.fromJson(Map<String, dynamic> j) {
    final title = (j['title'] as String?)?.trim();
    return CadResult(
      message: (j['message'] ?? '').toString(),
      code: j['code'] as String?,
      stl: j['stl_b64'] == null ? null : base64Decode(j['stl_b64'] as String),
      step:
          j['step_b64'] == null ? null : base64Decode(j['step_b64'] as String),
      bbox: [
        for (final v in (j['bbox'] as List? ?? const [])) (v as num).toDouble()
      ],
      volume: ((j['volume'] ?? 0) as num).toDouble(),
      tries: ((j['tries'] ?? 1) as num).toInt(),
      title: (title == null || title.isEmpty) ? null : title,
      questions: [
        for (final q in (j['questions'] as List? ?? const []))
          if (q is Map<String, dynamic>) CadQuestion.fromJson(q)
      ],
      partNames: [
        for (final p in (j['parts'] as List? ?? const []))
          if (p is Map) (p['name'] ?? '').toString()
      ],
      partTris: [
        for (final p in (j['parts'] as List? ?? const []))
          if (p is Map) ((p['tris'] ?? 0) as num).toInt()
      ],
      partRef: [
        for (final p in (j['parts'] as List? ?? const []))
          if (p is Map) p['ref'] == true
      ],
      refCode: j['ref_code'] as String?,
      aiVersion: j['ai_version'] as String?,
      aiName: j['ai_name'] as String?,
      details: (j['details'] ?? '').toString(),
      colors: colorRuns(j['parts']),
      referenceColors: colorRuns(j['ref_parts']),
      tokensIn: ((j['tokens_in'] ?? 0) as num).toInt(),
      tokensOut: ((j['tokens_out'] ?? 0) as num).toInt(),
      reference: j['ref_stl_b64'] == null
          ? null
          : base64Decode(j['ref_stl_b64'] as String),
    );
  }
}

class CadClient {
  /// One turn. [aiVersion]: a version of the AI other than the current one ("0.1"). [messages] = {role: user|assistant, content}; the last one is the user's. [code] = the current version of the part, if any.
  static Future<CadResult> design({
    required String url,
    required String token,
    required List<Map<String, String>> messages,
    String? code,
    String? refCode,
    List<Uint8List> images = const [],
    String? aiVersion,
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    try {
      final r = await c
          .post(
            Uri.parse('${CadServerStore.normalizeUrl(url)}/cad'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=utf-8'
            },
            body: jsonEncode({
              'messages': messages,
              if (code != null && code.isNotEmpty) 'code': code,
              if ((code == null || code.isEmpty) && refCode != null)
                'ref_code': refCode,
              if (images.isNotEmpty)
                'images': [for (final i in images) base64Encode(i)],
              // another version of the AI than the one in service (developer mode)
              if (aiVersion != null) 'ai_version': aiVersion,
            }),
          )
          .timeout(const Duration(minutes: 12));
      return parse(r.statusCode, utf8.decode(r.bodyBytes));
    } on PlateVisionException {
      rethrow;
    } catch (e) {
      throw PlateVisionException(
          'Serveur injoignable : verifiez l\'adresse et la connexion.');
    } finally {
      if (client == null) c.close();
    }
  }

  static CadResult parse(int status, String body) {
    if (status == 200) {
      try {
        return CadResult.fromJson(jsonDecode(body) as Map<String, dynamic>);
      } catch (_) {
        throw PlateVisionException('Reponse du serveur illisible.');
      }
    }
    if (status == 401)
      throw PlateVisionException(
          'Jeton refuse : verifiez-le dans les reglages du serveur.');
    var detail = '';
    try {
      detail = ((jsonDecode(body) as Map)['detail'] ?? '').toString();
    } catch (_) {}
    throw PlateVisionException(
        detail.isEmpty ? 'Erreur du serveur ($status).' : detail);
  }
}

/// Reads a binary STL (what the server sends) into triangles. Returns an empty mesh if the data is not a valid binary STL.
GearMesh parseBinaryStl(Uint8List b) {
  if (b.length < 84) return GearMesh(Float32List(0));
  final data = ByteData.sublistView(b);
  final n = data.getUint32(80, Endian.little);
  if (84 + 50 * n > b.length) return GearMesh(Float32List(0));
  final t = Float32List(n * 9);
  var o = 84;
  for (var i = 0; i < n; i++) {
    for (var q = 0; q < 9; q++) {
      t[i * 9 + q] = data.getFloat32(o + 12 + 4 * q, Endian.little);
    }
    o += 50;
  }
  return GearMesh(t);
}

/// The colours the server gave the elements of the pieces ([{tris, colors: [{tris, color: "#RRGGBB"}]}]), as runs (number of
/// triangles, 0xAARRGGBB or 0): see [CadResult.colors]. Empty when no element has a colour.
List<int> colorRuns(Object? parts) {
  final out = <int>[];
  var any = false;
  for (final p in (parts is List ? parts : const [])) {
    if (p is! Map) continue;
    final tris = ((p['tris'] ?? 0) as num).toInt();
    final cs = p['colors'];
    var done = 0;
    if (cs is List) {
      for (final c in cs) {
        if (c is! Map) continue;
        final n = ((c['tris'] ?? 0) as num).toInt();
        final hex = c['color'];
        final v = hex is String && RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(hex)
            ? 0xFF000000 | int.parse(hex.substring(1), radix: 16)
            : 0;
        if (v != 0) any = true;
        out.addAll([n, v]);
        done += n;
      }
    }
    if (done < tris) out.addAll([tris - done, 0]);
  }
  return any ? out : const [];
}
