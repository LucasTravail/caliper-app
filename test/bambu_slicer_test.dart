import 'dart:convert';

import 'package:caliper_app/ai/cad_client.dart';
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:caliper_app/printer/bambu_slicer.dart';
import 'package:caliper_app/printer/slicer.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _all = [
  BambuFilament('Bambu PLA Basic @BBL P1S 0.4 nozzle', 'Bambu PLA Basic', 'GFA00', 'Bambu Lab', 'PLA', 220),
  BambuFilament('Generic PLA', 'Generic PLA', 'GFL99', 'Generic', 'PLA', 220),
  BambuFilament('Generic PETG', 'Generic PETG', 'GFG99', 'Generic', 'PETG', 255),
  BambuFilament('Generic PETG HF @BBL P1S 0.4 nozzle', 'Generic PETG HF', 'GFG96', 'Generic', 'PETG', 250),
];

void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await CadServerStore.save('serveur.test', 'tok');
  });

  test('a spool gets the profile with its filament id, else the Generic one of its type', () {
    expect(profileForSpool(_all, 'GFA00', 'PLA')!.label, 'Bambu PLA Basic');
    expect(profileForSpool(_all, 'XX', 'PETG')!.label, 'Generic PETG');
    expect(profileForSpool(_all, '', '')!.label, 'Generic PLA');
    expect(profileForSpool(const [], 'GFA00', 'PLA'), isNull);
  });

  test('the profiles are asked once per printer and nozzle; the slice sends the parts and the settings', () async {
    final calls = <http.Request>[];
    final s = BambuServerSlicer(
        client: MockClient((r) async {
      calls.add(r);
      if (r.url.path == '/slicer/filaments') {
        return http.Response(
            jsonEncode({
              'filaments': [
                {'name': 'Generic PLA', 'label': 'Generic PLA', 'id': 'GFL99', 'vendor': 'Generic', 'type': 'PLA', 'temp': 220}
              ]
            }),
            200);
      }
      return http.Response(
          jsonEncode({
            'file_b64': base64Encode([1, 2, 3]),
            'png_b64': '',
            'time_s': 600,
            'grams': 4.5,
            'layers': 25,
            'filament': {'label': 'Generic PLA'},
            'process': '0.20mm Standard @BBL X1C',
            'plate': 'Textured PEI Plate'
          }),
          200);
    }));
    final f = await s.filaments('p1s', 0.4);
    await s.filaments('p1s', 0.4);
    expect(f.single.id, 'GFL99');
    expect(calls.length, 1);
    expect(calls.first.url.toString(), 'https://serveur.test/slicer/filaments?model=p1s&nozzle=0.4');
    expect(calls.first.headers['Authorization'], 'Bearer tok');

    final r = await s.slice(BambuSliceJob(
        model: 'p1s',
        nozzle: 0.4,
        parts: [SlicePart('Cube', buildPlateMesh(20, 20, 10, []).tris)],
        infoIdx: 'GFA00',
        type: 'PLA',
        colorHex: 'FF0000',
        layer: 0.2,
        walls: 3,
        infill: 15,
        supports: true));
    final body = jsonDecode(calls.last.body) as Map;
    expect(body['model'], 'p1s');
    expect(body['info_idx'], 'GFA00');
    expect(body['colour'], 'FF0000');
    expect(body['supports'], true);
    expect(body.containsKey('filament'), isFalse);
    final stl = base64Decode((body['parts'] as List).single['stl_b64'] as String);
    expect(stl.length, greaterThan(84));
    expect(r.file, [1, 2, 3]);
    expect(r.seconds, 600);
    expect(r.grams, 4.5);
    expect(r.layers, 25);
    expect(r.png, isNull);
  });

  test('the reason the server gives is shown', () async {
    final s = BambuServerSlicer(
        client: MockClient((r) async => http.Response(jsonEncode({'detail': 'Bambu Studio a refuse le decoupage'}), 422)));
    await expectLater(
        s.slice(BambuSliceJob(model: 'p1s', nozzle: 0.4, parts: [SlicePart('a', buildPlateMesh(5, 5, 5, []).tris)])),
        throwsA(isA<SliceException>().having((e) => e.message, 'message', contains('refuse'))));
  });
}
