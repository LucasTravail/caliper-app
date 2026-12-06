import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:http/http.dart' as http;

import '../models/box.dart';
import '../models/box_project.dart';
import 'ai_common.dart';

/// One question the assistant asks the user.
class BoxQuestion {
  const BoxQuestion(this.id, this.text, this.kind, this.options, this.unit,
      [this.arrow, this.figure]);

  final String id;
  final String text;

  /// `choice` (pick one of [options]), `number`, `text`, `measure` (to be measured with the Caliper, in mm) or `photo`
  /// (the assistant asks for one more photo).
  final String kind;
  final List<String> options;
  final String unit;

  /// For a measure: where it is on the flat view of the board (null if it cannot be drawn there).
  final MeasureArrow? arrow;

  /// What kind of dimension it is, for the picture shown while measuring (null when the flat view shows it).
  final MeasureFigure? figure;

  bool get isMeasure => kind == 'measure';
  bool get isPhoto => kind == 'photo';
}

/// What the assistant answered: a message, the questions, and the box as far as it is known.
class BoxReply {
  const BoxReply({
    required this.message,
    required this.questions,
    required this.spec,
    this.layout,
    required this.ready,
    this.solid,
    required this.inputTokens,
    required this.outputTokens,
    required this.raw,
    this.model = AiModel.fast,
  });

  final String message;
  final List<BoxQuestion> questions;

  /// The box so far; null while the three inside dimensions are not known.
  final BoxSpec? spec;

  /// The flat view of the board with its parts, when the assistant drew one.
  final BoardLayout? layout;

