import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:caliper_app/printer/bambu.dart';
import 'package:caliper_app/printer/bambu_print.dart';
import 'package:caliper_app/printer/printer_client.dart';
import 'package:caliper_app/printer/slicer.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'printer_test.dart' show FakePrinter;

const _p = BambuPrinter(modelId: 'h2s', ip: '192.168.1.42', serial: '094000000000000');

/// A plain FTP server that behaves like the printer's: one file at a time, PASV, STOR.
class FakeFtp {
  FakeFtp({this.refuseLogin = false, this.refuseStor = false});

  final bool refuseLogin, refuseStor;
  late ServerSocket server;
  final commands = <String>[];
  final received = BytesBuilder();
  String? storedName;

  int get port => server.port;

  Future<void> start() async {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((c) async {
      void say(String s) => c.write('$s\r\n');
      say('220 Fake printer FTP');
      ServerSocket? dataServer;
      final lines = utf8.decoder.bind(c).transform(const LineSplitter());
      await for (final line in lines) {
        commands.add(line);
        final cmd = line.split(' ').first.toUpperCase();
        switch (cmd) {
          case 'USER':
            say('331 password please');
          case 'PASS':
            say(refuseLogin ? '530 Login incorrect' : '230 Logged in');
          case 'TYPE':
            say('200 Binary');
          case 'PASV':
            dataServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
            final p = dataServer.port;
            say('227 Entering Passive Mode (127,0,0,1,${p >> 8},${p & 255})');
          case 'STOR':
            if (refuseStor) {
              say('550 Permission denied');
              break;
            }
            storedName = line.substring(5);
            say('150 Ok to send data');
            final data = await dataServer!.first;
            await for (final chunk in data) {
              received.add(chunk);
            }
            await dataServer.close();
            say('226 Transfer complete');
          case 'QUIT':
            say('221 Bye');
            await c.close();
        }
      }
    });
  }

  Future<void> stop() => server.close();
}

