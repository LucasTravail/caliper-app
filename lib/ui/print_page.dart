import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../printer/bambu.dart';
import '../printer/bambu_print.dart';
import '../printer/printer_client.dart';
import '../printer/slicer.dart';
import 'account_page.dart';
import 'gear_details.dart' show shareBytes;
import 'tool_icons.dart';

/// Cuts the parts into layers away from the screen, reporting its progress.
Future<SliceResult> sliceInBackground(
    List<SlicePart> parts, SliceSettings settings, void Function(double) onProgress) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_worker, (port.sendPort, parts, settings));
  try {
    await for (final m in port) {
      if (m is double) {
        onProgress(m);
      } else if (m is SliceResult) {
        return m;
      } else if (m is String) {
        throw SliceException(m);
      }
    }
    throw SliceException('Le decoupage s\'est arrete.');
  } finally {
    port.close();
    isolate.kill(priority: Isolate.immediate);
  }
}

void _worker((SendPort, List<SlicePart>, SliceSettings) job) {
  final (port, parts, settings) = job;
  try {
    port.send(slice(parts, settings, onProgress: (p) => port.send(p)));
  } on SliceException catch (e) {
    port.send(e.message);
  } catch (e) {
    port.send('Decoupage impossible : $e');
  }
}

enum _Phase { settings, slicing, ready, sending, starting, printing, notStarted, failed }

/// Printing from the phone: what, which filament and how fine, the cut into layers with a picture of each one, then one
/// button. The file goes to the printer's SD card and the print is started; if the printer does not start by itself, the file
/// is there to be started from its screen.
class PrintPage extends StatefulWidget {
  const PrintPage({
    super.key,
    required this.printer,
    required this.parts,
    required this.title,
    this.slicer = sliceInBackground,
    this.uploader,
    this.startWait = const Duration(seconds: 12),
  });

  final PrinterClient printer;

  /// The parts that can be printed (the user picks which ones).
  final List<SlicePart> parts;
  final String title;

  /// For the tests: the cutting, and the file transfer.
  final Future<SliceResult> Function(List<SlicePart>, SliceSettings, void Function(double)) slicer;
  final FtpsUploader? uploader;

  /// How long to wait for the printer to show that it started.
  final Duration startWait;

  @override
  State<PrintPage> createState() => _PrintPageState();
}

class _PrintPageState extends State<PrintPage> {
  _Phase _phase = _Phase.settings;
  late final Set<int> _picked = {for (var i = 0; i < widget.parts.length; i++) i};
  FilamentProfile _filament = filamentProfiles.first;
  double _layer = 0.2;
  int _walls = 3, _infill = 15;
  double _progress = 0;
  SliceResult? _result;
  SliceSettings? _settings;
  Uint8List? _package;
  String? _fileName;
  String? _error;
  int _viewLayer = 0;
  int _sent = 0, _total = 1;
  StartOutcome? _outcome;

  PrinterClient get _pc => widget.printer;
  BambuModel get _model => _pc.printer?.model ?? bambuModels.first;

  SliceSettings get _current => SliceSettings(
        layerHeight: _layer,
        walls: _walls,
        infill: _infill,
        filament: _filament,
        bedX: _model.bedX,
        bedY: _model.bedY,
        maxZ: _model.maxZ,
        maxNozzle: _model.maxNozzle,
        name: widget.title,
      );

  List<SlicePart> get _chosen => [for (final i in _picked.toList()..sort()) widget.parts[i]];

