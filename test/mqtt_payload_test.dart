import 'dart:convert';

import 'package:caliper_app/printer/printer_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a name with an accent goes out in UTF-8, so the printer can read the command', () {
    const msg = '{"print":{"subtask_name":"Entretoise de poignée"}}';
    final bytes = mqttPayload(msg).payload!.toList();
    expect(bytes, utf8.encode(msg));
    expect(jsonDecode(utf8.decode(bytes)), jsonDecode(msg));
  });
}
