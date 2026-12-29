import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// The STL and STEP of the "CAO par IA" projects, kept as files (they are too big for the preferences).
class CadFiles {
  /// For the tests: files kept in memory instead (real file access does not run inside widget tests).
  static Map<String, ({Uint8List stl, Uint8List step})>? testMemory;

  static Future<Directory> _dir() async {
    final base = Directory(
        '${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}cad');
    if (!await base.exists()) await base.create(recursive: true);
    return base;
  }

  static Future<void> write(String id, Uint8List stl, Uint8List step) async {
    if (testMemory != null) {
      testMemory![id] = (stl: stl, step: step);
      return;
    }
    final d = (await _dir()).path;
    await File('$d${Platform.pathSeparator}$id.stl')
        .writeAsBytes(stl, flush: true);
    await File('$d${Platform.pathSeparator}$id.step')
        .writeAsBytes(step, flush: true);
  }

  static Future<({Uint8List stl, Uint8List step})?> read(String id) async {
    if (testMemory != null) return testMemory![id];
    final d = (await _dir()).path;
    final a = File('$d${Platform.pathSeparator}$id.stl'),
        b = File('$d${Platform.pathSeparator}$id.step');
    if (!await a.exists() || !await b.exists()) return null;
    return (stl: await a.readAsBytes(), step: await b.readAsBytes());
  }

  static Future<void> delete(String id) async {
    if (testMemory != null) {
      testMemory!.remove(id);
      return;
    }
    final d = (await _dir()).path;
    for (final e in ['stl', 'step']) {
      final f = File('$d${Platform.pathSeparator}$id.$e');
      if (await f.exists()) await f.delete();
    }
    for (final f in await photos(id)) {
      await f.delete();
    }
  }

  /// The photos sent with the messages of project [id], kept beside its files (id_photo_<time>_<n>.jpg).
  static Future<void> addPhotos(String id, List<Uint8List> pics) async {
    if (testMemory != null) return;
    final d = (await _dir()).path;
    final t = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < pics.length; i++) {
      await File('$d${Platform.pathSeparator}${id}_photo_${t}_$i.jpg')
          .writeAsBytes(pics[i], flush: true);
    }
  }

  static Future<List<File>> photos(String id) async {
    if (testMemory != null) return const [];
    final dir = await _dir();
    return [
      await for (final e in dir.list())
        if (e is File && e.uri.pathSegments.last.startsWith('${id}_photo_')) e
    ];
  }
}