SliceResult _sliceCube() {
  final tris = buildPlateMesh(20, 20, 6, []).tris;
  return slice([SlicePart('cube', tris)],
      const SliceSettings(bedX: 340, bedY: 320, maxZ: 340, infill: 15));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('the 3MF package', () {
    test('names are safe for the printer', () {
      expect(printFileName('Boitier switch RJ45'), 'linea_boitier_switch_rj45.gcode.3mf');
      expect(printFileName('  Ça va ?! '), 'linea_a_va.gcode.3mf');
      expect(printFileName('???'), 'linea_piece.gcode.3mf');
      expect(printFileName('x' * 80).length, lessThan(60));
    });

    test('holds the G-code of the plate, its md5, and the files of a sliced project', () {
      const settings = SliceSettings(bedX: 340, bedY: 320, maxZ: 340);
      final tris = buildPlateMesh(20, 20, 6, []).tris;
      final r = slice([SlicePart('cube', tris)], settings);
      final zip = buildPrintPackage(
          r: r, tris: tris, title: 'Cube <test> & "co"', settings: settings, model: bambuModelById('h2s'));
      final a = ZipDecoder().decodeBytes(zip);
      final names = a.files.map((f) => f.name).toSet();
      expect(
          names,
          containsAll([
            '[Content_Types].xml',
            '_rels/.rels',
            '3D/3dmodel.model',
            'Metadata/plate_1.gcode',
            'Metadata/plate_1.gcode.md5',
            'Metadata/slice_info.config',
            'Metadata/model_settings.config',
            'Metadata/project_settings.config',
          ]));
      String text(String n) => utf8.decode(a.findFile(n)!.content as List<int>);
      expect(text('Metadata/plate_1.gcode'), r.gcode);
      expect(text('Metadata/plate_1.gcode.md5'), md5.convert(utf8.encode(r.gcode)).toString().toUpperCase());
      // the model is well formed even with characters that XML does not allow as they are
      final model = text('3D/3dmodel.model');
      expect(model.contains('Cube &lt;test&gt; &amp; &quot;co&quot;'), isTrue);
      expect('<vertex'.allMatches(model).length, 8); // a cube
      expect('<triangle '.allMatches(model).length, 12);
      expect(text('Metadata/slice_info.config'), contains('used_g='));
      expect(text('Metadata/project_settings.config'), contains('H2S'));
    });
  });

  group('the commands', () {
    test('start: the file on the SD card, the plate inside it, no AMS', () {
      final m = jsonDecode(projectFileCommand(
          fileName: 'linea_x.gcode.3mf', title: 'x', model: bambuModelById('h2s')))['print'] as Map;
      expect(m['command'], 'project_file');
      expect(m['url'], 'file:///sdcard/linea_x.gcode.3mf');
      expect(m['param'], 'Metadata/plate_1.gcode');
      expect(m['use_ams'], false);
      expect(m['timelapse'], false);
    });

    test('pause, resume, stop', () {
      for (final c in ['pause', 'resume', 'stop']) {
        expect((jsonDecode(controlCommand(c))['print'] as Map)['command'], c);
      }
    });
  });

  group('the transfer', () {
    test('sends the file over FTP in the right order, byte for byte', () async {
      final ftp = FakeFtp();
      await ftp.start();
      addTearDown(ftp.stop);
      final data = Uint8List.fromList(List.generate(70000, (i) => (i * 31) & 255));
      final seen = <int>[];
      await FtpsUploader(secure: false, port: ftp.port).upload(
        host: '127.0.0.1',
        password: 'Zx9Qw3Lm',
        remoteName: 'linea_x.gcode.3mf',
        bytes: data,
        onProgress: (s, t) => seen.add(s),
      );
      expect(ftp.commands.take(2), ['USER bblp', 'PASS Zx9Qw3Lm']);
      expect(ftp.commands, containsAllInOrder(['TYPE I', 'PASV', 'STOR linea_x.gcode.3mf', 'QUIT']));
      expect(ftp.storedName, 'linea_x.gcode.3mf');
      expect(ftp.received.takeBytes(), data);
      expect(seen.last, data.length);
      expect(seen, orderedEquals([...seen]..sort()));
    });

    test('a wrong access code is reported as such', () async {
      final ftp = FakeFtp(refuseLogin: true);
      await ftp.start();
      addTearDown(ftp.stop);
      await expectLater(
          FtpsUploader(secure: false, port: ftp.port).upload(
              host: '127.0.0.1', password: 'xxxxxxxx', remoteName: 'a.3mf', bytes: Uint8List(10)),
          throwsA(isA<PrinterException>().having((e) => e.message, 'm', contains('Code d\'acces refuse'))));
    });

    test('a refused write points to the SD card', () async {
      final ftp = FakeFtp(refuseStor: true);
      await ftp.start();
      addTearDown(ftp.stop);
      await expectLater(
          FtpsUploader(secure: false, port: ftp.port).upload(
              host: '127.0.0.1', password: 'x', remoteName: 'a.3mf', bytes: Uint8List(10)),
          throwsA(isA<PrinterException>().having((e) => e.message, 'm', contains('carte SD'))));
    });

    test('nobody listening: the printer is not reached', () async {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = s.port;
      await s.close();
      await expectLater(
          FtpsUploader(secure: false, port: port, timeout: const Duration(seconds: 2)).upload(
              host: '127.0.0.1', password: 'x', remoteName: 'a.3mf', bytes: Uint8List(10)),
          throwsA(isA<PrinterException>().having((e) => e.message, 'm', contains('ne repond pas'))));
    });
  });

  group('starting the print', () {
    Future<(PrinterClient, FakePrinter)> connected(String start) async {
      final fake = FakePrinter(start: start);
      final c = PrinterClient(transport: () => fake);
      await c.connect(_p, 'Zx9Qw3Lm');
      return (c, fake);
    }

    final cmd = projectFileCommand(
        fileName: 'linea_x.gcode.3mf', title: 'x', model: bambuModelById('h2s'));

    test('the printer starts: preparing', () async {
      final (c, fake) = await connected('run');
      addTearDown(c.dispose);
      final r = await c.sendStart(cmd, wait: const Duration(seconds: 2));
      expect(r, StartOutcome.started);
      expect(c.status.state, 'PREPARE');
      expect(fake.published['device/094000000000000/request'], contains('project_file'));
    });

    test('the printer refuses and says why', () async {
      final (c, _) = await connected('fail');
      addTearDown(c.dispose);
      final r = await c.sendStart(cmd, wait: const Duration(seconds: 2));
      expect(r, StartOutcome.refused);
      expect(c.lastRefusal, 'file not found');
    });

    test('the printer says nothing: not started', () async {
      final (c, _) = await connected('ignore');
      addTearDown(c.dispose);
      final r = await c.sendStart(cmd, wait: const Duration(milliseconds: 150));
      expect(r, StartOutcome.silent);
    });

    test('pause, resume and stop are sent to the printer', () async {
      final (c, fake) = await connected('run');
      addTearDown(c.dispose);
      c.pause();
      expect(fake.published['device/094000000000000/request'], contains('"pause"'));
      c.resume();
      expect(fake.published['device/094000000000000/request'], contains('"resume"'));
      c.stop();
      expect(fake.published['device/094000000000000/request'], contains('"stop"'));
    });

    test('nothing is sent when the printer is not connected', () async {
      final fake = FakePrinter();
      final c = PrinterClient(transport: () => fake);
      addTearDown(c.dispose);
      c.stop();
      expect(fake.published, isEmpty);
    });
  });

  test('the sliced cube is what the package carries', () {
    final r = _sliceCube();
    expect(r.layers, greaterThan(20));
    expect(r.gcode, contains('M109 S220'));
  });
}