  Future<void> _prepare() async {
    final settings = _current;
    setState(() {
      _phase = _Phase.slicing;
      _progress = 0;
      _error = null;
    });
    try {
      final parts = _chosen;
      final r = await widget.slicer(parts, settings, (p) {
        if (mounted) setState(() => _progress = p);
      });
      final arr = arrangeParts(parts, settings.bedX, settings.bedY);
      final pkg = buildPrintPackage(
          r: r, tris: arr.tris, title: widget.title, settings: settings, model: _model);
      if (!mounted) return;
      setState(() {
        _result = r;
        _settings = settings;
        _package = pkg;
        _fileName = printFileName(widget.title);
        _viewLayer = r.layers - 1;
        _phase = _Phase.ready;
      });
    } on SliceException catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.settings;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _print() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Lancer l\'impression ?'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Check('Le plateau est propre et libre.'),
            _Check('Le bon filament est charge.'),
            _Check('Une carte SD est dans l\'imprimante.'),
            _Check('Restez pres de l\'imprimante pour la premiere couche : c\'est la plus importante.'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Imprimer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final p = _pc.printer;
    final code = await PrinterStore.code();
    if (p == null || code == null) {
      setState(() {
        _phase = _Phase.failed;
        _error = 'Connectez d\'abord l\'imprimante (logo Linea > Mon compte).';
      });
      return;
    }
    setState(() {
      _phase = _Phase.sending;
      _sent = 0;
      _total = _package!.length;
      _error = null;
    });
    try {
      await (widget.uploader ?? FtpsUploader()).upload(
        host: p.ip.trim(),
        password: code,
        remoteName: _fileName!,
        bytes: _package!,
        onProgress: (s, t) {
          if (mounted) setState(() => _sent = s);
        },
      );
    } on PrinterException catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = e.message;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _phase = _Phase.starting);
    final outcome = await _pc.sendStart(projectFileCommand(
        fileName: _fileName!, title: widget.title, model: p.model),
        wait: widget.startWait);
    if (!mounted) return;
    setState(() {
      _outcome = outcome;
      _phase = outcome == StartOutcome.started ? _Phase.printing : _Phase.notStarted;
    });
  }

