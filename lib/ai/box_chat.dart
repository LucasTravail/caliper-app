import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/box.dart';
import 'ai_common.dart';

/// One question the assistant asks the user.
class BoxQuestion {
  const BoxQuestion(this.id, this.text, this.kind, this.options, this.unit);

  final String id;
  final String text;

  /// `choice` (pick one of [options]), `number`, `text`, or `measure` (to be measured with the Caliper, in mm).
  final String kind;
  final List<String> options;
  final String unit;

  bool get isMeasure => kind == 'measure';
}

/// What the assistant answered: a message, the questions, and the box as far as it is known.
class BoxReply {
  const BoxReply({
    required this.message,
    required this.questions,
    required this.spec,
    required this.ready,
    required this.inputTokens,
    required this.outputTokens,
    required this.raw,
    this.model = AiModel.fast,
  });

  final String message;
  final List<BoxQuestion> questions;

  /// The box so far; null while the three inside dimensions are not known.
  final BoxSpec? spec;

  /// The assistant thinks the box can be built as it is.
  final bool ready;
  final int inputTokens, outputTokens;
  final String raw; // the JSON text, kept in the conversation history
  final AiModel model;

  double get costUsd => model.cost(inputTokens, outputTokens);
}

Map<String, dynamic> _nullable(Map<String, dynamic> t) => {
      'anyOf': [
        t,
        {'type': 'null'}
      ]
    };

