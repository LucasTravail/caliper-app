import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:http/http.dart' as http;

import 'ai_common.dart';
import 'plate_vision.dart';

enum GearPhotoType {
  spur,
  helical,
  bevel,
  wormWheel,
  worm,
  rack,
  internal,
  other
}

/// What the model saw on one photo, before drawing any conclusion.
class PhotoObservation {
  const PhotoObservation({
    required this.photo,
    required this.view,
    required this.usable,
    required this.problem,
    required this.slanted,
    required this.visibleTeeth,
    required this.visibleFraction,
  });

  /// Number of the photo, from 1.
  final int photo;

  /// "face", "side", "oblique" or "other".
  final String view;
  final bool usable;

  /// What is wrong with the photo (blurry, too dark, cut...), empty if nothing.
  final String problem;

  /// Are the tooth edges slanted to the axis on this photo: "yes", "no" or "unclear".
  final String slanted;
  final int visibleTeeth;

  /// Part of the circumference that can be seen, 0 to 1.
  final double visibleFraction;

  factory PhotoObservation.fromJson(Map<String, dynamic> j) => PhotoObservation(
        photo: (j['photo'] as num?)?.toInt() ?? 0,
        view: (j['view'] as String?) ?? 'other',
        usable: j['usable'] != false,
        problem: (j['problem'] as String?) ?? '',
        slanted: (j['tooth_lines_slanted'] as String?) ?? 'unclear',
        visibleTeeth: (j['visible_teeth'] as num?)?.toInt() ?? 0,
        visibleFraction: ((j['visible_fraction'] as num?)?.toDouble() ?? 0)
            .clamp(0, 1)
            .toDouble(),
      );
}

/// A tooth the model pointed at: a photo and a position on it (0..1, x to the right, y downwards).
class ToothPoint {
  const ToothPoint(this.photo, this.at);

  final int photo;
  final Offset at;
}

/// What the vision model saw on the photos of a gear. Nothing here is a measure: the module and the sizes come from the
/// caliper afterwards. The tooth count is the weak point of vision models, so the model points at every tooth it counts
/// (the app draws them on the photo for the user to check) and flags its confidence.
class GearPhotoInfo {
  const GearPhotoInfo({
    required this.type,
    required this.teeth,
    required this.confidence,
    required this.helixHand,
    required this.helixAngleGuess,
    required this.helicalEvidence,
    required this.hasHub,
    required this.hasKeyway,
    required this.notes,
    this.observations = const [],
    this.points = const [],
  });

  final GearPhotoType type;

  /// Number of teeth counted on the photos, 0 if it could not count.
  final int teeth;

  /// "high", "medium" or "low".
  final String confidence;

  /// "right", "left" or "unknown".
  final String helixHand;

  /// Rough helix angle read on the photos (degrees), 0 if not helical or unknown. Only a hint.
  final double helixAngleGuess;

  /// What made the model decide helical / straight (one sentence).
  final String helicalEvidence;
  final bool hasHub;
  final bool hasKeyway;
  final String notes;
  final List<PhotoObservation> observations;
  final List<ToothPoint> points;

  bool get helical => type == GearPhotoType.helical;

  /// The photos that cannot be used, with what is wrong: the user should retake them.
  List<PhotoObservation> get unusable => [
        for (final o in observations)
          if (!o.usable) o
      ];

  /// The photo on which the teeth were pointed (the one holding most points), or 0 if none.
  int get countedPhoto {
    final n = <int, int>{};
    for (final p in points) {
      n[p.photo] = (n[p.photo] ?? 0) + 1;
    }
    if (n.isEmpty) return 0;
    return n.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  factory GearPhotoInfo.fromJson(Map<String, dynamic> j) {
    if (j['gear_found'] != true)
      throw const FormatException('Aucun pignon reconnu sur les photos.');
    final t = switch (j['gear_type']) {
      'spur' => GearPhotoType.spur,
      'helical' => GearPhotoType.helical,
      'bevel' => GearPhotoType.bevel,
      'worm_wheel' => GearPhotoType.wormWheel,
      'worm' => GearPhotoType.worm,
      'rack' => GearPhotoType.rack,
      'internal' => GearPhotoType.internal,
      _ => GearPhotoType.other,
    };
    return GearPhotoInfo(
      type: t,
      teeth: ((j['teeth_count'] as num?)?.toInt() ?? 0).clamp(0, 400),
      confidence: (j['teeth_confidence'] as String?) ?? 'low',
      helixHand: (j['helix_hand'] as String?) ?? 'unknown',
      helixAngleGuess: ((j['helix_angle_guess_deg'] as num?)?.toDouble() ?? 0)
          .clamp(0, 60)
          .toDouble(),
      helicalEvidence: (j['helical_evidence'] as String?) ?? '',
      hasHub: j['has_hub'] == true,
      hasKeyway: j['has_keyway'] == true,
      notes: (j['notes'] as String?) ?? '',
      observations: [
        for (final o in (j['photo_observations'] as List? ?? const []))
          PhotoObservation.fromJson(o as Map<String, dynamic>),
      ],
      points: [
        for (final p in (j['tooth_points'] as List? ?? const []))
          ToothPoint(
              (p['photo'] as num?)?.toInt() ?? 0,
              Offset(((p['x'] as num?)?.toDouble() ?? 0).clamp(0, 1).toDouble(),
                  ((p['y'] as num?)?.toDouble() ?? 0).clamp(0, 1).toDouble())),
      ],
    );
  }
}

class GearAnalysis {
  const GearAnalysis(this.info, this.inputTokens, this.outputTokens,
      {this.model = AiModel.standard, this.photos = 1});

