import 'dart:convert';

import 'package:caliper_app/ai/ai_versions.dart';
import 'package:caliper_app/ai/cad_client.dart';
import 'package:caliper_app/models/box_project.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('the label of the versions that made a project', () {
    expect(versionsLabel([]), '');
    expect(versionsLabel(['Vernier 0.2']), 'Vernier 0.2');
    expect(versionsLabel(['Vernier 0.1', 'Vernier 0.2']), 'Vernier 0.1 puis 0.2');
  });

  test('a project keeps its versions, the one it asks for and the one it was redone from', () {
    final p = BoxProject(
        id: '1',
        name: 'Boitier ESP32 - Vernier 0.1',
        updatedAt: DateTime(2027, 1, 2),
        cadCode: 'x',
        aiVersions: ['Vernier 0.1'],
        aiPinned: '0.1',
        redoOf: 'Boitier ESP32');
    final back = BoxProject.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
    expect(back.aiVersions, ['Vernier 0.1']);
    expect(back.aiPinned, '0.1');
    expect(back.redoOf, 'Boitier ESP32');
    expect(back.aiLabel, 'Vernier 0.1');
  });

  test('an AI project saved before the versions were noted was made by the first one', () {
    BoxProject p(DateTime at, {String? code = 'x'}) =>
        BoxProject(id: '1', name: 'n', updatedAt: at, cadCode: code);
    expect(p(DateTime(2026, 12, 20)).aiLabel, 'Vernier 0.0');
    expect(p(DateTime(2027, 1, 5)).aiLabel, '');
    expect(p(DateTime(2026, 12, 20), code: null).aiLabel, '', reason: 'not an AI project');
  });

  test('the request names the version asked for, the answer says which one answered', () async {
    Map<String, dynamic>? sent;
    final c = MockClient((req) async {
      sent = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(
          jsonEncode({'message': 'ok', 'ai_version': '0.1', 'ai_name': 'Vernier 0.1'}), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final r = await CadClient.design(
        url: 'https://x', token: 't', messages: [{'role': 'user', 'content': 'un boitier'}], aiVersion: '0.1', client: c);
    expect(sent!['ai_version'], '0.1');
    expect(r.aiVersion, '0.1');
    expect(r.aiName, 'Vernier 0.1');

    await CadClient.design(url: 'https://x', token: 't', messages: [{'role': 'user', 'content': 'un boitier'}], client: c);
    expect(sent!.containsKey('ai_version'), isFalse, reason: 'none asked: the server uses the one in service');
  });
}