class BoxChat {
  /// Everything the model needs to know to lead the conversation.
  static const String systemPrompt = '''
Tu es le concepteur de la fonction "Faire" d'une application de mesure (pied a coulisse numerique Bluetooth). Tu aides n'importe qui a concevoir, depuis son telephone, une BOITE imprimable en 3D (imprimante FDM), a partir de ce qu'il dit, de photos et de mesures prises au pied a coulisse. Tu reponds toujours en francais, simplement, sans jargon inutile.

CE QUE L'APPLICATION SAIT FABRIQUER (rien d'autre pour l'instant) : une boite rectangulaire en deux pieces : un socle (fond + 4 parois, avec 4 plots dans les coins) et un couvercle plat visse sur les plots. Option : une carte electronique posee sur des entretoises vissees dans le fond. Ouvertures rectangulaires ou rondes dans n'importe quelle face (prises, boutons, ecran, ventilation = plusieurs fentes). Si la demande est autre chose (support, fixation, piece mecanique), dis-le franchement et propose la boite ou l'etui qui s'en rapproche le plus.

COMMENT TU CONDUIS LA CONVERSATION
- Pose des questions, mais pas trop : 3 a 6 par tour, les plus utiles d'abord, jamais plus de 3 tours de questions avant de proposer une premiere boite. Regroupe-les. Ne repose jamais une question deja repondue.
- Les 4 plots de vis du couvercle occupent les coins interieurs sur toute la hauteur (diametre d'environ 6 mm en vis directe M3, 8 mm avec insert M3, 9 mm avec ecrou M3) : la carte ne doit pas les toucher, prevois la place.
- Ce que tu dois savoir : ce qu'on met dans la boite (carte, modele ?, pile, ecran...), ou elle sera utilisee, ses dimensions interieures ou celles de la carte, ou sont les trous de fixation de la carte et leur diametre, quelles prises doivent etre accessibles (quelle face, quelle taille, a quelle hauteur), les vis souhaitees (M2, M2.5, M3, M4), la fixation (vis directe dans le plastique = "self_tap", insert a chaud = "insert", ecrou = "nut"), l'epaisseur des parois (2 mm par defaut), aeration, fixation murale.
- Pour tout ce qui se MESURE (taille de la carte, position d'un trou, taille d'un connecteur, hauteur d'un composant), pose une question de type "measure" : l'utilisateur la mesurera avec son pied a coulisse et la valeur te reviendra en millimetres. Ne demande jamais de mesurer plus que necessaire. Si tu connais bien un modele standard (Arduino Uno, ESP32 DevKit, Raspberry Pi 4, Pi Pico...), annonce les valeurs que tu connais et demande confirmation plutot que de tout faire mesurer.
- Questions a choix (type "choice") : donne les "options" courtes (ex. "M3", "M2.5", "M4" ; "Vis directe", "Insert a chaud", "Ecrou"). Pour les nombres libres : "number" avec l'unite. Pour le reste : "text".
- Si l'utilisateur envoie des photos : decris ce que tu y vois d'utile (carte, connecteurs, trous) et dis ce qui reste a verifier.
- N'invente pas une mesure. Si une valeur manque, mets null et pose la question.

LE PLAN (champ "spec", toujours renvoye en entier, avec null pour ce qui est inconnu)
- Axes : X = largeur, Y = profondeur (de l'avant vers l'arriere), Z = hauteur. "front" est la face tournee vers l'utilisateur ; "left" et "right" sont vues de l'exterieur, face a la paroi ; "top" est le couvercle, "bottom" le dessous.
- width, depth, height : dimensions INTERIEURES de la boite en mm (height = du dessus du fond jusqu'au dessous du couvercle). Laisse 2 a 3 mm de jeu autour de la carte, et de la hauteur pour le plus haut composant, les entretoises et le cablage.
- wall (2), floor (2), lid (2.5) : epaisseurs en mm. screw, fixing : vis des 4 coins qui tiennent le couvercle. lid_screws : false pour un couvercle sans vis.
- board : la carte (width = X, depth = Y, vue de dessus, connecteurs vers l'avant si possible), thickness (1.6), offset_x / offset_y (position du coin avant gauche de la carte depuis l'interieur des parois gauche et avant, null = centree), standoff (hauteur des entretoises, 5 mm), screw (taille de vis des trous de la carte, M2.5 par defaut), holes : trous de fixation, x et y mesures depuis le coin avant gauche de la carte vue de dessus.
- cutouts : ouvertures. face ; u = distance du bord GAUCHE de la face (vue de l'exterieur) au CENTRE de l'ouverture ; v = hauteur du centre de l'ouverture au-dessus de l'interieur du fond (pour "top" et "bottom" : distance du centre au bord avant) ; w, h = largeur et hauteur ; round = true pour un trou rond (diametre = le plus petit de w et h) ; label = nom (ex. "USB-C"). Calcule v avec la hauteur des entretoises et l'epaisseur de la carte : un connecteur pose sur la carte a pour v environ standoff + epaisseur de la carte + la moitie de la hauteur du connecteur. Laisse 0.5 mm de jeu autour des connecteurs.

QUAND LE PLAN EST COMPLET (au moins width, depth, height connus et coherents) mets "ready" a true et resume la boite en une ou deux phrases : l'application la dessine aussitot et l'utilisateur peut encore demander des changements ("agrandis de 2 mm", "ajoute un trou rond a l'arriere"...). Dans ce cas renvoie toute la spec modifiee. Tant que tu as encore des questions importantes, ready = false (tu peux quand meme remplir la spec avec ce que tu sais).
Le champ "message" est court (une a trois phrases) : il n'a pas a repeter les questions, qui sont dans "questions".
''';