  Future<void> _stop() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Arreter l\'impression ?'),
        content: const Text('L\'impression en cours sera annulee et ne pourra pas reprendre.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Continuer')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Arreter')),
        ],
      ),
    );
    if (ok == true) _pc.stop();
  }

  static String _duration(double seconds) {
    final m = (seconds / 60).round();
    if (m < 60) return '$m min';
    return '${m ~/ 60} h ${(m % 60).toString().padLeft(2, '0')} min';
  }

  @override
  Widget build(BuildContext context) {
    final busy = _phase == _Phase.slicing || _phase == _Phase.sending || _phase == _Phase.starting;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Imprimer')),
        body: ListenableBuilder(
          listenable: _pc,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _printerCard(context),
              const SizedBox(height: 12),
              ...switch (_phase) {
                _Phase.settings => _settingsView(context),
                _Phase.slicing => _slicingView(context),
                _Phase.ready => _readyView(context),
                _Phase.sending => _sendingView(context, 'Envoi du fichier a l\'imprimante',
                    _sent / _total),
                _Phase.starting => _sendingView(context, 'Demarrage de l\'impression...', null),
                _Phase.printing => _printingView(context),
                _Phase.notStarted => _notStartedView(context),
                _Phase.failed => _failedView(context),
              },
            ],
          ),
        ),
      ),
    );
  }

  // ---- the printer ----

  Widget _printerCard(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final p = _pc.printer;
    final ok = _pc.connected;
    return Card(
      child: ListTile(
        leading: ToolIcon(ToolKind.printer, size: 30, color: ok ? c.primary : c.outline),
        title: Text(p == null ? 'Aucune imprimante' : 'Bambu Lab ${p.model.label}'),
        subtitle: Text(ok
            ? 'Connectee   -   ${_pc.status.stateText}'
            : (p == null ? 'A connecter dans Mon compte' : 'Non connectee')),
        trailing: ok
            ? const Icon(Icons.check_circle, color: Color(0xFF3DDC84))
            : TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => AccountPage(printer: _pc))),
                child: const Text('Connecter')),
      ),
    );
  }

  // ---- 1: settings ----

  List<Widget> _settingsView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget title(String t) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Text(t, style: text.titleSmall),
        );
    return [
      if (widget.parts.length > 1) ...[
        Text('Quoi imprimer', style: text.titleSmall),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          for (var i = 0; i < widget.parts.length; i++)
            FilterChip(
              label: Text(widget.parts[i].name),
              selected: _picked.contains(i),
              onSelected: (v) => setState(() {
                if (v) {
                  _picked.add(i);
                } else if (_picked.length > 1) {
                  _picked.remove(i);
                }
              }),
            ),
        ]),
      ],
      title('Matiere'),
      Wrap(spacing: 8, children: [
        for (final f in filamentProfiles)
          ChoiceChip(
            label: Text(f.label),
            selected: f.id == _filament.id,
            onSelected: (_) => setState(() => _filament = f),
          ),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('${_filament.hint}   -   buse ${_filament.nozzle.round()} °C, plateau ${_filament.bed.round()} °C',
            style: text.bodySmall),
      ),
      title('Finition'),
      SegmentedButton<double>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 0.12, label: Text('Fine')),
          ButtonSegment(value: 0.16, label: Text('Belle')),
          ButtonSegment(value: 0.2, label: Text('Standard')),
          ButtonSegment(value: 0.28, label: Text('Rapide')),
        ],
        selected: {_layer},
        onSelectionChanged: (s) => setState(() => _layer = s.first),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('Couches de ${_layer.toString().replaceAll('.', ',')} mm', style: text.bodySmall),
      ),
      title('Parois'),
      SegmentedButton<int>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 2, label: Text('2')),
          ButtonSegment(value: 3, label: Text('3')),
          ButtonSegment(value: 4, label: Text('4')),
          ButtonSegment(value: 6, label: Text('6')),
        ],
        selected: {_walls},
        onSelectionChanged: (s) => setState(() => _walls = s.first),
      ),
      title('Remplissage'),
      SegmentedButton<int>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 10, label: Text('10 %')),
          ButtonSegment(value: 15, label: Text('15 %')),
          ButtonSegment(value: 25, label: Text('25 %')),
          ButtonSegment(value: 50, label: Text('50 %')),
          ButtonSegment(value: 100, label: Text('100')),
        ],
        selected: {_infill},
        onSelectionChanged: (s) => setState(() => _infill = s.first),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        ),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: _prepare,
        icon: const Icon(Icons.layers),
        label: const Text('Preparer l\'impression'),
      ),
    ];
  }

  // ---- 2: cutting ----

  List<Widget> _slicingView(BuildContext context) => [
        const SizedBox(height: 30),
        Text('Decoupage en couches...',
            style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: _progress, minHeight: 10),
        const SizedBox(height: 8),
        Text('${(_progress * 100).round()} %', textAlign: TextAlign.center),
      ];

  // ---- 3: ready ----

  List<Widget> _readyView(BuildContext context) {
    final r = _result!;
    final text = Theme.of(context).textTheme;
    final w = r.maxX - r.minX, d = r.maxY - r.minY;
    String n(double v, [int dec = 0]) => v.toStringAsFixed(dec).replaceAll('.', ',');
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              _stat(context, Icons.timer_outlined, _duration(r.seconds), 'duree'),
              _stat(context, Icons.scale_outlined, '${n(r.grams, 1)} g', '${n(r.filamentMeters, 1)} m'),
              _stat(context, Icons.layers_outlined, '${r.layers}', 'couches'),
            ]),
            const SizedBox(height: 8),
            Text('${n(w)} x ${n(d)} x ${n(r.height)} mm   -   ${_settings!.filament.label}',
                style: text.bodySmall),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Text('Couche ${_viewLayer + 1} sur ${r.layers}', style: text.titleSmall),
      const SizedBox(height: 6),
      LayerView(result: r, layer: _viewLayer, height: 260),
      Slider(
        value: _viewLayer.toDouble(),
        min: 0,
        max: (r.layers - 1).toDouble(),
        divisions: r.layers > 1 ? r.layers - 1 : null,
        onChanged: (v) => setState(() => _viewLayer = v.round()),
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        onPressed: _pc.connected ? _print : null,
        icon: const Icon(Icons.print),
        label: Text(_pc.connected ? 'Imprimer' : 'Imprimante non connectee'),
      ),
      TextButton(
          onPressed: () => setState(() => _phase = _Phase.settings),
          child: const Text('Modifier les reglages')),
      TextButton.icon(
        onPressed: () => shareBytes(_fileName!, _package!, 'application/octet-stream',
            text: 'Fichier decoupe par Linea Measure (Bambu Lab).'),
        icon: const Icon(Icons.ios_share, size: 18),
        label: const Text('Partager le fichier 3MF'),
      ),
    ];
  }

  Widget _stat(BuildContext context, IconData icon, String big, String small) => Column(children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 2),
        Text(big, style: Theme.of(context).textTheme.titleMedium),
        Text(small, style: Theme.of(context).textTheme.bodySmall),
      ]);

  // ---- 4: sending ----

  List<Widget> _sendingView(BuildContext context, String label, double? value) => [
        const SizedBox(height: 30),
        Text(label, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: value, minHeight: 10),
        if (value != null) ...[
          const SizedBox(height: 8),
          Text('${(value * 100).round()} %', textAlign: TextAlign.center),
        ],
        const SizedBox(height: 16),
        const Text('Ne fermez pas l\'application.', textAlign: TextAlign.center),
      ];

  // ---- 5: printing ----

  List<Widget> _printingView(BuildContext context) {
    final s = _pc.status;
    final text = Theme.of(context).textTheme;
    final paused = s.state == 'PAUSE';
    final done = s.state == 'FINISH';
    final failed = s.state == 'FAILED';
    return [
      Icon(
          done
              ? Icons.check_circle
              : failed
                  ? Icons.error_outline
                  : Icons.print,
          size: 64,
          color: done
              ? const Color(0xFF3DDC84)
              : failed
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).colorScheme.primary),
      const SizedBox(height: 8),
      Text(
          done
              ? 'Impression terminee'
              : failed
                  ? 'L\'impression a echoue'
                  : (paused ? 'En pause' : s.stateText),
          style: text.titleLarge,
          textAlign: TextAlign.center),
      const SizedBox(height: 12),
      if (s.percent != null) ...[
        LinearProgressIndicator(value: (s.percent ?? 0) / 100, minHeight: 10),
        const SizedBox(height: 6),
        Text(
            '${s.percent} %${s.remainingMin != null ? '   -   reste ${s.remainingMin} min' : ''}'
            '${s.layer != null && s.totalLayers != null && s.totalLayers! > 0 ? '   -   couche ${s.layer}/${s.totalLayers}' : ''}',
            textAlign: TextAlign.center),
      ],
      if (s.nozzle != null || s.bed != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
              '${s.nozzle != null ? 'Buse ${s.nozzle!.toStringAsFixed(0)} °C' : ''}'
              '${s.nozzle != null && s.bed != null ? '   -   ' : ''}'
              '${s.bed != null ? 'Plateau ${s.bed!.toStringAsFixed(0)} °C' : ''}',
              style: text.bodySmall,
              textAlign: TextAlign.center),
        ),
      const SizedBox(height: 16),
      if (!done && !failed)
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: paused ? _pc.resume : _pc.pause,
              icon: Icon(paused ? Icons.play_arrow : Icons.pause),
              label: Text(paused ? 'Reprendre' : 'Pause'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: _stop,
              icon: const Icon(Icons.stop),
              label: const Text('Arreter'),
            ),
          ),
        ]),
      if (done || failed) ...[
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Termine')),
      ],
    ];
  }

  List<Widget> _notStartedView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final reason = _pc.lastRefusal;
    return [
      const Icon(Icons.info_outline, size: 56, color: Color(0xFFFFB74D)),
      const SizedBox(height: 8),
      Text('Fichier envoye, impression non demarree',
          style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(
          _outcome == StartOutcome.refused
              ? 'L\'imprimante a refuse de demarrer${reason != null && reason.isNotEmpty ? ' (« $reason »)' : ''}.'
              : 'L\'imprimante n\'a pas repondu a l\'ordre de demarrage.',
          textAlign: TextAlign.center),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Lancez-la depuis l\'imprimante', style: text.titleSmall),
            const SizedBox(height: 6),
            Text('Le fichier « $_fileName » est sur la carte SD. Sur l\'ecran : Fichiers > carte SD > touchez le fichier > Imprimer.'),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton(onPressed: _print, child: const Text('Reessayer')),
      TextButton(
          onPressed: () => setState(() => _phase = _Phase.ready), child: const Text('Retour')),
    ];
  }

  List<Widget> _failedView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return [
      Icon(Icons.error_outline, size: 56, color: Theme.of(context).colorScheme.error),
      const SizedBox(height: 8),
      Text('Envoi impossible', style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(_error ?? '', textAlign: TextAlign.center),
      const SizedBox(height: 16),
      if (_package != null)
        OutlinedButton.icon(
          onPressed: () => shareBytes(_fileName!, _package!, 'application/octet-stream',
              text: 'Fichier decoupe par Linea Measure (Bambu Lab).'),
          icon: const Icon(Icons.ios_share),
          label: const Text('Partager le fichier 3MF'),
        ),
      FilledButton(
          onPressed: _result != null ? _print : () => setState(() => _phase = _Phase.settings),
          child: const Text('Reessayer')),
      TextButton(
          onPressed: () => setState(() => _phase = _result != null ? _Phase.ready : _Phase.settings),
          child: const Text('Retour')),
    ];
  }
}

