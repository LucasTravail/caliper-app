import '../ai/cad_background.dart';
import 'printer_client.dart';

/// What the phone shows about a print, out of the app: the notification that stays while it prints, the one at the end.
abstract class PrintNotes {
  Future<void> progress(String title, String text);
  Future<void> over();
  Future<void> done(String title, String body);
}

class AndroidPrintNotes implements PrintNotes {
  const AndroidPrintNotes();
  @override
  Future<void> progress(String title, String text) =>
      CadBackground.hold('print', title, text);
  @override
  Future<void> over() => CadBackground.release('print');
  @override
  Future<void> done(String title, String body) => CadBackground.announce(
      4343,
      'print_done',
      'Impression terminee',
      'Previent quand une impression est finie ou s\'arrete.',
      title,
      body);
}

/// Follows the printer for the whole app: while it prints a notification says how far it is and how long it still takes (it
/// changes about once a minute, when the text changes); at the end a notification with a sound says it is done, or stopped.
class PrintWatch {
  PrintWatch(this.printer, {this.notes = const AndroidPrintNotes()});

  final PrinterClient printer;
  final PrintNotes notes;
  bool _running = false;
  String _job = '';
  String? _lastText;

  static const _active = {'RUNNING', 'PREPARE', 'PAUSE', 'SLICING'};

  void start() {
    printer.addListener(_check);
    _check();
  }

  void dispose() => printer.removeListener(_check);

  static String duration(int min) => min < 60
      ? '$min min'
      : '${min ~/ 60} h ${(min % 60).toString().padLeft(2, '0')}';

  /// The text of the notification while it prints, on two lines: "▰▰▰▰▱▱▱▱▱▱  45 %", then "reste 1 h 12".
  /// Only the time counts for the user (the layers say nothing); the gauge stands in for a progress bar, which the
  /// notification of the foreground service cannot show. The time goes below: beside the gauge it is cut off on a
  /// narrow phone (the notification shows its text whole when it is opened, the first line when it is closed).
  static String progressText(int? percent, int? remainingMin, String? state) {
    final p = percent?.clamp(0, 100);
    final top = <String>[
      if (state == 'PAUSE') 'En pause',
      if (state == 'PREPARE') 'Preparation',
      if (p != null) '${gauge(p)}  $p %',
    ];
    final left = remainingMin != null && remainingMin > 0
        ? 'reste ${duration(remainingMin)}'
        : null;
    final lines = [if (top.isNotEmpty) top.join('  -  '), if (left != null) left];
    return lines.isEmpty ? 'Impression en cours' : lines.join('\n');
  }

  /// Ten marks, one filled for each 10 %.
  static String gauge(int percent) {
    final full = (percent / 10).floor().clamp(0, 10);
    return '\u25B0' * full + '\u25B1' * (10 - full);
  }

  void _check() {
    final s = printer.status;
    final state = s.state;
    if (state != null && _active.contains(state) && printer.connected) {
      final job = (s.job ?? '').trim();
      if (job.isNotEmpty) _job = job;
      final text = progressText(s.percent, s.remainingMin, state);
      _running = true;
      final title = _job.isEmpty ? 'Impression' : 'Impression : $_job';
      final key = '$title|$text';
      if (key != _lastText) {
        _lastText = key;
        notes.progress(title, text);
      }
      return;
    }
    if (!_running) return;
    if (!printer.connected) {
      // the link dropped: say so, the end will be told when it comes back
      const lost = 'Connexion a l\'imprimante perdue';
      final title = _job.isEmpty ? 'Impression' : 'Impression : $_job';
      if (_lastText != '$title|$lost') {
        _lastText = '$title|$lost';
        notes.progress(title, lost);
      }
      return;
    }
    if (state == null) return;
    _running = false;
    _lastText = null;
    notes.over();
    final what = _job.isEmpty ? 'La piece' : _job;
    if (state == 'FINISH') {
      notes.done('Impression terminee', '$what est prete.');
    } else if (state == 'FAILED') {
      notes.done('Impression arretee', '$what ne s\'est pas terminee.');
    }
  }
}
