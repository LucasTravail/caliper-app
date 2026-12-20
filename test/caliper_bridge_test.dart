import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/ble/caliper_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake hub (what server/caliper_hub.py says), to check the app side of the PC link.
Future<(HttpServer, List<Map<String, dynamic>>, StreamController<Map<String, dynamic>>)> _hub() async {
  final server = await HttpServer.bind('127.0.0.1', 0);
  final received = <Map<String, dynamic>>[];
  final toApp = StreamController<Map<String, dynamic>>();
  server.listen((req) async {
    final ws = await WebSocketTransformer.upgrade(req);
    toApp.stream.listen((m) => ws.add(jsonEncode(m)));
    ws.listen((raw) => received.add(jsonDecode(raw as String) as Map<String, dynamic>));
  });
  return (server, received, toApp);
}

Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 100 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue);
}

void main() {
  tearDown(() => CaliperClient.bridgeUrl = null);

  test('the caliper through the PC: connect, measures, captures and commands', () async {
    final (server, received, toApp) = await _hub();
    addTearDown(() async {
      await toApp.close();
      await server.close(force: true);
    });
    CaliperClient.bridgeUrl = 'ws://127.0.0.1:${server.port}/caliper';
    final c = CaliperClient();
    addTearDown(c.dispose);
    final events = <CaptureEvent>[];
    c.captures.listen(events.add);

    await c.connect();
    await _until(() => received.any((m) => m['t'] == 'connect'));
    expect(c.state, LinkState.scanning);

    toApp.add({'t': 'state', 'state': 'connecting', 'error': null, 'info': null, 'guided': false, 'candidates': []});
    await _until(() => c.state == LinkState.connecting);
    toApp.add({
      't': 'state',
      'state': 'connected',
      'error': null,
      'info': {'name': 'Caliper', 'firmware': '1.2.3'},
      'guided': true,
      'candidates': []
    });
    await _until(() => c.state == LinkState.connected);
    expect(c.info!.name, 'Caliper');
    expect(c.info!.firmware, '1.2.3');
    expect(c.guided, isTrue);

    // 12.34 mm = 1234 = 0x04D2, mm, 87 %, seq 5
    toApp.add({'t': 'measure', 'hex': 'd204000000570500'});
    await _until(() => c.last != null);
    expect(c.last!.mm100, 1234);
    expect(c.last!.battery, 87);
    // kind 1 (captured), value 0x0000012C = 3.00 mm, label "A"
    toApp.add({'t': 'capture', 'hex': '012c0100000141'});
    await _until(() => events.isNotEmpty);
    expect(events.last.kind, CaptureKind.captured);
    expect(events.last.mm100, 300);
    expect(events.last.label, 'A');

    await c.zero();
    await c.requestMeasure(label: 'B', step: 1, total: 2);
    await _until(() => received.where((m) => m['t'] == 'write').length == 2);
    final w = received.where((m) => m['t'] == 'write').toList();
    expect(w[0]['hex'], '01');
    expect(w[1]['hex'], CaliperProtocol.encodeRequest(label: 'B', step: 1, total: 2).map((b) => b.toRadixString(16).padLeft(2, '0')).join());

    await c.disconnect();
    expect(c.state, LinkState.idle);
    await _until(() => received.any((m) => m['t'] == 'disconnect'));
  });

  test('several calipers: the user picks one; an unreachable server is said', () async {
    final (server, received, toApp) = await _hub();
    addTearDown(() async {
      await toApp.close();
      await server.close(force: true);
    });
    CaliperClient.bridgeUrl = 'ws://127.0.0.1:${server.port}/caliper';
    final c = CaliperClient();
    addTearDown(c.dispose);
    await c.connect();
    await _until(() => received.isNotEmpty);
    toApp.add({
      't': 'state',
      'state': 'choosing',
      'error': null,
      'info': null,
      'guided': false,
      'candidates': [
        {'id': 'AA:01', 'name': 'Caliper A', 'rssi': -50},
        {'id': 'AA:02', 'name': 'Caliper B', 'rssi': -70}
      ]
    });
    await _until(() => c.state == LinkState.choosing);
    expect(c.candidates.map((e) => e.name), ['Caliper A', 'Caliper B']);
    await c.connectTo(c.candidates[1]);
    await _until(() => received.any((m) => m['t'] == 'connectTo'));
    expect(received.last['id'], 'AA:02');

    // the server goes away
    await server.close(force: true);
    await toApp.close();
    CaliperClient.bridgeUrl = 'ws://127.0.0.1:1/caliper';
    final d = CaliperClient();
    addTearDown(d.dispose);
    await d.connect();
    expect(d.state, LinkState.idle);
    expect(d.error, contains('injoignable'));
  });
}
