import 'dart:math' as math;

/// A dimension to measure with the Caliper for a family of parts.
class CatField {
  const CatField(this.key, this.title, this.how,
      {this.tol = 0.3, this.divisor = 1, this.matches = true});

  /// Short name used in the data (`id`, `cs`, `pitch`...).
  final String key;
  final String title;
  final String how;

  /// How far (mm) a catalogue value may be from the measure and still count.
  final double tol;

  /// The measure is divided by this (a pitch measured over 10 teeth is divided by 10).
  final double divisor;

  /// False: the value is only reported, it does not select the reference (a belt's width).
  final bool matches;
}

/// One catalogue reference: its name, a line of detail, and its dimensions in mm (by field key).
class CatEntry {
  const CatEntry(this.ref, this.detail, this.v);
  final String ref;
  final String detail;
  final Map<String, double> v;
}

/// A family inside a kind of part (O-ring / lip seal, toothed belt / V-belt...): what to measure and the references.
class CatVariant {
  const CatVariant(
      {required this.id,
      required this.title,
      required this.hint,
      required this.fields,
      required this.entries});

  final String id;
  final String title;
  final String hint;
  final List<CatField> fields;
  final List<CatEntry> entries;
}

/// A reference and how far it is from what was measured.
class CatMatch {
  const CatMatch(this.entry, this.error);
  final CatEntry entry;

  /// Sum of the differences over the matching fields, in mm.
  final double error;
}

