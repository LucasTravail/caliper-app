import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dxf/dxf.dart';
import 'plate.dart';

/// A plate the user kept: the shape, the measures they took, the options (identical holes, thickness), the photo.
class SavedPlate {
  const SavedPlate({
    required this.id,
    required this.name,
    required this.plate,
    required this.sameGroups,
    this.sizeGroups = const [],
    required this.withThickness,
    required this.values,
    required this.roundStep,
    required this.savedAt,
    this.photoName,
  });

  final String id;
  final String name;
  final Plate plate;

  /// Groups of identical holes (indices in [Plate.similarGroups]) that were measured only once.
  final List<int> sameGroups;

  /// Groups of holes of the same size (indices in [Plate.sizeGroups]) whose diameter was measured only once.
  final List<int> sizeGroups;
  final bool withThickness;

  /// The raw measures, by letter (mm).
  final Map<String, double> values;

  /// The rounding of the measures that was chosen (mm, 0 = exact).
  final double roundStep;
  final DateTime savedAt;

  /// File name of the photo in the app's folder, if it was kept.
  final String? photoName;

  PlatePlan get plan => PlatePlan.of(plate,
      sameGroups: sameGroups.toSet(),
      sizeGroups: sizeGroups.toSet(),
      withThickness: withThickness);

  /// The measures as they go into the drawing.
  Map<String, double> get effective =>
      {for (final e in values.entries) e.key: roundTo(e.value, roundStep)};

  /// Why the plate cannot be drawn (a hole outside the plate...), empty if fine.
  List<String> get problems => plan.check(effective);

  List<DxfEntity> get entities =>
      problems.isEmpty ? plan.build(effective) : const [];

  double? get thickness => withThickness ? plan.thickness(effective) : null;

  double? get width => effective['A'];
  double? get height => effective['B'];

  SavedPlate renamed(String n) => SavedPlate(
      id: id,
      name: n,
      plate: plate,
      sameGroups: sameGroups,
      sizeGroups: sizeGroups,
      withThickness: withThickness,
      values: values,
      roundStep: roundStep,
      savedAt: savedAt,
      photoName: photoName);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'plate': plate.toStored(),
        'same': sameGroups,
        'size': sizeGroups,
        'thick': withThickness,
        'values': values,
        'round': roundStep,
        'savedAt': savedAt.toIso8601String(),
        if (photoName != null) 'photo': photoName,
      };

  factory SavedPlate.fromJson(Map<String, dynamic> j) => SavedPlate(
        id: j['id'] as String,
        name: j['name'] as String,
        plate: Plate.fromStored(j['plate'] as Map<String, dynamic>),
        sameGroups: [
          for (final g in (j['same'] as List? ?? const [])) (g as num).toInt()
        ],
        sizeGroups: [
          for (final g in (j['size'] as List? ?? const [])) (g as num).toInt()
        ],
        withThickness: j['thick'] == true,
        values: {
          for (final e in (j['values'] as Map).entries)
            e.key as String: (e.value as num).toDouble()
        },
        roundStep: (j['round'] as num?)?.toDouble() ?? 0,
        savedAt:
            DateTime.tryParse(j['savedAt'] as String? ?? '') ?? DateTime.now(),
        photoName: j['photo'] as String?,
      );

  /// A name for when the user did not type one: "Plaque 100 x 80".
  static String autoName(Map<String, double> v) {
    String n(double x) =>
        x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toStringAsFixed(1);
    final w = v['A'], h = v['B'];
    return w == null || h == null ? 'Plaque' : 'Plaque ${n(w)} x ${n(h)}';
  }
}

/// The photos of saved plates, kept as files in the app's own folder (never in the gallery).
class PlatePhotos {
  static Future<Directory?> _dir() async {
    try {
      final d = Directory(
          '${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}plate_photos');
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    } catch (_) {
      return null; // no storage available (tests): the plate is kept without its photo
    }
  }

  static Future<String?> save(String id, Uint8List bytes) async {
    final d = await _dir();
    if (d == null) return null;
    final name = '$id.jpg';
    await File('${d.path}${Platform.pathSeparator}$name').writeAsBytes(bytes);
    return name;
  }

  static Future<File?> file(String? name) async {
    if (name == null) return null;
    final d = await _dir();
    if (d == null) return null;
    final f = File('${d.path}${Platform.pathSeparator}$name');
    return await f.exists() ? f : null;
  }

  static Future<void> delete(String? name) async {
    final f = await file(name);
    if (f != null) await f.delete();
  }
}

/// The user's saved plates, kept on the phone (SharedPreferences), newest first.
class PlateStore {
  static const _key = 'saved_plates';

  static Future<List<SavedPlate>> load() async {
    final raw =
        (await SharedPreferences.getInstance()).getStringList(_key) ?? const [];
    final out = <SavedPlate>[];
    for (final s in raw) {
      try {
        out.add(SavedPlate.fromJson(jsonDecode(s) as Map<String, dynamic>));
      } catch (_) {
        // a damaged entry is skipped rather than blocking the whole list
      }
    }
    out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return out;
  }

  static Future<void> _write(List<SavedPlate> all) async {
    await (await SharedPreferences.getInstance())
        .setStringList(_key, [for (final p in all) jsonEncode(p.toJson())]);
  }

  /// Saves a plate (with its photo if given) and returns it.
  static Future<SavedPlate> save({
    required String name,
    required Plate plate,
    required Set<int> sameGroups,
    Set<int> sizeGroups = const {},
    required bool withThickness,
    required Map<String, double> values,
    required double roundStep,
    Uint8List? photo,
  }) async {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final photoName = photo == null ? null : await PlatePhotos.save(id, photo);
    final p = SavedPlate(
      id: id,
      name: name.trim().isEmpty ? SavedPlate.autoName(values) : name.trim(),
      plate: plate,
      sameGroups: sameGroups.toList()..sort(),
      sizeGroups: sizeGroups.toList()..sort(),
      withThickness: withThickness,
      values: values,
      roundStep: roundStep,
      savedAt: DateTime.now(),
      photoName: photoName,
    );
    await _write([p, ...await load()]);
    return p;
  }

  static Future<void> rename(String id, String name) async {
    final all = await load();
    await _write([
      for (final p in all)
        p.id == id && name.trim().isNotEmpty ? p.renamed(name.trim()) : p
    ]);
  }

  static Future<void> delete(String id) async {
    final all = await load();
    for (final p in all) {
      if (p.id == id) await PlatePhotos.delete(p.photoName);
    }
    await _write([
      for (final p in all)
        if (p.id != id) p
    ]);
  }
}
