import 'dart:convert';
import 'dart:typed_data';

import 'package:caliper_app/ai/cad_client.dart';
import 'package:caliper_app/models/gear.dart' show GearMesh, writeBinaryStl;
import 'package:caliper_app/ui/choice_answer.dart';
import 'package:caliper_app/ui/gear_widgets.dart' show GearViewer;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _tri(double x) => writeBinaryStl(GearMesh(Float32List.fromList([x, 0, 0, x + 10, 0, 0, x, 10, 0])));

void main() {
  test('a choice question brings a picture for each answer', () {
    final q = CadQuestion.fromJson({
      'id': 'q2',
      'text': 'Ou est le boitier ?',
      'kind': 'choice',
      'options': ['Sur la planche', 'Sous la planche'],
      'illus': {
        'Sur la planche': {'stl_b64': base64Encode(_tri(0)), 'tris': 1, 'colors': [{'tris': 1, 'color': '#C8A06A'}]}
      }
    });
    expect(q.illus.keys, ['Sur la planche']);
    expect(q.illus['Sur la planche']!.colors, [1, 0xFFC8A06A]);
  });

  testWidgets('long answers on several lines, the picture of the answer tapped', (tester) async {
    String? picked;
    const long = 'Vis dans son trou de fixation en haut a gauche, avec une entretoise de 5 mm sous la carte';
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 360,
                height: 600,
                child: StatefulBuilder(
                    builder: (context, set) => ChoiceWithPictures(
                          options: const [long, 'Glissieres'],
                          pictures: {
                            long: (stl: _tri(0), colors: const <int>[]),
                            'Glissieres': (stl: _tri(50), colors: const <int>[])
                          },
                          selected: picked,
                          onSelect: (o) => set(() => picked = o),
                        ))))));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull); // no overflow with the long answer
    expect(find.byType(GearViewer), findsOneWidget);
    expect(find.text(long), findsNWidgets(2)); // the answer and the name of the picture shown
    await tester.tap(find.text('Glissieres'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(picked, 'Glissieres');
    expect(find.text('Glissieres'), findsNWidgets(2));
  });
}
