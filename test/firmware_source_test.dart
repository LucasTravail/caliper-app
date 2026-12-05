import 'dart:convert';

import 'package:caliper_app/ble/firmware_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('pickBin takes the application image, not the radio or bootloader ones', () {
    expect(FirmwareSource.pickBin(['c2_blink.bin', 'bootloader.bin', 'esp32p4_mipi_test.bin', 'notes.txt']),
        'esp32p4_mipi_test.bin');
    expect(FirmwareSource.pickBin(['c2_blink.bin']), isNull);
  });

  test('the latest release asset is downloaded', () async {
    final c = MockClient((r) async {
      if (r.url.path.endsWith('/releases/latest')) {
        return http.Response(
            jsonEncode({
              'tag_name': 'v1.2.0',
              'assets': [
                {'name': 'esp32p4_mipi_test.bin', 'browser_download_url': 'https://x/fw.bin'}
              ]
            }),
            200);
      }
      return http.Response.bytes([1, 2, 3], 200);
    });
    final f = await FirmwareSource(client: c).fetchLatest();
    expect(f.bytes, [1, 2, 3]);
    expect(f.label, contains('v1.2.0'));
  });

  test('without a release, the firmware/ folder is used; without both, the message says what to publish', () async {
    final folder = MockClient((r) async {
      if (r.url.path.endsWith('/releases/latest')) return http.Response('{}', 404);
      if (r.url.path.endsWith('/contents/firmware')) {
        return http.Response(jsonEncode([{'name': 'caliper.bin', 'download_url': 'https://x/c.bin'}]), 200);
      }
      return http.Response.bytes([9], 200);
    });
    expect((await FirmwareSource(client: folder).fetchLatest()).bytes, [9]);
    final none = MockClient((r) async => http.Response('{}', 404));
    expect(FirmwareSource(client: none).fetchLatest(),
        throwsA(isA<FirmwareDownloadException>().having((e) => e.message, 'message', contains('firmware/'))));
  });
}
