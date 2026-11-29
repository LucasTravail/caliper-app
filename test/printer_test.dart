import 'dart:async';
import 'dart:convert';

import 'package:caliper_app/printer/bambu.dart';
import 'package:caliper_app/printer/printer_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _p = BambuPrinter(modelId: 'p1s', ip: '192.168.1.42', serial: '01P00A123456789');

/// A printer on the network: answers `pushall` with its state, or refuses, or says nothing.
class FakePrinter implements PrinterTransport {
  FakePrinter(
      {this.fail,
      this.silent = false,
      this.start = 'run',
      this.ams = false,
      this.sdcard,
      this.printError,
      this.acceptUrl,
      this.nozzle});

  /// The nozzle diameter it reports ("0.4", "0.8"), null: nothing.
  final String? nozzle;

  /// An error the printer holds from a failed job (its code), reported with the full state.
  final int? printError;

  /// If set, a start command only works when its url contains this (the printer finds the file there), else "file not found".
  final String? acceptUrl;

  /// Every message received, in order.
  final sent = <String>[];

  /// What it says about its SD card (null: nothing).
  final bool? sdcard;

  /// Answers the full state with an AMS holding PLA white, PETG blue, an empty slot and ABS red (the PETG one in use).
  final bool ams;

  /// What it does with a start command: "run" (starts), "fail" (refuses, with a reason) or "ignore" (says nothing).
  final String start;

  final String? fail; // connect() throws this message
  final bool silent;
  final _reports = StreamController<String>.broadcast();
  final _closed = StreamController<void>.broadcast();
  final published = <String, String>{};
  String? host, serial, code;
  bool disconnected = false;

  @override
  Stream<String> get reports => _reports.stream;
  @override
  Stream<void> get closed => _closed.stream;

  @override
  Future<void> connect({required String host, required String serial, required String code}) async {
    if (fail != null) throw PrinterException(fail!);
    this.host = host;
    this.serial = serial;
    this.code = code;
  }

  @override
  void publish(String topic, String message) {
    published[topic] = message;
    sent.add(message);
    final cmd = jsonDecode(message) as Map;
    if (silent) return;
    final printCmd = cmd['print']?['command'];
    if (cmd['info']?['command'] == 'get_version') {
      if (start == 'ignore') return;
      scheduleMicrotask(() => say(start == 'verify'
          ? {'info': {'command': 'get_version', 'result': 'failed', 'reason': 'mqtt message verify failed'}}
          : {
              'info': {
                'command': 'get_version',
                'result': 'success',
                'reason': '',
                'module': [
                  {'name': 'ota', 'sw_ver': '01.02.00.00'},
                  {'name': 'esp32', 'sw_ver': '01.03.00.00'}
                ]
              }
            }));
      return;
    }
    if (printCmd == 'clean_print_error') {
      scheduleMicrotask(() => say({'print': {'command': 'clean_print_error', 'result': 'success', 'print_error': 0}}));
      return;
    }
    if (printCmd == 'project_file') {
      final url = '${cmd['print']['url']}';
      if (start == 'run' && acceptUrl != null && !url.contains(acceptUrl!)) {
        scheduleMicrotask(() => say({'print': {'command': 'project_file', 'result': 'fail', 'reason': 'file not found'}}));
      } else if (start == 'errorstate') {
        scheduleMicrotask(() => say({'print': {'command': 'project_file', 'result': 'FAIL', 'reason': 'ERROR STATE'}}));
      } else if (start == 'run') {
        scheduleMicrotask(() => say({'print': {'gcode_state': 'PREPARE', 'command': 'project_file', 'result': 'success'}}));
      } else if (start == 'verify') {
        scheduleMicrotask(() => say({'print': {'command': 'project_file', 'result': 'failed', 'reason': 'mqtt message verify failed', 'err_code': 84033543}}));
      } else if (start == 'fail') {
        scheduleMicrotask(() => say({'print': {'command': 'project_file', 'result': 'fail', 'reason': 'file not found'}}));
      }
      return;
    }
    if (cmd['pushing']?['command'] == 'pushall') {
      scheduleMicrotask(() => say({
            'print': {
              'gcode_state': 'IDLE',
              'mc_percent': 0,
              'nozzle_temper': 24.5,
              'nozzle_target_temper': 0,
              'bed_temper': 23.8,
              'bed_target_temper': 0,
              'wifi_signal': '-52dBm',
              'subtask_name': '',
              if (ams) ...amsReport,
              if (sdcard != null) 'sdcard': sdcard,
              if (printError != null) 'print_error': printError,
              if (nozzle != null) 'nozzle_diameter': nozzle,
              'subtask_id': '42',
            }
          }));
    }
  }

