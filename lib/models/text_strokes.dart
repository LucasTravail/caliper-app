import 'dart:math' as math;

// ---------------------------------------------------------------------------------------------------------------
// Lettering for printed parts: a single-stroke capital font. Each letter is a few straight strokes, which is what a printer does
// best: a stroke becomes a thin slot (engraved) or a thin rib (raised) of constant width, no tiny curves a nozzle cannot follow.
// The text is turned into lines of the free-form solid language (see solid.dart).

/// The letters on a grid 4 wide and 6 high (Y up), as strokes: "x,y x,y ..." joined by spaces, strokes separated by ";".
const Map<String, String> _glyphs = {
  'A': '0,0 2,6 4,0;0.8,2 3.2,2',
  'B':
      '0,0 0,6 2.5,6 3.6,5.4 3.6,3.6 2.5,3 0,3;2.5,3 3.8,2.4 3.8,0.6 2.5,0 0,0',
  'C': '4,5 3,6 1,6 0,5 0,1 1,0 3,0 4,1',
  'D': '0,0 0,6 2.5,6 4,4.5 4,1.5 2.5,0 0,0',
  'E': '4,6 0,6 0,0 4,0;0,3 3,3',
  'F': '4,6 0,6 0,0;0,3 3,3',
  'G': '4,5 3,6 1,6 0,5 0,1 1,0 3,0 4,1 4,3 2.2,3',
  'H': '0,0 0,6;4,0 4,6;0,3 4,3',
  'I': '1,6 3,6;2,6 2,0;1,0 3,0',
  'J': '4,6 4,1 3,0 1,0 0,1',
  'K': '0,0 0,6;4,6 0,2.8;1.4,3.8 4,0',
  'L': '0,6 0,0 4,0',
  'M': '0,0 0,6 2,3.5 4,6 4,0',
  'N': '0,0 0,6 4,0 4,6',
  'O': '1,0 0,1 0,5 1,6 3,6 4,5 4,1 3,0 1,0',
  'P': '0,0 0,6 3,6 4,5 4,3.8 3,2.8 0,2.8',
  'Q': '1,0 0,1 0,5 1,6 3,6 4,5 4,1 3,0 1,0;2.6,1.8 4,0',
  'R': '0,0 0,6 3,6 4,5 4,3.8 3,2.8 0,2.8;2,2.8 4,0',
  'S': '4,5 3,6 1,6 0,5 0,4 1,3 3,3 4,2 4,1 3,0 1,0 0,1',
  'T': '0,6 4,6;2,6 2,0',
  'U': '0,6 0,1 1,0 3,0 4,1 4,6',
  'V': '0,6 2,0 4,6',
  'W': '0,6 1,0 2,3 3,0 4,6',
  'X': '0,6 4,0;4,6 0,0',
  'Y': '0,6 2,3 4,6;2,3 2,0',
  'Z': '0,6 4,6 0,0 4,0',
  '0': '1,0 0,1 0,5 1,6 3,6 4,5 4,1 3,0 1,0;0.8,0.8 3.2,5.2',
  '1': '1,5 2,6 2,0;1,0 3,0',
  '2': '0,5 1,6 3,6 4,5 4,4 0,0 4,0',
  '3': '0,5 1,6 3,6 4,5 4,4 3,3 1.5,3;3,3 4,2 4,1 3,0 1,0 0,1',
  '4': '3,0 3,6 0,2 4,2',
  '5': '4,6 0.5,6 0,3.2 2.8,3.6 4,2.6 4,1 3,0 1,0 0,1',
  '6': '3.6,6 1,6 0,4.5 0,1 1,0 3,0 4,1 4,2.4 3,3.4 1,3.4 0,2.4',
  '7': '0,6 4,6 1.6,0',
  '8': '1,3 0,4 0,5 1,6 3,6 4,5 4,4 3,3 1,3 0,2 0,1 1,0 3,0 4,1 4,2 3,3',
  '9': '0.4,0 3,0 4,1.5 4,5 3,6 1,6 0,5 0,4 1,3 3,3 4,4',
  '-': '0.8,3 3.2,3',
  '.': '1.6,0 2.4,0',
  '/': '0,0 4,6',
  '+': '0.8,3 3.2,3;2,1.8 2,4.2',
  '_': '0,0 4,0',
  ':': '2,1 2,1.6;2,4 2,4.6',
};

/// The characters the font can draw (capitals, digits, - . / + _ :, and the space).
bool canDraw(String ch) => ch == ' ' || _glyphs.containsKey(ch.toUpperCase());

/// One stroke: from (x0, y0) to (x1, y1), in millimetres, in the plane of the text (X to the right, Y up), the text centred on (0, 0).
class Stroke {
  const Stroke(this.x0, this.y0, this.x1, this.y1);
  final double x0, y0, x1, y1;
}

/// How wide [text] is when its capitals are [size] mm high.
double textWidth(String text, double size) {
  final k = size / 6;
  var w = 0.0;
  for (final ch in text.split('')) {
    w += ch == ' ' ? 3.2 * k : 5.6 * k;
  }
  return math.max(0.0, w - 1.6 * k);
}

