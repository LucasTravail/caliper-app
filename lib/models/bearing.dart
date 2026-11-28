import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// A standard deep-groove ball bearing (dimensions in mm).
class Bearing {
  const Bearing({
    required this.ref,
    required this.series,
    required this.bore,
    required this.outer,
    required this.width,
  });

  final String ref;
  final String series;

  /// Inner (bore) diameter, d.
  final double bore;

  /// Outer diameter, D.
  final double outer;

  /// Width (thickness), B.
  final double width;

  factory Bearing.fromJson(Map<String, dynamic> j) => Bearing(
        ref: j['ref'] as String,
        series: j['series'] as String,
        bore: (j['bore'] as num).toDouble(),
        outer: (j['outer'] as num).toDouble(),
        width: (j['width'] as num).toDouble(),
      );

  /// Loads the bundled list (assets/references/deep_groove_bearings.json).
  static Future<List<Bearing>> loadDeepGroove() async {
    final text = await rootBundle
        .loadString('assets/references/deep_groove_bearings.json');
    final items = (jsonDecode(text) as Map<String, dynamic>)['items'] as List;
    return [for (final e in items) Bearing.fromJson(e as Map<String, dynamic>)];
  }
}

/// A candidate bearing and how far it is from what was measured.
class BearingMatch {
  const BearingMatch(this.bearing, this.error);

  final Bearing bearing;

  /// Sum of the absolute differences (mm) over the measured dimensions.
  final double error;
}

/// Bearings whose dimensions all agree with the given measurements within
/// [tolerance] mm (a measure left null is ignored), best match first.
List<BearingMatch> findBearings(
  List<Bearing> all, {
  double? bore,
  double? outer,
  double? width,
  double tolerance = 0.3,
}) {
  final out = <BearingMatch>[];
  for (final b in all) {
    final diffs = <double>[
      if (bore != null) (b.bore - bore).abs(),
      if (outer != null) (b.outer - outer).abs(),
      if (width != null) (b.width - width).abs(),
    ];
    if (diffs.isEmpty || diffs.any((d) => d > tolerance)) continue;
    out.add(BearingMatch(b, diffs.fold(0.0, (a, d) => a + d)));
  }
  out.sort((a, b) => a.error.compareTo(b.error));
  return out;
}
