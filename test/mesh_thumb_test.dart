import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:caliper_app/models/box.dart';
import 'package:caliper_app/ui/gear_widgets.dart';

void main() {
  testWidgets('a picture of a box is made for the library', (tester) async {
    final parts = buildBoxDesigned(const BoxSpec(width: 40, depth: 66, height: 20));
    final mesh = boxPreviewOf(parts, designed: true);
    final png = await tester.runAsync(() => renderMeshPng(mesh));
    expect(png, isNotNull);
    expect(png!.sublist(1, 4), [0x50, 0x4E, 0x47]); // "PNG"
    expect(png.length, greaterThan(2000));
    if (Platform.environment.containsKey('THUMB_OUT')) {
      File(Platform.environment['THUMB_OUT']!).writeAsBytesSync(png);
    }
  });
}