  final GearPhotoInfo info;
  final int inputTokens;
  final int outputTokens;
  final AiModel model;
  final int photos;

  double get costUsd => model.cost(inputTokens, outputTokens);
}

/// Sends the photos of a gear to Claude (same plain HTTPS call and same key as [PlateVision]).
class GearVision {
  /// What each photo should show, in order. The first three are required; they let the model see the front (to count the
  /// teeth), the side (to see whether the teeth are slanted) and the whole part.
  static const List<String> photoGuide = [
    'de face (l\'axe pointe vers l\'objectif, on voit toutes les dents)',
    'de cote, a plat (on voit la tranche : l\'inclinaison des dents)',
    'en biais, a 45 degres (face et tranche ensemble, avec le moyeu s\'il y en a un)',
    'autre angle (de l\'autre cote, ou le moyeu, ou la rainure de clavette)',
    'autre angle',
    'autre angle',
  ];

  static const String _system =
      'Tu analyses des photos d\'UN SEUL pignon (roue dentee mecanique) prises sous plusieurs angles. L\'utilisateur les a prises '
      'dans cet ordre : de face, de cote, en biais, puis autres, mais il peut s\'etre trompe : determine toi-meme ce que montre chaque photo. '
      'Tu ne donnes aucune dimension. Croise les photos. Procede dans cet ordre.\n'
      '1) photo_observations : une entree par photo. view = "face" (on regarde dans l\'axe, on voit le disque dente), "side" (on voit la '
      'tranche : le cylindre vu de cote), "oblique" (les deux a la fois) ou "other". usable = false si la photo est trop floue, trop '
      'sombre, coupee ou ne montre pas assez le pignon, et dans ce cas explique dans problem. tooth_lines_slanted : regarde les aretes '
      'des dents sur la tranche (photo "side" ou "oblique") : "no" si elles sont DROITES et PARALLELES a l\'axe du pignon, "yes" si elles '
      'sont OBLIQUES (inclinees d\'une face a l\'autre, souvent 10 a 30 degres), "unclear" si tu ne peux pas le voir. '
      'visible_teeth et visible_fraction : combien de dents sont visibles sur cette photo et quelle part du pourtour.\n'
      '2) gear_type : "spur" = denture droite, "helical" = dents inclinees (helicoidal), "bevel" = pignon conique, '
      '"worm_wheel" = roue de vis sans fin, "worm" = la vis sans fin, "rack" = cremaillere, "internal" = denture interieure, '
      '"other" sinon. Droit ou helicoidal se decide UNIQUEMENT avec les observations tooth_lines_slanted : "helical" si au moins une '
      'photo exploitable montre des aretes obliques ; "spur" seulement si une photo de tranche exploitable les montre paralleles a l\'axe '
      'et qu\'aucune ne montre d\'inclinaison. Sur une vue de face seule, un helicoidal ressemble a un droit : ne conclus jamais '
      '"spur" sans vue de tranche. Si rien n\'est visible, prends le plus probable et dis-le dans notes. Ecris dans helical_evidence '
      'ce que tu as vu (quelle photo, quelles aretes).\n'
      '3) tooth_points : sur la photo de FACE la plus nette, mets un point au SOMMET de chaque dent visible, une par une en tournant '
      'dans le sens horaire a partir de la dent la plus haute. x et y entre 0 et 1 (x vers la droite, y vers le bas, par rapport a '
      'l\'image entiere), photo = numero de la photo. Ne saute aucune dent et n\'en compte aucune deux fois.\n'
      '4) teeth_count : le nombre TOTAL de dents du pignon. Il est egal au nombre de tooth_points si tout le pourtour est visible. '
      'Si une partie est cachee (moyeu, angle), ajoute les dents cachees en utilisant visible_fraction et le pas regulier, et verifie '
      'avec les autres photos. 0 si tu ne peux vraiment pas compter. teeth_confidence : "high" seulement si tout le pourtour est '
      'visible et que tu as compte sans doute, "medium" si une marge de 1 ou 2 dents est possible, "low" sinon.\n'
      '5) helix_hand : sens de l\'helice (right / left) si helicoidal et visible, sinon "unknown". helix_angle_guess_deg : angle '
      'approximatif (0 si droit ou inconnu).\n'
      '6) has_hub : true s\'il y a un moyeu, c\'est-a-dire une partie cylindrique SANS dents qui depasse du disque dente (prolongement '
      'pour plus de surface de contact avec l\'arbre). has_keyway : true si tu vois une rainure de clavette dans l\'alesage.\n'
      '7) Si tu ne vois pas de pignon, gear_found = false. notes : une phrase en francais seulement si quelque chose est incertain.';