  void say(Map<String, dynamic> m) => _reports.add(jsonEncode(m));
  void drop() => _closed.add(null);

  @override
  Future<void> disconnect() async => disconnected = true;
}

void main() {
  modelList();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('what is typed', () {
    test('IP address', () {
      expect(validIp('192.168.1.42'), isTrue);
      expect(validIp(' 10.0.0.5 '.trim()), isTrue);
      expect(validIp('192.168.1'), isFalse);
      expect(validIp('192.168.1.300'), isFalse);
      expect(validIp('a.b.c.d'), isFalse);
      expect(validIp(''), isFalse);
    });

    test('access code and serial number', () {
      expect(validAccessCode('12345678'), isTrue);
      expect(validAccessCode('1234567'), isFalse);
      expect(validAccessCode('1234 678'), isFalse);
      expect(validSerial('01P00A123456789'), isTrue);
      expect(validSerial('01P00A12345678'), isFalse);
    });
  });

  group('the messages', () {
    test('topics follow the serial number', () {
      expect(reportTopic('ABC'), 'device/ABC/report');
      expect(requestTopic('ABC'), 'device/ABC/request');
    });

    test('pushall is the standard request', () {
      final m = jsonDecode(pushAllMessage()) as Map;
      expect(m['pushing']['command'], 'pushall');
    });

    test('a report is merged into the status, keeping what it does not mention', () {
      var s = const PrinterStatus().merged({
        'gcode_state': 'RUNNING',
        'mc_percent': 42,
        'nozzle_temper': 215.4,
        'nozzle_target_temper': 220,
        'bed_temper': 59.9,
        'bed_target_temper': 60,
        'mc_remaining_time': 33,
        'subtask_name': 'boite_socle',
        'layer_num': 12,
        'total_layer_num': 80,
      });
      expect(s.state, 'RUNNING');
      expect(s.printing, isTrue);
      expect(s.stateText, 'Imprime');
      expect(s.percent, 42);
      expect(s.nozzle, 215.4);
      expect(s.job, 'boite_socle');
      // a later report with only the temperature
      s = s.merged({'nozzle_temper': 218.0});
      expect(s.nozzle, 218.0);
      expect(s.percent, 42);
      expect(s.job, 'boite_socle');
      expect(s.totalLayers, 80);
    });

    test('text values that are numbers, and unknown states, do not break it', () {
      final s = const PrinterStatus().merged({'mc_percent': '17', 'gcode_state': 'WEIRD'});
      expect(s.percent, 17);
      expect(s.stateText, 'WEIRD');
      expect(const PrinterStatus().stateText, 'En attente');
    });

    test('only messages with a print part are read', () {
      expect(PrinterStatus.printPart('{"info":{"x":1}}'), isNull);
      expect(PrinterStatus.printPart('pas du json'), isNull);
      expect(PrinterStatus.printPart('{"print":{"mc_percent":3}}'), {'mc_percent': 3});
    });
  });

  test('the printer is kept; its access code goes to the secure storage only', () async {
    expect(await PrinterStore.load(), isNull);
    await PrinterStore.save(_p, ' Zx9Qw3Lm ');
    final back = await PrinterStore.load();
    expect(back!.ip, '192.168.1.42');
    expect(back.model.label, 'P1S');
    expect(await PrinterStore.code(), 'Zx9Qw3Lm');
    final prefs = (await SharedPreferences.getInstance()).getString('bambu_printer')!;
    expect(prefs.contains('Zx9Qw3Lm'), isFalse);
    await PrinterStore.clear();
    expect(await PrinterStore.load(), isNull);
    expect(await PrinterStore.code(), isNull);
  });

  group('the connection', () {
    test('connects, asks for the whole state and shows it', () async {
      final fake = FakePrinter();
      final c = PrinterClient(transport: () => fake);
      addTearDown(c.dispose);
      final states = <PrinterLink>[];
      c.addListener(() => states.add(c.link));
      await c.connect(_p, '12345678');
      expect(c.connected, isTrue);
      expect(states.first, PrinterLink.connecting);
      expect(fake.host, '192.168.1.42');
      expect(fake.code, '12345678');
      expect(fake.published.keys, ['device/01P00A123456789/request']);
      expect(c.status.state, 'IDLE');
      expect(c.status.nozzle, 24.5);
      expect(c.status.stateText, 'Au repos');
      expect(c.error, isNull);
    });

    test('the status keeps up with what the printer says', () async {
      final fake = FakePrinter();
      final c = PrinterClient(transport: () => fake);
      addTearDown(c.dispose);
      await c.connect(_p, '12345678');
      fake.say({'print': {'gcode_state': 'RUNNING', 'mc_percent': 5}});
      await Future<void>.delayed(Duration.zero);
      expect(c.status.printing, isTrue);
      expect(c.status.percent, 5);
      expect(c.status.nozzle, 24.5); // not mentioned: kept
    });

    test('a refused code is reported as such', () async {
      final c = PrinterClient(
          transport: () => FakePrinter(fail: 'Code d\'acces refuse : verifiez.'));
      addTearDown(c.dispose);
      await c.connect(_p, 'xxxxxxxx');
      expect(c.link, PrinterLink.failed);
      expect(c.error, contains('Code d\'acces refuse'));
      expect(c.connected, isFalse);
    });

    test('a printer that answers nothing points to the serial number', () async {
      final fake = FakePrinter(silent: true);
      final c = PrinterClient(
          transport: () => fake, firstReportTimeout: const Duration(milliseconds: 50));
      addTearDown(c.dispose);
      await c.connect(_p, '12345678');
      expect(c.link, PrinterLink.failed);
      expect(c.error, contains('numero de serie'));
      expect(fake.disconnected, isTrue);
    });

    test('losing the link shows up', () async {
      final fake = FakePrinter();
      final c = PrinterClient(transport: () => fake);
      addTearDown(c.dispose);
      await c.connect(_p, '12345678');
      fake.drop();
      await Future<void>.delayed(Duration.zero);
      expect(c.link, PrinterLink.failed);
      expect(c.error, contains('perdue'));
    });

    test('the whole state is asked again from time to time', () async {
      final fake = FakePrinter();
      final c = PrinterClient(
          transport: () => fake, refresh: const Duration(milliseconds: 30));
      addTearDown(c.dispose);
      await c.connect(_p, '12345678');
      fake.published.clear();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(fake.published, isNotEmpty);
    });

    test('disconnect and forget', () async {
      final fake = FakePrinter();
      final c = PrinterClient(transport: () => fake);
      addTearDown(c.dispose);
      await PrinterStore.save(_p, '12345678');
      await c.connect(_p, '12345678');
      await c.disconnect();
      expect(c.link, PrinterLink.none);
      expect(fake.disconnected, isTrue);
      expect(await PrinterStore.load(), isNotNull); // still saved
      await c.forget();
      expect(await PrinterStore.load(), isNull);
      expect(c.printer, isNull);
    });

    test('connectSaved connects to the saved printer, and does nothing without one', () async {
      final fake = FakePrinter();
      final c = PrinterClient(transport: () => fake);
      addTearDown(c.dispose);
      await c.connectSaved();
      expect(c.link, PrinterLink.none);
      await PrinterStore.save(_p, '12345678');
      await c.connectSaved();
      expect(c.connected, isTrue);
      expect(fake.code, '12345678');
    });
  });
}