class _Check extends StatelessWidget {
  const _Check(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.check_box_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]),
      );
}

/// One layer of the cut, as the nozzle will draw it: walls in blue, infill in grey, the layers below faint.
class LayerView extends StatelessWidget {
  const LayerView({super.key, required this.result, required this.layer, this.height = 240});

  final SliceResult result;
  final int layer;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(painter: _LayerPainter(result, layer, c.primary)),
      ),
    );
  }
}

class _LayerPainter extends CustomPainter {
  _LayerPainter(this.r, this.layer, this.accent);

  final SliceResult r;
  final int layer;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final w = r.maxX - r.minX, h = r.maxY - r.minY;
    const m = 14.0;
    final k = ((size.width - 2 * m) / (w + 6)) < ((size.height - 2 * m) / (h + 6))
        ? (size.width - 2 * m) / (w + 6)
        : (size.height - 2 * m) / (h + 6);
    final ox = (size.width - (w + 6) * k) / 2 + 3 * k - r.minX * k;
    final oy = (size.height + (h + 6) * k) / 2 - 3 * k + r.minY * k;
    Offset pt(double x, double y) => Offset(ox + x * k, oy - y * k);
    void draw(Float32List seg, Paint p) {
      final pts = <Offset>[];
      for (var i = 0; i + 3 < seg.length; i += 4) {
        pts
          ..add(pt(seg[i], seg[i + 1]))
          ..add(pt(seg[i + 2], seg[i + 3]));
      }
      canvas.drawPoints(ui.PointMode.lines, pts, p);
    }

    final line = Paint()
      ..strokeWidth = (0.42 * k).clamp(1.0, 4.0)
      ..strokeCap = StrokeCap.round;
    // the layer just under, faint, for the depth
    if (layer > 0) {
      final under = r.preview[layer - 1];
      draw(under.walls, line..color = accent.withValues(alpha: 0.18));
    }
    final cur = r.preview[layer];
    draw(cur.fill, line..color = const Color(0xFF9AA3AD).withValues(alpha: 0.85));
    draw(cur.walls, line..color = accent);
  }

  @override
  bool shouldRepaint(_LayerPainter old) => old.layer != layer || old.r != r;
}
