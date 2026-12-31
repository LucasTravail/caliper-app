import 'package:caliper_app/printer/bambu.dart';
import 'package:caliper_app/printer/print_watch.dart';
import 'package:caliper_app/printer/printer_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'printer_test.dart' show FakePrinter;

class _Notes implements PrintNotes {
  final log = <String>[];
  @override
  Future<void> progress(String title, String text) async => log.add('progress $title | $text');
  @override
  Future<void> over() async => log.add('over');
  @override
  Future<void> done(String title, String body) async => log.add('done $title | $body');
}

const _p = BambuPrinter(modelId: 'h2s', ip: '127.0.0.1', serial: '094000000000000');

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('the text of the notification', () {
    expect(PrintWatch.progressText(45, 72, 'RUNNING'), '\u25B0\u25B0\u25B0\u25B0\u25B1\u25B1\u25B1\u25B1\u25B1\u25B1  45 %  -  reste 1 h 12');
    expect(PrintWatch.progressText(3, 9, 'PAUSE'), 'En pause  -  ${PrintWatch.gauge(3)}  3 %  -  reste 9 min');
    expect(PrintWatch.progressText(null, null, 'RUNNING'), 'Impression en cours');
    expect(PrintWatch.gauge(100), '\u25B0' * 10);
    expect(PrintWatch.gauge(0), '\u25B1' * 10);
  });

  test('while it prints the notification follows, only when its text changes; at the end it says so', () async {
    final fake = FakePrinter();
    final c = PrinterClient(transport: () => fake);
    addTearDown(c.dispose);
    await c.connect(_p, 'Zx9Qw3Lm');
    final notes = _Notes();
    final w = PrintWatch(c, notes: notes)..start();
    addTearDown(w.dispose);
    Future<void> say(Map<String, dynamic> p) async {
      fake.say({'print': p});
      await Future<void>.delayed(Duration.zero);
    }

    await say({'gcode_state': 'RUNNING', 'subtask_name': 'Entretoise de poignée', 'mc_percent': 10, 'mc_remaining_time': 50});
    await say({'mc_percent': 10, 'mc_remaining_time': 50}); // nothing new: no update
    await say({'mc_percent': 11, 'mc_remaining_time': 49});
    await say({'gcode_state': 'FINISH', 'mc_percent': 100, 'mc_remaining_time': 0});
    await say({'gcode_state': 'FINISH'}); // told once
    expect(notes.log, [
      'progress Impression : Entretoise de poignée | ${PrintWatch.gauge(10)}  10 %  -  reste 50 min',
      'progress Impression : Entretoise de poignée | ${PrintWatch.gauge(11)}  11 %  -  reste 49 min',
      'over',
      'done Impression terminee | Entretoise de poignée est prete.',
    ]);

    notes.log.clear();
    await say({'gcode_state': 'RUNNING', 'subtask_name': 'Cube', 'mc_percent': 1});
    await say({'gcode_state': 'FAILED'});
    expect(notes.log.last, 'done Impression arretee | Cube ne s\'est pas terminee.');
  });

  test('an app opened after the end says nothing', () async {
    final fake = FakePrinter();
    final c = PrinterClient(transport: () => fake);
    addTearDown(c.dispose);
    await c.connect(_p, 'Zx9Qw3Lm');
    final notes = _Notes();
    PrintWatch(c, notes: notes).start();
    fake.say({'print': {'gcode_state': 'FINISH', 'subtask_name': 'Cube'}});
    await Future<void>.delayed(Duration.zero);
    expect(notes.log, isEmpty);
  });
}
