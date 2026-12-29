import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class PlateVisionException implements Exception {
  PlateVisionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A Claude model the app can use for the photo analyses, with its published price (US dollars per million tokens).
class AiModel {
  const AiModel(
      this.id, this.label, this.name, this.usdInput, this.usdOutput, this.hint);

  final String id;

  /// Short label in the settings: "Rapide", "Standard", "Maximum".
  final String label;

  /// Name of the model.
  final String name;
  final double usdInput, usdOutput;
  final String hint;

  /// Price of a call, US dollars. The photos are counted in the input tokens.
  double cost(int inputTokens, int outputTokens) =>
      inputTokens * usdInput / 1e6 + outputTokens * usdOutput / 1e6;

  static const fast = AiModel('claude-sonnet-5-5', 'Rapide', 'Sonnet 5.5', 2,
      10, 'le moins cher, suffisant pour une plaque simple');
  static const standard = AiModel(
      'claude-opus-5-5', 'Standard', 'Opus 5.5', 4, 20, 'bon compromis');
  static const maximum = AiModel('claude-fable-5-2', 'Maximum', 'Fable 5.2', 8,
      40, 'le plus intelligent : meilleur pour compter les dents');
  static const all = [fast, standard, maximum];

  static AiModel byId(String? id) =>
      all.firstWhere((m) => m.id == id, orElse: () => maximum);
}

/// Which model the user chose (kept on the phone). "Maximum" by default: the counting of teeth needs it.
class AiSettings {
  static const _key = 'ai_model';

  static Future<AiModel> load() async =>
      AiModel.byId((await SharedPreferences.getInstance()).getString(_key));

  static Future<void> save(AiModel m) async =>
      (await SharedPreferences.getInstance()).setString(_key, m.id);
}

/// The image type, read from the first bytes (the API refuses a wrong type): JPEG by default, PNG or WebP if it is one.
String mediaTypeOf(Uint8List b) {
  if (b.length > 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47) return 'image/png';
  if (b.length > 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45) {
    return 'image/webp';
  }
  return 'image/jpeg';
}

/// The text answer of the model and the tokens it used.
class AiReply {
  const AiReply(this.text, this.inputTokens, this.outputTokens);

  final String text;
  final int inputTokens, outputTokens;
}

/// Plain HTTPS call to the Messages API (there is no official Dart SDK) asking for an answer that follows [schema].
///
/// * [images] are JPEG photos, sent in order, each preceded by its caption (e.g. "Photo 1 sur 3 : de face").
/// * [history] holds the earlier turns of a conversation ({role, content} maps, text only) that come before [instruction].
/// * Thinking is left to the model (it cannot be turned off on these models); the depth is set with `effort`: high.
/// * Server-side fallbacks let the API retry on another model if a safety classifier declines the request.
Future<AiReply> callClaude({
  required String apiKey,
  required AiModel model,
  required String system,
  required Map<String, dynamic> schema,
  required List<Uint8List> images,
  required List<String> captions,
  required String instruction,
  http.Client? client,
  List<Map<String, dynamic>> history = const [],
}) async {
  final c = client ?? http.Client();
  try {
    final content = <Map<String, dynamic>>[
      for (var i = 0; i < images.length; i++) ...[
        if (i < captions.length) {'type': 'text', 'text': captions[i]},
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': mediaTypeOf(images[i]),
            'data': base64Encode(images[i])
          },
        },
      ],
      {'type': 'text', 'text': instruction},
    ];
    final res = await c
        .post(
          Uri.parse('https://api.anthropic.com/v1/messages'),
          headers: {
            'x-api-key': apiKey,
            'anthropic-version': '2023-06-01',
            'anthropic-beta': 'server-side-fallback-2026-07-01',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'model': model.id,
            // the model's reasoning counts in max_tokens: leave it room
            'max_tokens': 16000,
            'system': system,
            'output_config': {
              'effort': 'high',
              'format': {'type': 'json_schema', 'schema': schema},
            },
            'fallbacks': 'default',
            'messages': [
              ...history,
              {'role': 'user', 'content': content},
            ],
          }),
        )
        .timeout(const Duration(seconds: 300));
    return parseReply(res.statusCode, utf8.decode(res.bodyBytes));
  } on PlateVisionException {
    rethrow;
  } catch (e) {
    throw PlateVisionException('Impossible de joindre l\'IA (reseau ?) : $e');
  } finally {
    if (client == null) c.close();
  }
}

/// A short research on the web (the API's search tool): returns the notes, or null if it fails. It is a call of its own because the
/// search tool cannot be combined with the large strict JSON schema of the box assistant.
Future<String?> researchWeb({
  required String apiKey,
  required String question,
  http.Client? client,
}) async {
  final c = client ?? http.Client();
  try {
    final res = await c
        .post(
          Uri.parse('https://api.anthropic.com/v1/messages'),
          headers: {
            'x-api-key': apiKey,
            'anthropic-version': '2023-06-01',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'model': AiModel.fast.id,
            'max_tokens': 4000,
            'system': 'Tu es un assistant de conception 3D. Tu cherches sur le web des informations techniques fiables et tu les '
                'resumes en francais, en notes courtes (15 lignes maximum) : dimensions officielles (en mm) des objets cites, '
                'trous de fixation, connecteurs, et boitiers ou pieces 3D deja faits (Printables, Thingiverse, Thangs) avec ce qui '
                'les caracterise. Pas de bavardage : seulement ce qui aide a concevoir.',
            'tools': [
              {
                'type': 'web_search_20250305',
                'name': 'web_search',
                'max_uses': 3
              },
            ],
            'messages': [
              {'role': 'user', 'content': question},
            ],
          }),
        )
        .timeout(const Duration(seconds: 90));
    if (res.statusCode != 200) return null;
    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final text = [
      for (final b in (data['content'] as List))
        if ((b as Map)['type'] == 'text') b['text'] as String,
    ].join('\n').trim();
    return text.isEmpty ? null : text;
  } catch (_) {
    return null;
  } finally {
    if (client == null) c.close();
  }
}

/// Turns an HTTP answer of the Messages API into an [AiReply], or throws a [PlateVisionException] with a message for the user.
AiReply parseReply(int status, String body) {
  if (status == 401)
    throw PlateVisionException(
        'Cle API refusee (401) : verifiez-la dans les reglages.');
  if (status == 429)
    throw PlateVisionException(
        'Trop de demandes (429) ou credit epuise : reessayez plus tard.');
  if (status != 200) {
    var detail = '';
    try {
      detail = ((jsonDecode(body) as Map)['error'] as Map)['message'] as String;
    } catch (_) {}
    throw PlateVisionException('Erreur de l\'IA ($status). $detail'.trim());
  }
  final data = jsonDecode(body) as Map<String, dynamic>;
  if (data['stop_reason'] == 'refusal')
    throw PlateVisionException('L\'IA a refuse d\'analyser cette photo.');
  if (data['stop_reason'] == 'max_tokens')
    throw PlateVisionException('Reponse de l\'IA tronquee : reessayez.');
  final text = [
    for (final b in (data['content'] as List))
      if ((b as Map)['type'] == 'text') b['text'] as String,
  ].join();
  if (text.isEmpty) throw PlateVisionException('Reponse vide de l\'IA.');
  final usage = (data['usage'] as Map?) ?? const {};
  return AiReply(text, (usage['input_tokens'] as num?)?.toInt() ?? 0,
      (usage['output_tokens'] as num?)?.toInt() ?? 0);
}