void modelList() {
  test('the H2 series is in the list, with the touch screen steps', () {
    final ids = bambuModels.map((m) => m.id);
    expect(ids, containsAll(['h2s', 'h2d', 'x1c', 'p1s', 'a1']));
    final h2s = bambuModelById('h2s');
    expect(h2s.label, 'H2S');
    expect(h2s.family, BambuFamily.h2);
    expect(h2s.touch, isTrue);
    expect(bambuModelById('p1s').touch, isFalse);
    expect(bambuModelById('inconnu').id, bambuModels.first.id);
  });
}

/// The AMS part of a full report, as the printer sends it.
final Map<String, dynamic> amsReport = {
  'ams': {
    'ams': [
      {
        'id': '0',
        'humidity': '4',
        'tray': [
          {
            'id': '0',
            'tray_type': 'PLA',
            'tray_color': 'FFFFFFFF',
            'tray_sub_brands': 'PLA Basic',
            'tray_info_idx': 'GFA00',
            'nozzle_temp_min': '190',
            'nozzle_temp_max': '230',
            'remain': 80
          },
          {
            'id': '1',
            'tray_type': 'PETG',
            'tray_color': '1976D2FF',
            'tray_sub_brands': 'PETG HF',
            'tray_info_idx': 'GFG00',
            'nozzle_temp_min': '230',
            'nozzle_temp_max': '260',
            'remain': 55
          },
          {'id': '2'},
          {
            'id': '3',
            'tray_type': 'ABS',
            'tray_color': 'D32F2FFF',
            'tray_info_idx': 'GFB00',
            'nozzle_temp_min': '240',
            'nozzle_temp_max': '270',
            'remain': 30
          },
        ],
      }
    ],
    'tray_now': '1',
  },
  'vt_tray': {'id': '254', 'tray_type': '', 'tray_color': '00000000'},
};