/// The strokes of [text], capitals [size] mm high, centred on (0, 0). The characters the font does not have are left out.
List<Stroke> textStrokes(String text, double size) {
  final k = size / 6;
  final total = textWidth(text, size);
  var x = -total / 2;
  final out = <Stroke>[];
  for (final ch in text.split('')) {
    if (ch == ' ') {
      x += 3.2 * k;
      continue;
    }
    final g = _glyphs[ch.toUpperCase()];
    if (g == null) continue;
    for (final stroke in g.split(';')) {
      final p = [
        for (final pt in stroke.split(' '))
          () {
            final xy = pt.split(',');
            return (
              x + double.parse(xy[0]) * k,
              double.parse(xy[1]) * k - size / 2
            );
          }()
      ];
      for (var i = 0; i + 1 < p.length; i++) {
        out.add(Stroke(p[i].$1, p[i].$2, p[i + 1].$1, p[i + 1].$2));
      }
    }
    x += 5.6 * k;
  }
  return out;
}

String _n(double v) => v.toStringAsFixed(3);

/// Lines of the free-form language for [text] on a face of a part. [c] is the middle of the text on the surface of the face;
/// [plane] is the face: top, front, back, left or right (the text reads left to right as seen from outside, with Z up for the
/// walls and the front edge down for the top). Engraved ([raised] false): a slot [depth] deep, open to the outside; raised: a rib
/// [depth] high. Each stroke is a thin box.
List<String> textLines(String text, List<double> c, String plane, double size,
    {bool raised = false, double depth = 0.3, double? width}) {
  final w = width ?? math.max(0.8, size * 0.14);
  final strokes = textStrokes(text, size);
  final rd = _n(w * 0.25);
  // along the normal: an engraved slot goes from [depth] inside to 1 mm outside; a raised rib from 0.3 inside to [depth] outside
  final inLen = raised ? 0.3 : depth;
  final outLen = raised ? depth : 1.0;
  final h = inLen + outLen;
  final mid = (outLen - inLen) / 2; // from the surface, towards the outside
  final lines = <String>[];
  final op = raised ? '+' : '-';
  for (final s in strokes) {
    final du = s.x1 - s.x0, dv = s.y1 - s.y0;
    final len = math.sqrt(du * du + dv * dv);
    if (len < 1e-6) continue;
    final mu = (s.x0 + s.x1) / 2, mv = (s.y0 + s.y1) / 2;
    double deg(double r) => r * 180 / math.pi;
    switch (plane) {
      case 'top':
        lines.add(
            '$op box c=${_n(c[0] + mu)},${_n(c[1] + mv)},${_n(c[2] + mid)} s=${_n(len + w)},${_n(w)},${_n(h)} round=$rd rz=${_n(deg(math.atan2(dv, du)))}');
      case 'front': // outside is -Y, reading to +X
        lines.add(
            '$op box c=${_n(c[0] + mu)},${_n(c[1] - mid)},${_n(c[2] + mv)} s=${_n(len + w)},${_n(h)},${_n(w)} round=$rd ry=${_n(-deg(math.atan2(dv, du)))}');
      case 'back': // outside is +Y, reading to -X
        lines.add(
            '$op box c=${_n(c[0] - mu)},${_n(c[1] + mid)},${_n(c[2] + mv)} s=${_n(len + w)},${_n(h)},${_n(w)} round=$rd ry=${_n(-deg(math.atan2(dv, -du)))}');
      case 'left': // outside is -X, reading to -Y
        lines.add(
            '$op box c=${_n(c[0] - mid)},${_n(c[1] - mu)},${_n(c[2] + mv)} s=${_n(h)},${_n(len + w)},${_n(w)} round=$rd rx=${_n(deg(math.atan2(dv, -du)))}');
      default: // right: outside is +X, reading to +Y
        lines.add(
            '$op box c=${_n(c[0] + mid)},${_n(c[1] + mu)},${_n(c[2] + mv)} s=${_n(h)},${_n(len + w)},${_n(w)} round=$rd rx=${_n(deg(math.atan2(dv, du)))}');
    }
  }
  return lines;
}

/// Replaces the `text` lines of a free-form text by the strokes that draw them:
///   - text c=x,y,z size=4 txt=BOOT plane=top d=0.3        engrave BOOT on the top face, its middle at c on the surface
///   + text c=x,y,z size=4 txt=ESP32_C3 plane=front d=0.3  the same, raised (an underscore is a space)
/// size = height of the capitals, w = stroke width (default 14 % of size, 0.8 mm at least), d = depth or height (0.3 by default,
/// 0.2 to 0.4: on a printer a thin layer is enough, more only makes the part weaker or the print slower).
String expandTexts(String text) {
  if (!text.contains('text')) return text;
  final out = <String>[];
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    final m = RegExp(r'^([+-])\s*text\b(.*)$').firstMatch(line);
    if (m == null) {
      out.add(raw);
      continue;
    }
    final args = <String, String>{};
    for (final t in m.group(2)!.trim().split(RegExp(r'\s+'))) {
      final eq = t.indexOf('=');
      if (eq > 0) args[t.substring(0, eq).toLowerCase()] = t.substring(eq + 1);
    }
    final c = [
      for (final v in (args['c'] ?? '0,0,0').split(','))
        double.tryParse(v) ?? 0.0
    ];
    while (c.length < 3) {
      c.add(0);
    }
    final size =
        (double.tryParse(args['size'] ?? '') ?? 4).clamp(1.0, 60.0).toDouble();
    out.addAll(textLines((args['txt'] ?? '').replaceAll('_', ' '), c,
        (args['plane'] ?? 'top').toLowerCase(), size,
        raised: m.group(1) == '+',
        depth: (double.tryParse(args['d'] ?? '') ?? 0.3)
            .clamp(0.2, 0.4)
            .toDouble(),
        width: double.tryParse(args['w'] ?? '')));
  }
  return out.join('\n');
}