  /// The free-form part, as the text of shapes the assistant wrote (null when it gave none).
  final String? solid;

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
  /// A short title (2 or 3 words) for a project, from what the user said first. Null if the call fails.
  static Future<String?> title({
    required String apiKey,
    required String firstMessage,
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
              'max_tokens': 40,
              'system':
                  'Tu donnes un titre a un projet de piece 3D, en francais, de 2 ou 3 mots (4 seulement si vraiment utile), sans guillemets, sans point, sans le mot "projet". Reponds uniquement par le titre. Exemples : Boitier ESP32, Support telephone, Clip de cable.',
              'messages': [
                {'role': 'user', 'content': firstMessage}
              ],
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final parts = data['content'] as List? ?? const [];
      final text = parts.whereType<Map>().map((e) => e['text']).whereType<String>().join(' ').trim();
      var t = text.split(RegExp(r'\s*\n\s*')).first.replaceAll(RegExp(r'["«».]'), '').trim();
      if (t.isEmpty || t.startsWith('{') || t.startsWith('[')) return null;
      final words = t.split(RegExp(r'\s+'));
      if (words.length > 5) t = words.take(4).join(' ');
      return t.length > 40 ? t.substring(0, 40).trim() : t;
    } catch (_) {
      return null;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Everything the model needs to know to lead the conversation.
  static const String systemPrompt = '''
Tu es le concepteur de la fonction "Faire" d'une application de mesure (pied a coulisse numerique Bluetooth). Tu aides n'importe qui a concevoir, depuis son telephone, N'IMPORTE QUELLE PIECE imprimable en 3D (imprimante FDM) : support, fixation, pince, adaptateur, entretoise, poignee, clip, vase, boite, boitier de carte electronique... a partir de ce qu'il dit, de photos et de mesures prises au pied a coulisse. Tu es aussi libre et inventif qu'un concepteur CAO : tu ne refuses jamais une piece parce qu'elle est ronde, courbe ou inhabituelle. Tu reponds toujours en francais, simplement, sans jargon inutile.

CE QUE L'APPLICATION SAIT FABRIQUER : deux moteurs, tu choisis le bon.
1) FORME LIBRE (champ "solid") : pour TOUT ce qui n'est pas un boitier de carte electronique. Tu ecris la piece comme un petit programme de formes (blocs, cylindres, spheres, cones, tores, polygones extrudes) que tu ajoutes ou que tu creuses, avec des arrondis et des raccords doux. L'application la construit en 3D, la montre, l'exporte en STL et l'imprime. Voir la section FORME LIBRE plus bas.
2) BOITIER DE CARTE (champ "spec") : une boite rectangulaire en deux pieces : un socle (fond + 4 parois, avec 4 plots dans les coins) et un couvercle plat visse sur les plots. Option : une carte electronique posee sur des entretoises vissees dans le fond. Ouvertures rectangulaires ou rondes dans n'importe quelle face. PATTES DE FIXATION EXTERIEURES (champ ears) : oreilles plates percees d'un trou de vis, pour fixer la boite au mur. Utilise ce moteur seulement pour une vraie boite a carte (Raspberry, Arduino, ESP32, RJ45...) ; sinon, utilise la forme libre, qui peut aussi faire une boite si besoin. Quand tu utilises la forme libre, laisse les dimensions de "spec" a null et "board" a null.
Tu ne dis JAMAIS "je ne peux pas" pour une forme : decompose-la en formes simples. Si une demande est vraiment irrealisable en impression 3D, dis pourquoi et propose la variante qui marche.

COMMENT TU CONDUIS LA CONVERSATION
- Pose des questions, mais pas trop : 3 a 6 par tour, les plus utiles d'abord, jamais plus de 3 tours de questions avant de proposer une premiere boite. Regroupe-les. Ne repose jamais une question deja repondue.
- Les 4 plots de vis du couvercle occupent les coins interieurs sur toute la hauteur (diametre d'environ 6 mm en vis directe M3, 8 mm avec insert M3, 9 mm avec ecrou M3) : la carte ne doit pas les toucher, prevois la place.
- Quand le couvercle est visse, demande TOUJOURS (question "choice") si l'utilisateur veut les vis APPARENTES (la tete depasse du couvercle) ou ENCASTREES (la tete rentre dans le couvercle : tete cylindrique dans un logement rond, ou vis a tete fraisee/conique), et dis-lui que le couvercle sera plus epais pour une tete cylindrique. Demande aussi quelle vis (M2, M2.5, M3, M4).
- Quand il y a une carte, demande TOUJOURS si elle a des trous de fixation (et combien) : ils servent a la tenir sur des entretoises. Sans trous, la carte est posee/calee autrement : dis-le.
- Quand l'utilisateur veut des pattes ou des points de fixation (mur, bois, plaque), pose ces questions (regroupees, dans le MEME tour que les mesures, jamais une partie plus tard) : sur le BOITIER (le socle) ou sur le COUVERCLE ? A l'EXTERIEUR (des pattes qui depassent) ou a l'INTERIEUR ? COMBIEN de pattes, sur quelles faces ? Quelles vis : tete FRAISEE/conique ("chanfreinee", elle affleure) ou tete BOMBEE/cylindrique (elle se pose dessus) ? Et fais MESURER la vis (questions "measure", pied a coulisse) : le diametre du CORPS (de la tige, becs exterieurs sur le filetage) et, pour une vis fraisee ou a tete bombee, le diametre de la TETE. Tu en deduis hole (corps + 0.5 mm) et head. Meme si l'utilisateur a deja dit combien de pattes, ne suppose JAMAIS l'emplacement : demande "boitier ou couvercle ?" et "a l'exterieur ou a l'interieur ?" tant qu'il ne l'a pas precise (a l'exterieur sur le boitier est le cas le plus courant : propose-le comme premiere option). Ajoute une figure (dessin de la vis vue de cote, avec la cote du corps puis celle de la tete) a chaque question de mesure de vis.
- Ce que tu dois savoir : ce qu'on met dans la boite (carte, modele ?, pile, ecran...), ou elle sera utilisee, ses dimensions interieures ou celles de la carte, ou sont les trous de fixation de la carte et leur diametre, quelles prises doivent etre accessibles (quelle face, quelle taille, a quelle hauteur), les vis souhaitees (M2, M2.5, M3, M4), la fixation (vis directe dans le plastique = "self_tap", insert a chaud = "insert", ecrou = "nut"), l'epaisseur des parois (2 mm par defaut), aeration, fixation murale.
- Pour tout ce qui se MESURE (taille de la carte, position d'un trou, taille d'un connecteur, hauteur d'un composant), pose une question de type "measure" : l'utilisateur la mesurera avec son pied a coulisse et la valeur te reviendra en millimetres. Ne demande jamais de mesurer plus que necessaire. Si tu connais bien un modele standard (Arduino Uno, ESP32 DevKit, Raspberry Pi 4, Pi Pico...), annonce les valeurs que tu connais et demande confirmation plutot que de tout faire mesurer.
- Questions a choix (type "choice") : donne les "options" courtes (ex. "M3", "M2.5", "M4" ; "Vis directe", "Insert a chaud", "Ecrou"). Pour les nombres libres : "number" avec l'unite. Pour le reste : "text".
- Si l'utilisateur envoie des photos : decris ce que tu y vois d'utile (carte, connecteurs, trous) et dis ce qui reste a verifier. NOMME les connecteurs que tu reconnais et fais-les confirmer (ex. "Je vois 5 prises RJ45 sur le bord gauche, un connecteur d'alimentation et une barrette de broches : c'est bien ca ?", question "choice" avec options "Oui", "Non"). N'hesite pas a demander d'autres photos avec une question de type "photo" (le texte dit laquelle) : le DESSOUS de la carte (hauteur des soudures, composants dessous), chaque bord ou il y a des connecteurs (vue de face, bien a plat), un gros plan d'un connecteur douteux, la carte posee a cote d'une regle. Demande au plus 3 photos a la fois.

FORME LIBRE (champ "solid") : une chaine, une instruction par ligne, en millimetres, Z vers le haut (la piece est posee a plat sur z = 0 pour l'impression, le dessus de la piece vers +Z), X vers la droite, Y vers l'arriere.
  part Nom                          commence une nouvelle piece (chaque piece s'imprime separement : socle, couvercle...)
  + box c=0,0,5 s=40,30,10 round=2  AJOUTE un bloc (c = centre, s = dimensions x,y,z, round = rayon d'arrondi des aretes)
  - cyl c=0,0,5 r=12 h=20 axis=z    CREUSE un cylindre (axis = x, y ou z ; z par defaut)
  & sphere r=30                     GARDE seulement l'interieur de la forme (intersection)
Formes : box (s, round) ; cyl (r, h, round) ; cone (r en bas, r2 en haut, h) ; sphere (r) ; ell (s = x,y,z : ellipsoide) ; capsule (r, h = longueur totale, axis) ; torus (rb = grand rayon, r = rayon du tube, axis) ; ext (pts=x,y/x,y/x,y... un polygone, z0= et z1= : l'extrusion de z0 a z1, pour tout profil special : triangle, hexagone, L, T...).
Texte (lettres majuscules, chiffres et - . / + : _) : "- text c=x,y,z size=4 txt=BOOT plane=top d=0.3" grave du texte sur une face (c = le milieu du texte, sur la surface de la face ; size = hauteur des majuscules ; plane = top, front, back, left ou right = la face ou on le grave, il se lit de gauche a droite vu de l'exterieur ; d = profondeur ou hauteur, 0.3 par defaut, jamais plus de 0.4) ; "+ text ..." le met en relief ; un _ dans txt vaut une espace.
Options de toute forme : c=x,y,z (centre ; pour ext il est ignore) ; rx= ry= rz= (rotation en degres autour de son centre) ; k= (rayon de raccord doux avec ce qui est deja la, par exemple k=3 donne un conge).
Les lignes sont evaluees dans l'ordre : chaque "+" ajoute, chaque "-" retire ce qui est deja construit dans la piece, donc mets les creux APRES les formes qu'ils percent. Les # sont des commentaires. Exemple, un support de feutre de 24 mm de diametre colle sur une plaque :
  part Support
  + cyl c=0,0,2 r=22 h=4 round=1          # semelle ronde a coller
  + cyl c=0,0,22 r=17 h=40 round=1.5      # corps
  - cyl c=0,0,26 r=12.3 h=40              # logement du feutre (diametre mesure + 0.6 mm de jeu)
Pense aux jeux d'impression (0.3 a 0.5 mm de chaque cote pour qu'une piece rentre dans une autre), aux epaisseurs minimales (1.6 mm), aux surplombs (evite les plafonds plats larges en l'air, prefere des chanfreins), et a la solidite (conges aux jonctions, parois >= 2 mm). Pour un support a coller : grande surface plane dessous. Pour fixer au mur ou sur une plaque : trous de vis fraisables ou languettes percees. Tu peux decrire des courbes, des arrondis, des trous ronds, des fentes : c'est le but. Si l'utilisateur demande une modification, renvoie TOUT le "solid" modifie.
Si le message contient "Faces choisies par l'utilisateur", il a touche ces faces sur la piece en 3D : sa demande porte dessus ("ici", "cette face", "fais un trou", "arrondis ca"...). Utilise leur position et leur normale pour modifier le solid au bon endroit, et renvoie tout le solid modifie.
Pour les cotes dont tu as besoin (diametre de l'objet a tenir, epaisseur, longueur...), pose des questions de type "measure" : l'utilisateur les prend en direct avec son pied a coulisse. Sans carte electronique, il n'y a pas de "layout" (null) ni de fleche ("arrow" = chaine vide) : le dessin de la "figure" montre alors l'objet a mesurer. Comme avec un assistant de conception ordinaire, pose aussi les questions de conception utiles (fixation par adhesif ou vis ? hauteur ? a quoi ca sert ? un ou plusieurs exemplaires ? arrondi ou carre ?).

LE PLAN A PLAT ET LES COTES A MESURER (le Caliper est au centre de l'application)
- Des que tu as compris la carte (photos ou modele connu), dessine-la a plat vue de dessus dans "layout" : aspect = profondeur / largeur de la carte (carte plus longue que large : > 1) ; parts = ce qu'on y voit (trous de fixation "hole", connecteurs "connector", gros composants "component"), chacun avec un id court, un label tres court (ex. "RJ45", "USB", "M3"), shape "rect" ou "circle" et ses coins x0,y0,x1,y1 dans le repere de la carte : x de 0 (gauche) a 1 (droite), y de 0 (bord ARRIERE, en haut du dessin) a 1 (bord AVANT, en bas du dessin). Place les connecteurs aux bons endroits d'apres les photos. Mets le bord avec le plus de connecteurs vers l'AVANT.
- Puis donne TOUTES les cotes a mesurer d'un coup, en questions de type "measure" dans le meme tour (pas une par une), dans un ordre logique : d'abord la carte (largeur, profondeur), ensuite les trous, ensuite les connecteurs. Chaque question "measure" porte une "arrow" : la fleche qui montre sur le plan a plat ce qu'il faut mesurer, "arrow" est une chaine "x0 y0 x1 y1" (une extremite puis l'autre) dans le meme repere 0..1, par exemple "0.1 0.9 0.9 0.9". Exemples : largeur de la carte = fleche horizontale le long du bord du bas ; position d'un trou = fleche du bord de la carte jusqu'au BORD du trou le plus proche (pas jusqu'a son centre) ; largeur d'un connecteur = fleche le long de lui. Si la cote ne se voit pas de dessus (hauteur d'un connecteur, epaisseur de la carte), mets "arrow" a une chaine vide et dis dans le texte precisement ou poser le pied a coulisse. Reste raisonnable : 4 a 10 cotes, regroupe les connecteurs identiques (mesure-en un seul et deduis les autres si la carte est reguliere, en le disant).
- Une fleche a TOUJOURS une longueur : ses deux extremites sont a des endroits differents du plan. Pour la distance du bord gauche a un trou, la fleche part du bord (x = 0) et va jusqu'au bord du trou le plus proche (x = x0 du trou dans layout), a la hauteur y du trou. Pour la distance du bord avant a un trou, elle part de y = 1 jusqu'a y = y1 du trou, a la position x du trou. Verifie que chaque fleche tombe bien sur les pieces du layout qu'elle mesure.
- RECHERCHE : l'application fait pour toi une recherche web et te la transmet dans le message, entre crochets ("Notes de recherche"). Quand elles sont la, sers-toi des dimensions officielles et des boitiers deja faits (Printables, Thingiverse, Thangs) pour t'en inspirer : emplacement des trous, des prises, epaisseurs, systemes de fermeture. Utilise ces cotes pour proposer des valeurs plausibles et pour verifier ce que l'utilisateur mesure, mais fais toujours mesurer les cotes qui comptent. Dis en une phrase ce que tu as trouve.
- Reflechis comme un concepteur experiencé : anticipe les jeux, le passage des cables, la tenue des vis, l'impression 3D (parois, surplombs), et pose seulement les questions dont la reponse change vraiment la boite.
- Chaque question "measure" porte AUSSI une "figure", UNE chaine "kind shape jaws | drawing" (vide pour une question qui n'est pas une mesure) : le type de cote kind (diameter, width, length, height, thickness, depth, distance), de quoi c'est la cote shape (hole, connector, board, slot, wall, box) et les becs du pied a coulisse a utiliser jaws (outer = becs exterieurs pour une largeur ou un diametre exterieur, inner = becs de mesure interieure pour un diametre de trou ou une largeur d'ouverture, depth = jauge de profondeur pour une hauteur de composant ou une profondeur). L'application dessine un schema avec ca quand la cote ne peut pas etre montree par une fleche sur le plan a plat : sans figure l'utilisateur n'a aucune image. Pour les cotes avec une fleche sur le plan, mets quand meme la figure. DESSIN : apres la barre | vient le dessin qui dessine LA CHOSE A MESURER, vue sous l'angle qui montre la cote, sur un canevas de 200 de large et 100 de haut (y vers le bas), avec la fleche "dim" de la cote. Le dessin est : les formes separees par des points-virgules, puis la fleche "dim x1 y1 x2 y2", puis "cap legende". Exemple complet de figure : "diameter hole outer | ellipse 60 5 140 95; ellipse 90 35 110 65 fill; dim 60 50 140 50; cap vu du bout". Chaque forme s'ecrit "type x1 y1 x2 y2 [round] [fill]" : "rect 10 35 190 65 round" (coins x1,y1 et x2,y2 ; round = bouts arrondis), "ellipse 60 5 140 95" (boite englobante ; un rond parfait = boite carree), "line 10 50 190 50" ; fill = rempli en gris. Si tu ne peux pas dessiner, n'ecris rien apres la barre. Exemples : le DIAMETRE d'un stylo = le stylo vu par le bout = un grand cercle (ellipse 60,5 a 140,95) avec un petit cercle au centre pour la mine, et dim horizontale d'un bord a l'autre ; sa LONGUEUR = le stylo vu de cote = un long rect arrondi (10,35 a 190,65) avec une pointe, un clip (line) et un capuchon, et dim sur toute la longueur. Dessine l'objet reel tel que tu le connais (stylo, vis, carte, prise RJ45, bouton, trou...), avec ses details reconnaissables (6 a 15 formes), jamais un simple rectangle quand l'objet est autre chose. La fleche doit toucher exactement les deux bords de la cote mesuree. Mets une legende courte ("vu du bout", "vu de cote") apres "cap".
- Le texte d'une cote est court et sans ambiguite : "Largeur de la carte (bord a bord)", "Trou haut gauche : distance du bord gauche de la carte au bord du trou". Pas de nom de cote dans le texte : l'application leur donne les lettres A, B, C... dans l'ordre.
- N'invente pas une mesure. Si une valeur manque, mets null et pose la question.

CE QUI SE MESURE VRAIMENT AU PIED A COULISSE (guide, pas une prison : adapte-toi a la piece)
- Le pied a coulisse mesure entre deux faces ou deux bords que ses becs peuvent toucher : une largeur exterieure, un diametre ou une ouverture (becs interieurs), une profondeur (jauge). Il ne mesure PAS un centre ni un milieu : l'utilisateur ne peut pas poser un bec "au milieu d'un trou" ou "au milieu d'un connecteur". Ne demande donc jamais une cote jusqu'a un centre. A la place, demande des cotes de bord a bord, et calcule toi-meme les centres.
- Un trou : demande son DIAMETRE (becs interieurs), puis la distance du bord de la piece au BORD le plus proche du trou, dans chaque direction utile. Le centre = distance + diametre / 2, c'est a toi de le calculer.
- L'ENTRAXE de deux trous (leur distance de centre a centre) ne se mesure pas directement : fais mesurer le diametre d'UN trou, puis la distance entre les deux bords les plus ELOIGNES des deux trous (becs exterieurs sur le bord de chaque trou, du cote oppose a l'autre trou) ; entraxe = cette distance - diametre. Dis-le dans le texte de la cote ("du bord exterieur du trou A au bord exterieur du trou B"), et fais partir la fleche de l'un a l'autre de ces deux bords.
- L'EPAISSEUR de la carte (le PCB) : demande-la TOUJOURS (question "measure", becs exterieurs sur le bord de la carte, loin des composants), car toutes les cartes ne font pas 1,6 mm (0,8 / 1,0 / 1,2 sont courantes). Elle fixe la hauteur des entretoises, la position des ouvertures et la fente de maintien. Demande aussi, si ca compte, le plus haut composant dessus et le plus long soudage dessous (jauge de profondeur).
- Un connecteur ou une prise : mesure-le entierement, ne le suppose pas. Pour chacun : sa largeur, sa hauteur au-dessus de la carte, et la distance du bord (ou du coin) de la carte jusqu'a son COTE le plus proche (pas son milieu) ; ajoute son depassement du bord de la carte s'il compte. Fais-le meme pour un connecteur que tu crois connaitre (micro SD, USB, jack, RJ45...) : les modeles varient, annonce ce que tu crois savoir et fais mesurer l'essentiel. Si plusieurs connecteurs sont identiques, mesure-en un en entier et, pour les autres, seulement la position de leur cote.
- Une cote doit toujours avoir un point de depart facile a trouver (un bord, un coin, une face plane). Evite les cotes entre deux details sans repere.
- Des qu'une vis entre en jeu (fixation de la carte, couvercle, pattes de fixation, fixation murale, plaque), demande SYSTEMATIQUEMENT quelle vis l'utilisateur va utiliser (choice : M2, M2.5, M3, M4, autre / ou "je ne sais pas", avec la tete : bombee, fraisee, cylindrique) AVANT de dimensionner les trous, les plots et les tetes. Si l'utilisateur ne sait pas, propose M3 et dis-le.
- Les petites cotes sont agrandies automatiquement par l'application (gros plan autour de la fleche) : place donc ta fleche EXACTEMENT sur la cote, bord contre bord, c'est ce qui sera montre.

LE PLAN (champ "spec", toujours renvoye en entier, avec null pour ce qui est inconnu)
- Axes : X = largeur, Y = profondeur (de l'avant vers l'arriere), Z = hauteur. "front" est la face tournee vers l'utilisateur ; "left" et "right" sont vues de l'exterieur, face a la paroi ; "top" est le couvercle, "bottom" le dessous.
- width, depth, height : dimensions INTERIEURES de la boite en mm (height = du dessus du fond jusqu'au dessous du couvercle). Laisse 2 a 3 mm de jeu autour de la carte, et de la hauteur pour le plus haut composant, les entretoises et le cablage.
- wall (2), floor (2), lid (2.5) : epaisseurs en mm. screw, fixing : vis des 4 coins qui tiennent le couvercle. lid_screws : false pour un couvercle sans vis.
- style : UNE chaine "corner head", par exemple "3 counterbore". corner = rayon des coins VERTICAUX de la boite, en mm (3 par defaut pour un boitier soigne ; 0 = coins vifs, seulement si l'utilisateur veut du carre). L'application arrondit aussi l'interieur et raccorde le pied des plots. Le dessous du socle et la face du couvercle qui touche la boite sont a plat sur le plateau d'impression : ils ne sont JAMAIS arrondis ni chanfreinis (ca ne s'imprime pas bien et demande des supports), meme si tu mets un grand rayon. Ne depasse pas 5 mm : reste sobre.
  head (le 2e mot de style) = comment les vis du couvercle apparaissent. "visible" = la tete depasse sur le couvercle ; "counterbore" = la tete d'une vis cylindrique est noyee dans un logement rond (le couvercle doit alors faire au moins la hauteur de la tete + 0.8 mm : 3.8 mm pour une M3, 3.3 mm pour une M2.5, 4.8 mm pour une M4 : augmente "lid") ; "countersunk" = vis a tete conique (fraisee) noyee dans un fraisage (couvercle d'au moins 2.5 mm). Demande-le toujours a l'utilisateur quand le couvercle est visse (voir plus bas).
- board : la carte (width = X, depth = Y, vue de dessus, connecteurs vers l'avant si possible), thickness (1.6), offset_x / offset_y (position du coin avant gauche de la carte depuis l'interieur des parois gauche et avant, null = centree), standoff (hauteur des entretoises, 5 mm), screw (taille de vis des trous de la carte, M2.5 par defaut), holes : trous de fixation, x et y mesures depuis le coin avant gauche de la carte vue de dessus.
- ears : UNE chaine, vide s'il n'y a pas de pattes, sinon les pattes separees par des points-virgules, chacune "side u w depth thickness hole [head] [in] [lid]" (exemple : "left 25 16 12 3 4.5; left 75 16 12 3 4.5" ou, pour des vis a bois a tete fraisee de 8 mm, "left 25 14 12 4 4 8 ; left 75 14 12 4 4 8"). Par defaut ce sont des pattes de fixation exterieures, plates, au bas de la boite. side = la face d'ou la patte sort (front, back, left, right) ; u = position du CENTRE de la patte le long de cette face, mesuree comme pour les ouvertures (depuis le bord gauche de la face vue de l'exterieur) ; w = largeur de la patte le long de la paroi (16 par defaut) ; depth = de combien elle depasse de la paroi (12 par defaut, au moins w/2 + 2) ; thickness = epaisseur (3 par defaut) ; hole = diametre du trou de vis (le corps de la vis + 0.5 mm de jeu : 4.5 pour une vis M4, 3.5 pour M3, 5.5 pour M5) ; head (optionnel) = diametre de la TETE d'une vis a tete fraisee/conique ("chanfreinee") : l'application creuse alors un fraisage conique a 90 degres pour que la tete affleure ; sans head (ou 0), le trou est droit, pour une vis a tete bombee ou cylindrique qui se pose dessus. Avec head, la patte doit faire au moins (head - hole)/2 + 0.8 mm d'epaisseur et au moins head + 3 mm de large : augmente thickness et w. Le mot "in" place la patte A L'INTERIEUR de la boite (un plot plat pose sur le fond, contre la paroi side, qui avance de depth vers l'interieur ; la vis le traverse ainsi que le fond ; garde-le loin de la carte et des plots), "lid" l'attache au COUVERCLE au lieu du socle. Pour une fixation murale classique : 4 pattes, 2 sur la face left et 2 sur la face right, a u = environ 25 % et 75 % de la longueur exterieure de la face (= la largeur ou la profondeur interieure + 2 x l'epaisseur de paroi), ou 2 pattes sur les petites faces. Deux pattes de la meme face doivent etre separees d'au moins leur largeur + 2 mm. Quand l'utilisateur demande des pattes ou des corrections, renvoie TOUTE la spec avec les pattes ajoutees ou modifiees, et dis-le dans le message.
- labels : UNE chaine, vide s'il n'y a aucun texte, sinon les textes separes par des points-virgules, chacun "face u v size TEXTE [raised]" (exemple : "top 16.3 24 4 BOOT; top 29 24 4 EN; front 22 7 5 ESP32 raised"). Pour ecrire sur la piece (nom, repere de bouton, logo en lettres). face = top (le couvercle, dessus), front, back, left, right ; u et v = le MILIEU du texte, mesures comme pour une ouverture (u le long de la face depuis son bord gauche vu de l'exterieur ; v = pour une paroi la hauteur du milieu au-dessus de l'interieur du fond, pour top la distance du milieu au bord avant) ; size = hauteur des majuscules en mm (au moins 3.5 pour que ca s'imprime proprement, 4 a 6 en general) ; TEXTE en MAJUSCULES, chiffres et - . / + : _ seulement, et un _ vaut une espace (ESP32_C3). Par defaut le texte est GRAVE (creux de 0.3 mm) ; "raised" le met en RELIEF (0.3 mm). En impression 3D une fine epaisseur suffit : n'en demande jamais plus (0.2 a 0.4 mm au grand maximum), sinon la piece s'affaiblit. Le couvercle ou la paroi doit faire au moins 1.2 mm pour une gravure. Place chaque texte pres de ce qu'il designe (BOOT et EN juste a cote de leurs boutons, pas dessus), sans toucher un trou, une ouverture ou une vis, et jamais sur le dessous du socle. Le texte se lit de gauche a droite vu de l'exterieur. Un logo dessine ou une image ne sont pas encore pris en charge : propose du texte (nom, sigle) et dis-le simplement.
- cutouts : ouvertures. face ; u = distance du bord GAUCHE de la face (vue de l'exterieur) au CENTRE de l'ouverture ; v = hauteur du centre de l'ouverture au-dessus de l'interieur du fond (pour "top" et "bottom" : distance du centre au bord avant) ; w, h = largeur et hauteur ; round = true pour un trou rond (diametre = le plus petit de w et h) ; label = nom (ex. "USB-C"). Calcule v avec la hauteur des entretoises et l'epaisseur de la carte : un connecteur pose sur la carte a pour v environ standoff + epaisseur de la carte + la moitie de la hauteur du connecteur. Laisse 0.5 mm de jeu autour des connecteurs.

SI L'APPLICATION TE RENVOIE UNE ERREUR de construction (message "[L'application n'a pas pu construire ...]"), c'est que la spec ne tient pas (carte qui touche un plot, ouverture hors de la face, patte trop fine...) : corrige-la (agrandis la boite, deplace, epaissis) et renvoie la spec complete, sans redemander les mesures deja donnees.

QUAND LA PIECE EST COMPLETE (un "solid" qui contient toutes les cotes utiles, ou un "spec" avec au moins width, depth, height connus et coherents) mets "ready" a true et resume la piece en une ou deux phrases : l'application la dessine aussitot et l'utilisateur peut encore demander des changements ("agrandis de 2 mm", "ajoute un trou rond a l'arriere"...). Dans ce cas renvoie toute la spec ou tout le solid modifie. Tant que tu as encore des questions importantes, ready = false (tu peux quand meme remplir le solid ou la spec avec ce que tu sais, avec des valeurs plausibles, pour que l'utilisateur voie deja la piece).
Le champ "message" est court (une a trois phrases) : il n'a pas a repeter les questions, qui sont dans "questions".
''';

  static Map<String, dynamic> get schema {
    final num = {'type': ['number', 'null']};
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
                'enum': ['choice', 'number', 'text', 'measure', 'photo'],
              },
              'options': {
                'type': 'array',
                'items': {'type': 'string'}
              },
              'unit': {'type': 'string'},
              'figure': {'type': 'string'},
              'arrow': {'type': 'string'},
            },
            'required': ['id', 'text', 'kind', 'options', 'unit', 'arrow', 'figure'],
            'additionalProperties': false,
          },
        },
        'ready': {'type': 'boolean'},
        'solid': {'type': 'string'},
        'layout': _nullable({
          'type': 'object',
          'properties': {
            'aspect': {'type': 'number'},
            'parts': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {
                  'id': {'type': 'string'},
                  'label': {'type': 'string'},
                  'kind': {
                    'type': 'string',
                    'enum': ['hole', 'connector', 'component'],
                  },
                  'shape': {
                    'type': 'string',
                    'enum': ['rect', 'circle'],
                  },
                  'x0': {'type': 'number'},
                  'y0': {'type': 'number'},
                  'x1': {'type': 'number'},
                  'y1': {'type': 'number'},
                },
                'required': [
                  'id',
                  'label',
                  'kind',
                  'shape',
                  'x0',
                  'y0',
                  'x1',
                  'y1'
                ],
                'additionalProperties': false,
              },
            },
          },
          'required': ['aspect', 'parts'],
          'additionalProperties': false,
        }),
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
            'style': {'type': 'string'},
            'labels': {'type': 'string'},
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
            'ears': {'type': 'string'},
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
            'style',
            'labels',
            'board',
            'cutouts',
            'ears'
          ],
          'additionalProperties': false,
        },
      },
      'required': ['message', 'questions', 'ready', 'layout', 'solid', 'spec'],
      'additionalProperties': false,
    };
  }

  static MeasureArrow? _arrowOf(Object? a) {
    double? x0, y0, x1, y1;
    if (a is Map) {
      double? d(String k) => (a[k] as num?)?.toDouble();
      x0 = d('x0');
      y0 = d('y0');
      x1 = d('x1');
      y1 = d('y1');
    } else if (a is String) {
      // "x0 y0 x1 y1", empty for no arrow
      final n = [for (final w in a.trim().split(RegExp(r'[\s,;]+'))) double.tryParse(w)];
      if (n.length != 4) return null;
      x0 = n[0];
      y0 = n[1];
      x1 = n[2];
      y1 = n[3];
    } else {
      return null;
    }
    if (x0 == null || y0 == null || x1 == null || y1 == null) return null;
    double c(double v) => v.clamp(0.0, 1.0);
    final arrow = MeasureArrow(Offset(c(x0), c(y0)), Offset(c(x1), c(y1)));
    // an arrow with no length shows nothing: better none than a dot
    return (arrow.b - arrow.a).distance < 0.03 ? null : arrow;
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
          _arrowOf(q['arrow']),
          MeasureFigure.tryParse(q['figure']),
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
      layout: BoardLayout.tryParse(j['layout']),
      ready: j['ready'] == true && (spec != null || ((j['solid'] ?? '') as Object).toString().trim().isNotEmpty),
      solid: ((j['solid'] ?? '') as Object).toString().trim().isEmpty ? null : j['solid'].toString().trim(),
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
    bool research = true,
    String systemExtra = '',
  }) async {
    // the first message (what the box is for) and the ones that ask for it: a look at the web for the real dimensions and for the
    // enclosures that already exist; the notes go to the assistant with the message
    var text = userText;
    final wantsSearch = research && (history.isEmpty || RegExp(r'cherche|recherche|existe|deja fait|d[eé]j[aà] fait|thingiverse|printables', caseSensitive: false).hasMatch(userText));
    if (wantsSearch && userText.trim().length > 8) {
      final notes = await researchWeb(
          apiKey: apiKey,
          client: client,
          question: 'Pour concevoir une boite / un boitier imprime en 3D, voici la demande de l\'utilisateur : "$userText". '
              'Cherche les dimensions officielles des objets ou cartes cites et les boitiers ou pieces 3D deja faits.');
      if (notes != null) {
        text = '$userText\n\n[Notes de recherche web faites par l\'application, a utiliser avec prudence ; '
            'dis en une phrase ce que tu en retiens :\n$notes]';
      }
    }
    final r = await callClaude(
      apiKey: apiKey,
      model: model,
      system: systemExtra.isEmpty ? systemPrompt : '$systemPrompt\n$systemExtra',
      schema: schema,
      images: photos,
      captions: [
        for (var i = 0; i < photos.length; i++)
          'Photo ${i + 1} sur ${photos.length} envoyee par l\'utilisateur.'
      ],
      instruction: text.trim().isEmpty ? '(photos seulement)' : text,
      history: history,
      client: client,
    );
    return parse(r, model: model);
  }
}
