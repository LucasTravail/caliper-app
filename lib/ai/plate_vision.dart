import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/plate.dart';
import 'ai_common.dart';

export 'ai_common.dart' show PlateVisionException, AiModel, AiSettings;

/// The user's Anthropic API key, kept in the phone's secure storage (Android Keystore / iOS Keychain).
/// It is typed in the app: it must never be written in the code or in git.
class ApiKeyStore {
  static const _key = 'anthropic_api_key';
  static const _storage = FlutterSecureStorage();

  static Future<String?> read() async {
    final v = await _storage.read(key: _key);
    return (v == null || v.trim().isEmpty) ? null : v.trim();
  }

  static Future<void> save(String key) =>
      _storage.write(key: _key, value: key.trim());

  static Future<void> clear() => _storage.delete(key: _key);
}

/// What the vision model understood, and what that call cost.
class PlateAnalysis {
  const PlateAnalysis(this.plate, this.inputTokens, this.outputTokens,
      [this.model = AiModel.standard]);

  final Plate plate;
  final int inputTokens;
  final int outputTokens;
  final AiModel model;

  /// Price in US dollars at the published rates of [model] (the photo is counted in the input tokens).
  double get costUsd => model.cost(inputTokens, outputTokens);
}

/// Sends the photo of a plate to Claude and gets back its *shape* (rectangle + holes / slots, normalized).
/// The real dimensions are NOT guessed from the photo: the user measures them with the Caliper afterwards.
class PlateVision {
  static const String systemPrompt =
      'Tu analyses la photo d\'une plaque plane (piece mecanique ou plaque decoupee) pour en extraire la FORME. '
      'Tu ne donnes aucune dimension reelle : seulement des proportions. '
      'Regles : '
      '1) Repere le contour de la plaque. Si c\'est un rectangle ou un carre, outline = "rectangle", MEME si des coins ou une extremite sont arrondis '
      '(cas frequent : une plaque dont un bout est un demi-cercle). Mets "other" seulement pour un contour qui n\'est pas un rectangle arrondi '
      '(en L, en T, bords courbes, pans coupes...). '
      'CORNER_RADII : le rayon de chaque coin, comme fraction de la LARGEUR de la plaque (le cote le plus court, vue de face) : '
      '0 = coin vif ; 0.05 = petit arrondi ; 0.5 = toute l\'extremite est un demi-cercle (les DEUX coins de ce bout valent alors 0.5). '
      'Regarde chaque coin un par un, haut-gauche, haut-droit, bas-droit, bas-gauche, tels qu\'on les voit sur la photo redressee. '
      '2) Toutes les coordonnees sont normalisees par rapport au rectangle englobant de la plaque : (0,0) = coin haut-gauche, (1,1) = coin bas-droit. '
      '3) aspect_ratio = largeur / hauteur de la plaque comme si elle etait vue de face (corrige la perspective). '
      '4) Liste chaque trou : kind = "circle" pour un trou rond, "slot" pour un trou oblong (lumiere, rainure a bouts ronds). '
      'Donne son rectangle englobant x0,y0,x1,y1 (x0<x1, y0<y1). '
      '5) Ignore l\'ombre, le fond, le texte, les chanfreins et les petits defauts. Ne liste que les vrais trous traversants. '
      '6) Si tu ne vois pas de plaque, plate_found = false. '
      'notes : une phrase en francais, seulement si quelque chose est incertain.';

  static const Map<String, dynamic> schema = {
    'type': 'object',
    'properties': {
      'plate_found': {'type': 'boolean'},
      'outline': {
        'type': 'string',
        'enum': ['rectangle', 'other'],
      },
      'aspect_ratio': {'type': 'number'},
      'corner_radii': {
        'type': 'object',
        'properties': {
          'top_left': {'type': 'number'},
          'top_right': {'type': 'number'},
          'bottom_right': {'type': 'number'},
          'bottom_left': {'type': 'number'},
        },
        'required': ['top_left', 'top_right', 'bottom_right', 'bottom_left'],
        'additionalProperties': false,
      },
      'holes': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'kind': {
              'type': 'string',
              'enum': ['circle', 'slot'],
            },
            'x0': {'type': 'number'},
            'y0': {'type': 'number'},
            'x1': {'type': 'number'},
            'y1': {'type': 'number'},
          },
          'required': ['kind', 'x0', 'y0', 'x1', 'y1'],
          'additionalProperties': false,
        },
      },
      'notes': {'type': 'string'},
    },
    'required': [
      'plate_found',
      'outline',
      'aspect_ratio',
      'corner_radii',
      'holes',
      'notes'
    ],
    'additionalProperties': false,
  };

  /// [jpeg] is the photo (already reduced by the picker). Throws [PlateVisionException] with a message for the user.
  static Future<PlateAnalysis> analyze(Uint8List jpeg, String apiKey,
      {AiModel model = AiModel.standard, http.Client? client}) async {
    final r = await callClaude(
      apiKey: apiKey,
      model: model,
      system: systemPrompt,
      schema: schema,
      images: [jpeg],
      captions: const [],
      instruction: 'Analyse la forme de cette plaque.',
      client: client,
    );
    return _build(r, model);
  }

  /// Turns an HTTP answer of the Messages API into a [PlateAnalysis]. Separate from [analyze] so it can be tested.
  static PlateAnalysis parseResponse(int status, String body,
          {AiModel model = AiModel.standard}) =>
      _build(parseReply(status, body), model);

  static PlateAnalysis _build(AiReply r, AiModel model) {
    try {
      return PlateAnalysis(
          Plate.fromJson(jsonDecode(r.text) as Map<String, dynamic>),
          r.inputTokens,
          r.outputTokens,
          model);
    } on FormatException catch (e) {
      throw PlateVisionException(e.message);
    } on TypeError {
      throw PlateVisionException('Reponse de l\'IA inattendue : reessayez.');
    }
  }
}