/// The references that agree with every matching measure within its tolerance, best first.
/// [measured] holds the values already divided by the field's divisor.
List<CatMatch> findEntries(CatVariant variant, Map<String, double> measured) {
  final out = <CatMatch>[];
  for (final e in variant.entries) {
    var err = 0.0, used = 0, ok = true;
    for (final f in variant.fields) {
      final m = measured[f.key];
      final c = e.v[f.key];
      if (m == null || c == null || !f.matches) continue;
      final d = (m - c).abs();
      if (d > f.tol) {
        ok = false;
        break;
      }
      err += d;
      used++;
    }
    if (ok && used > 0) out.add(CatMatch(e, err));
  }
  out.sort((a, b) => a.error.compareTo(b.error));
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// O-rings (metric sizes in common use: inside diameter x cross-section)

CatVariant _oRings() {
  final sizes = <double, List<double>>{
    1.0: [2, 3, 4, 5, 6, 7, 8],
    1.5: [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20],
    2.0: [
      3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 22, 24,
      25, //
      26, 28, 30, 32, 34, 36, 38, 40
    ],
    2.5: [
      5, 6, 7, 8, 9, 10, 12, 14, 15, 16, 18, 20, 22, 24, 25, 26, 28, 30, 32,
      35, //
      38, 40, 42, 45, 48, 50
    ],
    3.0: [
      8, 10, 12, 14, 15, 16, 18, 20, 22, 24, 25, 26, 28, 30, 32, 34, 35, 36,
      38, //
      40, 42, 44, 45, 48, 50, 52, 55, 60, 65, 70, 75, 80
    ],
    3.5: [
      10, 12, 14, 15, 16, 18, 20, 22, 24, 25, 26, 28, 30, 32, 34, 35, 36, 38,
      40, //
      42, 45, 48, 50, 52, 55, 58, 60, 65, 70, 75, 80, 85, 90, 95, 100
    ],
    4.0: [
      20, 22, 25, 28, 30, 32, 35, 38, 40, 42, 45, 48, 50, 55, 60, 65, 70, 75,
      80, //
      85, 90, 95, 100, 110, 120, 130
    ],
    5.0: [
      30,
      35,
      40,
      45,
      50,
      55,
      60,
      65,
      70,
      75,
      80,
      90,
      100,
      110,
      120,
      130,
      140,
      150
    ],
  };
  String n(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  return CatVariant(
    id: 'oring',
    title: 'Joint torique',
    hint: 'Diametre interieur et section du joint, au repos.',
    fields: const [
      CatField('id', 'Diametre interieur',
          'Becs de mesure interieure dans l\'anneau, sans l\'etirer. Cherchez la valeur maximale.',
          tol: 0.5),
      CatField('cs', 'Section (epaisseur du tore)',
          'Grands becs autour du fil du joint, sans l\'ecraser.',
          tol: 0.2),
    ],
    entries: [
      for (final e in sizes.entries)
        for (final id in e.value)
          CatEntry(
              '${n(id.toDouble())} x ${n(e.key)}',
              'Joint torique, diametre interieur ${n(id.toDouble())} mm, section ${n(e.key)} mm',
              {
                'id': id.toDouble(),
                'cs': e.key,
              }),
    ],
  );
}

// ---------------------------------------------------------------------------------------------------------------
// Lip seals (shaft seals), the sizes of DIN 3760 / ISO 6194 in common use: shaft x housing x width

CatVariant _lipSeals() {
  const list = <List<double>>[
    [6, 16, 7], [8, 16, 7], [8, 22, 7], [10, 22, 7], [12, 22, 7],
    [12, 24, 7], //
    [15, 28, 7], [15, 30, 7], [16, 28, 7], [17, 30, 7], [18, 30, 7],
    [20, 30, 7],
    [20, 35, 7], [22, 35, 7], [25, 35, 7], [25, 40, 7], [28, 40, 7],
    [30, 42, 7],
    [30, 47, 7], [32, 47, 7], [35, 47, 7], [35, 52, 7], [40, 52, 7],
    [40, 55, 8],
    [45, 62, 8], [50, 65, 8], [50, 72, 8], [55, 72, 8], [60, 80, 8],
    [65, 85, 10],
    [70, 90, 10], [75, 100, 10], [80, 100, 10],
  ];
  String n(double v) => v.toStringAsFixed(0);
  return CatVariant(
    id: 'lip',
    title: 'Joint a levre (spi)',
    hint: 'Arbre, logement et largeur du joint.',
    fields: const [
      CatField('d', 'Diametre interieur (arbre)',
          'Becs de mesure interieure dans le joint, du bord de la levre d\'un cote a l\'autre.',
          tol: 0.4),
      CatField('D', 'Diametre exterieur',
          'Grands becs autour du joint, sur le metal ou le caoutchouc exterieur.',
          tol: 0.4),
      CatField('B', 'Largeur', 'Grands becs sur les deux faces du joint.',
          tol: 0.4),
    ],
    entries: [
      for (final s in list)
        CatEntry(
            '${n(s[0])} x ${n(s[1])} x ${n(s[2])}',
            'Joint a levre, arbre ${n(s[0])}, logement ${n(s[1])}, largeur ${n(s[2])} mm',
            {'d': s[0], 'D': s[1], 'B': s[2]}),
    ],
  );
}

/// Seals: O-rings and lip seals.
const List<String> sealVariantIds = ['oring', 'lip'];
final List<CatVariant> sealVariants = [_oRings(), _lipSeals()];

// ---------------------------------------------------------------------------------------------------------------
// Belts

const CatField _pitch10 = CatField('pitch', 'Pas (mesure sur 10 dents)',
    'Becs sur 10 dents : du meme flanc de la 1re dent au meme flanc de la 11e. L\'application divise par 10.',
    tol: 0.12, divisor: 10);

CatVariant _toothedBelts() {
  const list = <List<Object>>[
    ['MXL', 2.032, 1.14, '3,2 / 4,8 / 6,4'],
    ['XL', 5.08, 2.3, '6,4 / 9,5 / 12,7'],
    ['L', 9.525, 3.6, '12,7 / 19,1 / 25,4'],
    ['H', 12.7, 4.3, '19,1 / 25,4 / 38,1'],
    ['T2.5', 2.5, 1.3, '4 / 6 / 10'],
    ['T5', 5.0, 2.2, '6 / 10 / 16 / 25'],
    ['T10', 10.0, 4.5, '16 / 25 / 32 / 50'],
    ['AT5', 5.0, 2.7, '10 / 16 / 25'],
    ['AT10', 10.0, 4.5, '16 / 25 / 32 / 50'],
    ['GT2 (2 mm)', 2.0, 1.38, '3 / 6 / 9 / 10 / 12 / 15'],
    ['GT3 (3 mm)', 3.0, 2.41, '6 / 9 / 12 / 15'],
    ['HTD 3M', 3.0, 2.4, '6 / 9 / 15'],
    ['HTD 5M', 5.0, 3.8, '9 / 15 / 25'],
    ['HTD 8M', 8.0, 5.6, '20 / 30 / 50'],
    ['HTD 14M', 14.0, 10.0, '40 / 55 / 85'],
  ];
  return CatVariant(
    id: 'toothed',
    title: 'Courroie crantee',
    hint: 'Pas des dents, epaisseur et largeur.',
    fields: [
      _pitch10,
      const CatField('thick', 'Epaisseur totale',
          'Grands becs sur la courroie, du dos jusqu\'au sommet des dents.',
          tol: 0.4),
      const CatField('width', 'Largeur', 'Grands becs sur les deux bords.',
          matches: false),
    ],
    entries: [
      for (final b in list)
        CatEntry(
            b[0] as String,
            'Pas ${b[1]} mm, epaisseur ${b[2]} mm. Largeurs courantes : ${b[3]} mm',
            {'pitch': b[1] as double, 'thick': b[2] as double}),
    ],
  );
}

CatVariant _vBelts() {
  const list = <List<Object>>[
    ['Z / 10', 10.0, 6.0],
    ['A / 13', 13.0, 8.0],
    ['B / 17', 17.0, 11.0],
    ['C / 22', 22.0, 14.0],
    ['D / 32', 32.0, 19.0],
    ['SPZ / XPZ', 9.7, 8.0],
    ['SPA / XPA', 12.7, 10.0],
    ['SPB / XPB', 16.3, 13.0],
    ['SPC / XPC', 22.0, 18.0],
    ['3V / 9N', 9.5, 8.0],
    ['5V / 15N', 16.0, 13.0],
    ['8V / 25N', 25.0, 23.0],
  ];
  return CatVariant(
    id: 'vbelt',
    title: 'Courroie trapezoidale',
    hint: 'Largeur du dessus et hauteur.',
    fields: const [
      CatField('width', 'Largeur (dessus)',
          'Grands becs sur la face la plus large, bord a bord.',
          tol: 0.8),
      CatField(
          'height', 'Hauteur', 'Grands becs entre le dessus et le dessous.',
          tol: 0.8),
    ],
    entries: [
      for (final b in list)
        CatEntry('Profil ${b[0]}', 'Largeur ${b[1]} mm, hauteur ${b[2]} mm',
            {'width': b[1] as double, 'height': b[2] as double}),
    ],
  );
}

CatVariant _polyV() {
  const list = <List<Object>>[
    ['PH', 1.6, 3.0],
    ['PJ', 2.34, 4.0],
    ['PK', 3.56, 6.0],
    ['PL', 4.7, 10.0],
    ['PM', 9.4, 16.5],
  ];
  return CatVariant(
    id: 'polyv',
    title: 'Courroie Poly-V',
    hint: 'Pas des nervures et hauteur.',
    fields: [
      const CatField('pitch', 'Pas (mesure sur 10 nervures)',
          'Becs sur 10 nervures : du meme flanc de la 1re au meme flanc de la 11e. L\'application divise par 10.',
          tol: 0.12, divisor: 10),
      const CatField('height', 'Hauteur',
          'Grands becs entre le dos et le sommet des nervures.',
          tol: 0.8),
    ],
    entries: [
      for (final b in list)
        CatEntry('Profil ${b[0]}', 'Pas ${b[1]} mm, hauteur ${b[2]} mm',
            {'pitch': b[1] as double, 'height': b[2] as double}),
    ],
  );
}

final List<CatVariant> beltVariants = [_toothedBelts(), _vBelts(), _polyV()];

// ---------------------------------------------------------------------------------------------------------------
// Springs: the references are computed, not looked up

/// Usual wire diameters (mm) of spring wire.
const List<double> standardWires = [
  0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5, 0.55, 0.6, 0.65, 0.7, 0.75, 0.8,
  0.85, //
  0.9, 0.95, 1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.9, 2.0, 2.1, 2.2,
  2.3, 2.4, 2.5, 2.6, 2.8, 3.0, 3.2, 3.4, 3.6, 3.8, 4.0, 4.5, 5.0, 5.5, 6.0,
  6.5, 7.0, 8.0,
];

/// The usual wire diameter closest to [d] if it is within 0.03 mm + 2 %, else null.
double? standardWire(double d) {
  double? best;
  var bd = double.infinity;
  for (final w in standardWires) {
    final e = (w - d).abs();
    if (e < bd) {
      bd = e;
      best = w;
    }
  }
  return bd <= 0.03 + 0.02 * d ? best : null;
}

/// A compression spring worked out from its measures.
class SpringSpec {
  const SpringSpec({
    required this.wire,
    required this.outer,
    required this.freeLength,
    required this.coils,
    this.closedEnds = true,
    this.shear = 79300,
  });

  /// Wire diameter d, outer diameter De, free length L0 (mm) and the total number of coils.
  final double wire, outer, freeLength;
  final double coils;

  /// Ends closed (squared) : the two end coils do not work.
  final bool closedEnds;

  /// Shear modulus (N/mm2): about 79 300 for spring steel.
  final double shear;

  double get meanDia => outer - wire;
  double get innerDia => outer - 2 * wire;

  /// Spring index D/d: between 4 and 12 is comfortable to make.
  double get index => meanDia / wire;
  double get activeCoils => coils - (closedEnds ? 2 : 0);

  /// Spring rate (N/mm): G d^4 / (8 D^3 n).
  double get rate => activeCoils <= 0
      ? 0
      : shear * math.pow(wire, 4) / (8 * math.pow(meanDia, 3) * activeCoils);

  /// Length with every coil touching.
  double get solidLength => closedEnds ? (coils + 1) * wire : coils * wire;

  /// Free length minus solid length: the most it can be compressed.
  double get stroke => freeLength - solidLength;

  /// Pitch between working coils.
  double get pitch => activeCoils <= 0
      ? 0
      : (freeLength - (closedEnds ? 2 * wire : wire)) / activeCoils;

  /// Length of wire to make it.
  double get wireLength => math.pi * meanDia * coils;

  /// Why the numbers cannot be right, or null.
  String? get problem {
    if (wire <= 0 || outer <= 2 * wire) {
      return 'Le diametre exterieur doit etre plus grand que 2 fois le fil.';
    }
    if (coils < 2) return 'Il faut au moins 2 spires.';
    if (activeCoils <= 0)
      return 'Trop peu de spires pour des extremites fermees.';
    if (freeLength <= solidLength) {
      return 'La longueur libre est plus courte que le ressort a spires jointives : verifiez les mesures.';
    }
    return null;
  }
}