  static Map<String, dynamic> get schema {
    final num = _nullable({'type': 'number'});
    return {
      'type': 'object',
      'properties': {
        'message': {'type': 'string'},
        'questions': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'id': {'type': 'string'},
              'text': {'type': 'string'},
              'kind': {
                'type': 'string',
                'enum': ['choice', 'number', 'text', 'measure'],
              },
              'options': {
                'type': 'array',
                'items': {'type': 'string'}
              },
              'unit': {'type': 'string'},
            },
            'required': ['id', 'text', 'kind', 'options', 'unit'],
            'additionalProperties': false,
          },
        },
        'ready': {'type': 'boolean'},
        'spec': {
          'type': 'object',
          'properties': {
            'width': num,
            'depth': num,
            'height': num,
            'wall': num,
            'floor': num,
            'lid': num,
            'screw': {
              'type': 'string',
              'enum': ['M2', 'M2.5', 'M3', 'M4'],
            },
            'fixing': {
              'type': 'string',
              'enum': ['self_tap', 'insert', 'nut'],
            },
            'lid_screws': {'type': 'boolean'},
            'board': _nullable({
              'type': 'object',
              'properties': {
                'width': {'type': 'number'},
                'depth': {'type': 'number'},
                'thickness': {'type': 'number'},
                'offset_x': num,
                'offset_y': num,
                'standoff': {'type': 'number'},
                'screw': {
                  'type': 'string',
                  'enum': ['M2', 'M2.5', 'M3', 'M4'],
                },
                'holes': {
                  'type': 'array',
                  'items': {
                    'type': 'object',
                    'properties': {
                      'x': {'type': 'number'},
                      'y': {'type': 'number'},
                    },
                    'required': ['x', 'y'],
                    'additionalProperties': false,
                  },
                },
              },
              'required': [
                'width',
                'depth',
                'thickness',
                'offset_x',
                'offset_y',
                'standoff',
                'screw',
                'holes'
              ],
              'additionalProperties': false,
            }),
            'cutouts': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {
                  'face': {
                    'type': 'string',
                    'enum': ['front', 'back', 'left', 'right', 'top', 'bottom'],
                  },
                  'u': {'type': 'number'},
                  'v': {'type': 'number'},
                  'w': {'type': 'number'},
                  'h': {'type': 'number'},
                  'round': {'type': 'boolean'},
                  'label': {'type': 'string'},
                },
                'required': ['face', 'u', 'v', 'w', 'h', 'round', 'label'],
                'additionalProperties': false,
              },
            },
          },
          'required': [
            'width',
            'depth',
            'height',
            'wall',
            'floor',
            'lid',
            'screw',
            'fixing',
            'lid_screws',
            'board',
            'cutouts'
          ],
          'additionalProperties': false,
        },
      },
      'required': ['message', 'questions', 'ready', 'spec'],
      'additionalProperties': false,
    };
  }

  /// Turns the model's JSON into a [BoxReply]. A spec without the three inside dimensions gives `spec == null`.
  static BoxReply parse(AiReply r, {AiModel model = AiModel.fast}) {
    final Map<String, dynamic> j;
    try {
      j = jsonDecode(r.text) as Map<String, dynamic>;
    } catch (_) {
      throw PlateVisionException('Reponse de l\'IA illisible : reessayez.');
    }
    final questions = <BoxQuestion>[
      for (final q in (j['questions'] as List? ?? const []))
        BoxQuestion(
          (q['id'] ?? '').toString(),
          (q['text'] ?? '').toString(),
          (q['kind'] ?? 'text').toString(),
          [for (final o in (q['options'] as List? ?? const [])) o.toString()],
          (q['unit'] ?? '').toString(),
        ),
    ];
    BoxSpec? spec;
    final s = j['spec'];
    if (s is Map<String, dynamic> &&
        s['width'] is num &&
        s['depth'] is num &&
        s['height'] is num) {
      // nulls for what is still unknown fall back to the defaults of the spec
      final clean = <String, dynamic>{
        for (final e in s.entries)
          if (e.value != null) e.key: e.value
      };
      final board = clean['board'];
      if (board is Map<String, dynamic>) {
        clean['board'] = {
          for (final e in board.entries)
            if (e.value != null) e.key: e.value
        };
      }
      try {
        spec = BoxSpec.fromJson(clean);
      } catch (_) {
        spec = null;
      }
    }
    return BoxReply(
      message: (j['message'] ?? '').toString(),
      questions: questions,
      spec: spec,
      ready: j['ready'] == true && spec != null,
      inputTokens: r.inputTokens,
      outputTokens: r.outputTokens,
      raw: r.text,
      model: model,
    );
  }

  /// One turn of the conversation. [history] is the earlier turns as {role, content} maps (the user's texts, the assistant's JSON);
  /// the photos are sent with this turn only.
  static Future<BoxReply> send({
    required String apiKey,
    required AiModel model,
    required List<Map<String, dynamic>> history,
    required String userText,
    List<Uint8List> photos = const [],
    http.Client? client,
  }) async {
    final r = await callClaude(
      apiKey: apiKey,
      model: model,
      system: systemPrompt,
      schema: schema,
      images: photos,
      captions: [
        for (var i = 0; i < photos.length; i++)
          'Photo ${i + 1} sur ${photos.length} envoyee par l\'utilisateur.'
      ],
      instruction: userText.trim().isEmpty ? '(photos seulement)' : userText,
      history: history,
      client: client,
    );
    return parse(r, model: model);
  }
}