  static const Map<String, dynamic> _schema = {
    'type': 'object',
    // the order of the properties is the order of the answer: the observations come first, the conclusions after
    'properties': {
      'gear_found': {'type': 'boolean'},
      'photo_observations': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'photo': {'type': 'integer'},
            'view': {
              'type': 'string',
              'enum': ['face', 'side', 'oblique', 'other'],
            },
            'usable': {'type': 'boolean'},
            'problem': {'type': 'string'},
            'tooth_lines_slanted': {
              'type': 'string',
              'enum': ['yes', 'no', 'unclear'],
            },
            'visible_teeth': {'type': 'integer'},
            'visible_fraction': {'type': 'number'},
          },
          'required': [
            'photo',
            'view',
            'usable',
            'problem',
            'tooth_lines_slanted',
            'visible_teeth',
            'visible_fraction'
          ],
          'additionalProperties': false,
        },
      },
      'helical_evidence': {'type': 'string'},
      'gear_type': {
        'type': 'string',
        'enum': [
          'spur',
          'helical',
          'bevel',
          'worm_wheel',
          'worm',
          'rack',
          'internal',
          'other'
        ],
      },
      'tooth_points': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'photo': {'type': 'integer'},
            'x': {'type': 'number'},
            'y': {'type': 'number'},
          },
          'required': ['photo', 'x', 'y'],
          'additionalProperties': false,
        },
      },
      'teeth_count': {'type': 'integer'},
      'teeth_confidence': {
        'type': 'string',
        'enum': ['high', 'medium', 'low'],
      },
      'helix_hand': {
        'type': 'string',
        'enum': ['right', 'left', 'unknown'],
      },
      'helix_angle_guess_deg': {'type': 'number'},
      'has_hub': {'type': 'boolean'},
      'has_keyway': {'type': 'boolean'},
      'notes': {'type': 'string'},
    },
    'required': [
      'gear_found',
      'photo_observations',
      'helical_evidence',
      'gear_type',
      'tooth_points',
      'teeth_count',
      'teeth_confidence',
      'helix_hand',
      'helix_angle_guess_deg',
      'has_hub',
      'has_keyway',
      'notes',
    ],
    'additionalProperties': false,
  };

  /// [photos]: 3 to 6 photos of the same gear, in the order of [photoGuide].
  static Future<GearAnalysis> analyze(List<Uint8List> photos, String apiKey,
      {AiModel model = AiModel.maximum, http.Client? client}) async {
    final r = await callClaude(
      apiKey: apiKey,
      model: model,
      system: _system,
      schema: _schema,
      images: photos,
      captions: [
        for (var i = 0; i < photos.length; i++)
          'Photo ${i + 1} sur ${photos.length} (prise pour montrer : ${photoGuide[i.clamp(0, photoGuide.length - 1)]}).',
      ],
      instruction: 'Analyse ce pignon a partir de ces ${photos.length} photos.',
      client: client,
    );
    return _build(r, model, photos.length);
  }

  /// Turns an HTTP answer of the Messages API into a [GearAnalysis]. Separate so it can be tested.
  static GearAnalysis parseResponse(int status, String body,
          {AiModel model = AiModel.standard, int photos = 1}) =>
      _build(parseReply(status, body), model, photos);

  static GearAnalysis _build(AiReply r, AiModel model, int photos) {
    try {
      return GearAnalysis(
          GearPhotoInfo.fromJson(jsonDecode(r.text) as Map<String, dynamic>),
          r.inputTokens,
          r.outputTokens,
          model: model,
          photos: photos);
    } on FormatException catch (e) {
      throw PlateVisionException(e.message);
    } on TypeError {
      throw PlateVisionException('Reponse de l\'IA inattendue : reessayez.');
    }
  }
}
