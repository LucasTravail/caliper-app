import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/gear.dart' show GearMesh;
import '../models/plate_mesh.dart' show buildPlateMesh;
import '../printer/bambu.dart';
import '../printer/bambu_slicer.dart';
import '../printer/bambu_print.dart'
    show printFileName, projectFileCommand, fileUrls, FtpsUploader;
import '../printer/printer_client.dart';
import '../printer/slicer.dart';
import 'account_page.dart';
import 'gear_details.dart' show shareBytes;
import 'gear_widgets.dart' show GearViewer, renderMeshPng;
import 'printer_parts_art.dart';
import 'tool_icons.dart';

enum _Phase {
  settings,
  slicing,
  sending,
  starting,
  printing,
  notStarted,
  failed,
  sent
}

/// The colours offered when the filament is not read from the AMS.
const List<(String, String)> _swatches = [
  ('Blanc', 'FFFFFF'),
  ('Noir', '1A1A1A'),
  ('Gris', '9AA3AD'),
  ('Rouge', 'D32F2F'),
  ('Orange', 'F57C00'),
  ('Jaune', 'FBC02D'),
  ('Vert', '388E3C'),
  ('Bleu', '1976D2'),
  ('Violet', '7B1FA2'),
  ('Rose', 'EC407A'),
  ('Marron', '6D4C41'),
];

/// Printing from the phone: the part on the plate in 3D, the filament (read from the AMS and matched to its Bambu Studio profile,
/// or another profile: Bambu Lab, Generic, other brands), how fine, then one button that has it sliced by Bambu Studio on the server,
/// asks for a last go, sends it and starts it.
class PrintPage extends StatefulWidget {
  const PrintPage({
    super.key,
    required this.printer,
    required this.parts,
    required this.title,
    this.slicer,
    this.uploader,
    this.startWait = const Duration(seconds: 12),
  });

  final PrinterClient printer;

  /// The parts that can be printed (the user picks which ones).
  final List<SlicePart> parts;
  final String title;

  /// The slicing (Bambu Studio on the server by default; the tests give their own), and the file transfer.
  final BambuSlicerApi? slicer;
  final FtpsUploader? uploader;

  /// How long to wait for the printer to show that it started.
  final Duration startWait;

  /// Draws the part for the printer's screen (the tests give a quick one: a real drawing needs the real engine).
  static Future<Uint8List?> Function(GearMesh mesh, int size, Color color)
      drawPicture = (m, size, color) =>
          renderMeshPng(m, size: size, color: color, smooth: true);

  @override
  State<PrintPage> createState() => _PrintPageState();
}

class _PrintPageState extends State<PrintPage> {
  _Phase _phase = _Phase.settings;
  late final Set<int> _picked = {
    for (var i = 0; i < widget.parts.length; i++) i
  };

  // the filament: a slot of the AMS (or the external spool), its Bambu Studio profile (or one chosen), a colour
  AmsTray? _tray;
  bool _external = false;
  String? _pickedProfile;
  String _colorHex = 'FFFFFF';
  List<BambuFilament> _profiles = const [];
  String _profilesFor = '';
  String? _profilesError;
  bool _supports = false;

  // the calibrations the printer does before printing: all off by default (the start is much faster), remembered
  bool _bedLevel = false, _vibration = false, _flowCali = false;
  static const _calKeys = ('print_cal_bed', 'print_cal_vibration', 'print_cal_flow');

  /// How fine, as a share of the nozzle diameter: 0.3 fine, 0.4 beautiful, 0.5 standard, 0.7 fast (0.12 / 0.16 / 0.20 / 0.28 mm for a 0.4 nozzle).
  double _layerFactor = 0.5;
  int _walls = 3, _infill = 15;

  // the scene
  GearMesh? _scene, _plate;
  bool _fits = true;
  String? _fitProblem;

  Uint8List? _package;
  BambuSlice? _lastResult;
  bool _wantStart =
      true; // the last request was a print (true) or only a transfer (false)
  String? _fileName;
  String? _error;
  int _sent = 0, _total = 1;
  StartOutcome? _outcome;

  PrinterClient get _pc => widget.printer;
  late final BambuSlicerApi _slicer = widget.slicer ?? BambuServerSlicer();
  BambuModel get _model => _pc.printer?.model ?? bambuModels.first;

  @override
  void initState() {
    super.initState();
    _rebuildScene();
    _loadCalibrations();
    _pc.addListener(_onPrinter);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onPrinter());
  }

  @override
  void dispose() {
    _pc.removeListener(_onPrinter);
    super.dispose();
  }

  /// The AMS is read when the printer answers: pick the slot in use, or the first loaded one, until the user chooses.
  void _onPrinter() {
    if (!mounted) return;
    _loadProfiles();
    if (_tray != null || _external) return;
    final loaded = _pc.status.loaded;
    if (loaded.isEmpty) return;
    final now = _pc.status.trayNow;
    final pick = loaded.firstWhere((t) => t.globalIndex == now,
        orElse: () => loaded.first);
    setState(() => _choose(pick));
  }

  Future<void> _loadCalibrations() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _bedLevel = p.getBool(_calKeys.$1) ?? false;
      _vibration = p.getBool(_calKeys.$2) ?? false;
      _flowCali = p.getBool(_calKeys.$3) ?? false;
    });
  }

  Future<void> _saveCalibrations() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_calKeys.$1, _bedLevel);
    await p.setBool(_calKeys.$2, _vibration);
    await p.setBool(_calKeys.$3, _flowCali);
  }

  void _choose(AmsTray t) {
    _tray = t;
    _external = t.external;
    _pickedProfile = null;
    if (t.colorHex.isNotEmpty) _colorHex = t.colorHex;
  }

  /// The filament profiles Bambu Studio offers for this printer and nozzle (asked again if they change).
  Future<void> _loadProfiles() async {
    final key = '${_model.id}/$_nozzle';
    if (key == _profilesFor) return;
    _profilesFor = key;
    try {
      final all = await _slicer.filaments(_model.id, _nozzle);
      if (!mounted || key != _profilesFor) return;
      setState(() {
        _profiles = all;
        _profilesError = null;
      });
    } on SliceException catch (e) {
      if (!mounted || key != _profilesFor) return;
      setState(() {
        _profilesError = e.message;
        _profilesFor = ''; // asked again next time
      });
    }
  }

  /// The nozzle on the printer, as it reports it (0.4 when it did not say).
  double get _nozzle =>
      (_pc.status.nozzleDiameter ?? 0.4).clamp(0.2, 1.0).toDouble();

  /// The layer height for the nozzle: a share of its diameter, to the nearest 0.02 mm.
  double get _layerHeight => ((_nozzle * _layerFactor) * 50).round() / 50;

  List<SlicePart> get _chosen =>
      [for (final i in _picked.toList()..sort()) widget.parts[i]];

  /// The parts laid out on the plate, with a slab under them.
  void _rebuildScene() {
    final arr = arrangeParts(_chosen, _model.bedX, _model.bedY);
    const m = 18.0;
    final x0 = math.max(0.0, arr.minX - m),
        x1 = math.min(_model.bedX, arr.maxX + m);
    final y0 = math.max(0.0, arr.minY - m),
        y1 = math.min(_model.bedY, arr.maxY + m);
    final slab = buildPlateMesh(0, 0, 2, [], outline: [
      Offset(x0, y0),
      Offset(x1, y0),
      Offset(x1, y1),
      Offset(x0, y1),
    ]);
    final t = Float32List.fromList(slab.tris);
    for (var i = 2; i < t.length; i += 3) {
      t[i] -= 2; // under the plate level
    }
    _scene = GearMesh(arr.tris);
    _plate = GearMesh(t);
    final w = arr.maxX - arr.minX, d = arr.maxY - arr.minY;
    _fits = w <= _model.bedX - 10 &&
        d <= _model.bedY - 10 &&
        arr.height <= _model.maxZ - 5;
    _fitProblem = _fits
        ? null
        : 'Ne tient pas sur le plateau (${_model.bedX.round()} x ${_model.bedY.round()} mm) : imprimez les pieces une par une.';
  }

  /// The profile used: the one chosen, else the one of the AMS spool (same filament id, else Generic of its type).
  BambuFilament? get _profile {
    final n = _pickedProfile;
    if (n != null) {
      for (final f in _profiles) {
        if (f.name == n) return f;
      }
    }
    return profileForSpool(_profiles, _tray?.infoIdx ?? '', _tray?.type ?? '');
  }

  Color get _partColor {
    final v = int.tryParse(_colorHex, radix: 16);
    return v == null ? const Color(0xFF96AABE) : Color(0xFF000000 | v);
  }

  BambuSliceJob _job({Uint8List? thumb, Uint8List? small}) => BambuSliceJob(
        thumb: thumb,
        thumbSmall: small,
        model: _model.id,
        nozzle: _nozzle,
        parts: _chosen,
        filament: _profile?.name,
        infoIdx: _tray?.infoIdx ?? '',
        type: _tray?.type ?? '',
        colorHex: _colorHex,
        layer: _layerHeight,
        walls: _walls,
        infill: _infill,
        supports: _supports,
      );

  Future<Uint8List?> _picture(int size) async {
    try {
      // a white filament drawn white is washed out: very light colours are drawn a little darker, as Bambu Studio does
      final c = _partColor;
      final light = c.computeLuminance() > 0.7;
      return await PrintPage.drawPicture(_scene!, size,
          light ? Color.lerp(c, const Color(0xFF6E7378), 0.3)! : c);
    } catch (_) {
      return null; // a print without a picture is still a print
    }
  }

  String get _filamentText {
    final t = _tray;
    final base =
        _profile?.label ?? (t == null || t.type.isEmpty ? 'Filament' : t.type);
    if (t == null || t.external)
      return _external ? '$base, bobine externe' : base;
    return '$base, ${t.where.toLowerCase()}';
  }

  // ---- the print ----

  /// Cuts the part, then sends it. [start] false only puts the file on the printer's SD card; true also starts it.
  Future<void> _print({required bool start}) async {
    _wantStart = start;
    setState(() {
      _phase = _Phase.slicing;
      _error = null;
    });
    // the picture the printer shows on its screen and in its file list
    final thumb = await _picture(512), small = await _picture(128);
    if (!mounted) return;
    final job = _job(thumb: thumb, small: small);
    BambuSlice r;
    try {
      r = await _slicer.slice(job);
    } on SliceException catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.settings;
          _error = e.message;
        });
      }
      return;
    }
    if (!mounted) return;
    _package = r.file;
    _lastResult = r;
    _fileName = printFileName(widget.title);

    // a print asks for a last go; only sending the file touches nothing on the printer
    if (start) {
      setState(() =>
          _phase = _Phase.settings); // the settings stay behind the dialog
      final go = await _confirm(r);
      if (go != true || !mounted) {
        if (mounted) setState(() => _phase = _Phase.settings);
        return;
      }
    }
    await _send(start: start);
  }

  Future<bool?> _confirm(BambuSlice r) {
    String n(double v, [int d = 0]) =>
        v.toStringAsFixed(d).replaceAll('.', ',');
    return showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Lancer l\'impression ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                      color: _partColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white54))),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(_filamentText,
                      style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 4),
            Text(
                '${_duration(r.seconds)}   -   ${n(r.grams, 1)} g${r.layers != null ? '   -   ${r.layers} couches' : ''}'),
            const SizedBox(height: 12),
            const _Check('Le plateau est propre et libre.'),
            const _Check('Une carte SD est dans l\'imprimante.'),
            const _Check(
                'Restez pres de l\'imprimante pour la premiere couche.'),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Imprimer')),
        ],
      ),
    );
  }

  Future<void> _send({required bool start}) async {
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
    if (!start) {
      setState(() => _phase = _Phase.sent);
      return;
    }
    await _startNow();
  }

  /// Tells the printer to start the file that is on its SD card, on the filament chosen.
  Future<void> _startNow() async {
    final p = _pc.printer;
    if (p == null || _package == null) return;
    setState(() => _phase = _Phase.starting);
    // the external spool, when chosen without the printer having described it
    final tray =
        _tray ?? (_external ? const AmsTray(amsId: 254, slot: 254) : null);
    // where the printer finds the file depends on its storage (SD card, or the USB drive of the H2 series): try the addresses in
    // turn, as long as the refusal is about the file and not about the printer itself
    var outcome = StartOutcome.silent;
    for (final url in fileUrls(_fileName!)) {
      outcome = await _pc.sendStart(
          projectFileCommand(
              fileName: _fileName!,
              title: widget.title,
              model: p.model,
              tray: tray,
              md5: md5.convert(_package!).toString(),
              bedLevelling: _bedLevel,
              vibration: _vibration,
              flowCali: _flowCali,
              url: url),
          wait: widget.startWait);
      if (outcome != StartOutcome.refused) break;
      final r = _pc.lastRefusal;
      if (developerModeHint(r) != null || errorStateHint(r) != null)
        break; // another address would not help
      if (!mounted) return;
    }
    if (!mounted) return;
    setState(() {
      _outcome = outcome;
      _phase =
          outcome == StartOutcome.started ? _Phase.printing : _Phase.notStarted;
    });
  }

  Future<void> _stop() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Arreter l\'impression ?'),
        content: const Text(
            'L\'impression en cours sera annulee et ne pourra pas reprendre.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Continuer')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Arreter')),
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

  // ---- screen ----

  @override
  Widget build(BuildContext context) {
    final busy = _phase == _Phase.slicing ||
        _phase == _Phase.sending ||
        _phase == _Phase.starting;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Imprimer')),
        body: ListenableBuilder(
          listenable: _pc,
          builder: (context, _) => ListView(
            // room under the last button for the phone's own navigation bar
            padding: EdgeInsets.fromLTRB(
                16, 16, 16, 24 + MediaQuery.viewPaddingOf(context).bottom),
            children: [
              _printerCard(context),
              const SizedBox(height: 12),
              ...switch (_phase) {
                _Phase.settings => _settingsView(context),
                _Phase.slicing => _slicingView(context),
                _Phase.sending => _sendingView(context,
                    'Envoi du fichier a l\'imprimante', _sent / _total),
                _Phase.starting =>
                  _sendingView(context, 'Demarrage de l\'impression...', null),
                _Phase.printing => _printingView(context),
                _Phase.notStarted => _notStartedView(context),
                _Phase.failed => _failedView(context),
                _Phase.sent => _sentView(context),
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _printerCard(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final p = _pc.printer;
    final ok = _pc.connected;
    return Card(
      child: ListTile(
        leading: ToolIcon(ToolKind.printer,
            size: 30, color: ok ? c.primary : c.outline),
        title: Text(
            p == null ? 'Aucune imprimante' : 'Bambu Lab ${p.model.label}'),
        subtitle: Text(ok
            ? 'Connectee   -   ${_pc.status.stateText}'
            : (p == null ? 'A connecter dans Mon compte' : 'Non connectee')),
        trailing: ok
            ? const Icon(Icons.check_circle, color: Color(0xFF3DDC84))
            : TextButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => AccountPage(printer: _pc))),
                child: const Text('Connecter')),
      ),
    );
  }

  // ---- settings ----

  List<Widget> _settingsView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    Widget title(String t) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          child: Text(t, style: text.titleSmall),
        );
    final loaded = _pc.status.loaded;
    final manualColor = _tray == null || _tray!.colorHex.isEmpty;
    return [
      if (_pc.connected && (_pc.status.printError ?? 0) != 0)
        _errorCard(context),
      if (_pc.connected && _pc.status.sdCard == false)
        Card(
          color: c.errorContainer,
          child: const ListTile(
            leading: Icon(Icons.sd_card_alert),
            title: Text('Ni carte SD ni cle USB dans l\'imprimante'),
            subtitle: Text(
                'Elle refuse les fichiers envoyes par le reseau : inserez une carte microSD ou une cle USB.'),
          ),
        ),
      // the part on the plate
      GearViewer(
          mesh: _scene!,
          plate: _plate,
          color: _partColor,
          height: 280,
          yaw: 0.6,
          pitch: 0.95),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
            _fits
                ? 'Sur le plateau ${_model.label}  -  ${_model.bedX.round()} x ${_model.bedY.round()} mm'
                : _fitProblem!,
            style: text.bodySmall?.copyWith(color: _fits ? null : c.error)),
      ),
      const SizedBox(height: 10),
      // what is in the printer: the nozzle it reports, the plate the slicing is made for
      Row(children: [
        Expanded(
            child: _hardware(
                context,
                NozzleArt(_nozzle),
                'Buse ${_nozzle.toString().replaceAll('.', ',')} mm',
                'Lue sur l\'imprimante')),
        const SizedBox(width: 10),
        Expanded(
            child: _hardware(context, const PlateArt(), 'PEI texturee',
                'Plaque de decoupe')),
      ]),
      if (widget.parts.length > 1) ...[
        title('Quoi imprimer'),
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
                _rebuildScene();
              }),
            ),
        ]),
      ],
      title('Filament'),
      if (loaded.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final t in loaded) _trayTile(context, t),
          if (!loaded.any((t) => t.external))
            _trayTile(
                context, const AmsTray(amsId: 254, slot: 254, type: 'Autre')),
        ])
      else
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
              _pc.connected
                  ? 'Lecture de l\'AMS... ou choisissez la matiere et la couleur ci-dessous.'
                  : 'Imprimante non connectee : choisissez la matiere et la couleur.',
              style: text.bodySmall),
        ),
      const SizedBox(height: 6),
      _profileTile(context),
      if (manualColor) ...[
        const SizedBox(height: 10),
        Text('Couleur', style: text.labelLarge),
        const SizedBox(height: 6),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final s in _swatches)
            Tooltip(
              message: s.$1,
              child: GestureDetector(
                onTap: () => setState(() => _colorHex = s.$2),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Color(0xFF000000 | int.parse(s.$2, radix: 16)),
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: _colorHex == s.$2 ? c.primary : Colors.white24,
                        width: _colorHex == s.$2 ? 3 : 1),
                  ),
                ),
              ),
            ),
        ]),
      ],
      title('Finition'),
      SegmentedButton<double>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 0.3, label: Text('Fine')),
          ButtonSegment(value: 0.4, label: Text('Belle')),
          ButtonSegment(value: 0.5, label: Text('Standard')),
          ButtonSegment(value: 0.7, label: Text('Rapide')),
        ],
        selected: {_layerFactor},
        onSelectionChanged: (s) => setState(() => _layerFactor = s.first),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
            'Couches de ${_layerHeight.toStringAsFixed(2).replaceAll('.', ',')} mm',
            style: text.bodySmall),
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
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Supports'),
        value: _supports,
        onChanged: (v) => setState(() => _supports = v),
      ),
      title('Calibrations avant l\'impression'),
      Text(
          _bedLevel || _vibration || _flowCali
              ? 'L\'imprimante les fait avant de commencer : demarrage plus long.'
              : 'Aucune : l\'impression demarre tout de suite.',
          style: Theme.of(context).textTheme.bodySmall),
      for (final (label, on, set) in [
        ('Nivellement du plateau', _bedLevel, (bool v) => _bedLevel = v),
        ('Vibrations', _vibration, (bool v) => _vibration = v),
        ('Debit du filament', _flowCali, (bool v) => _flowCali = v),
      ])
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(label),
          value: on,
          onChanged: (v) {
            setState(() => set(v));
            _saveCalibrations();
          },
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Card(
            color: c.errorContainer,
            child: Padding(
                padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        ),
      const SizedBox(height: 22),
      FilledButton.icon(
        onPressed: (_pc.connected && _fits) ? () => _print(start: true) : null,
        icon: const Icon(Icons.print),
        label: Text(_pc.connected ? 'Imprimer' : 'Imprimante non connectee'),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: (_pc.connected && _fits) ? () => _print(start: false) : null,
        icon: const Icon(Icons.send_to_mobile),
        label: const Text('Envoyer a l\'imprimante (sans lancer)'),
      ),
    ];
  }

  Widget _hardware(BuildContext context, Widget art, String title, String sub) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          art,
          const SizedBox(width: 8),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: text.titleSmall, overflow: TextOverflow.ellipsis),
              Text(sub, style: text.bodySmall, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      ),
    );
  }

  /// The Bambu Studio profile of the filament, and a button to take another one.
  Widget _profileTile(BuildContext context) {
    final p = _profile;
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        title: Text(p?.label ??
            (_profilesError == null
                ? 'Profils Bambu Studio...'
                : 'Profils indisponibles')),
        subtitle: Text(
            p != null
                ? '${p.vendor == 'Generic' ? 'Generique' : p.vendor}${p.temp > 0 ? '   -   buse ${p.temp} °C' : ''}'
                : (_profilesError ?? ''),
            style: text.bodySmall),
        trailing: TextButton(
            onPressed: _profiles.isEmpty ? null : _pickProfile,
            child: const Text('Changer')),
      ),
    );
  }

  Future<void> _pickProfile() async {
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) =>
          FilamentPicker(profiles: _profiles, selected: _profile?.name),
    );
    if (name != null && mounted) setState(() => _pickedProfile = name);
  }

  /// The printer holds an error (from a failed job): it refuses to start until it is dismissed.
  Widget _errorCard(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final err = _pc.status.printError ?? 0;
    return Card(
      color: c.errorContainer,
      child: ListTile(
        leading: const Icon(Icons.warning_amber),
        title: Text(
            'L\'imprimante signale une erreur (0x${err.toRadixString(16).toUpperCase()})'),
        subtitle: const Text(
            'Elle refuse de demarrer tant qu\'elle n\'est pas validee sur son ecran.'),
        trailing:
            TextButton(onPressed: _pc.clearError, child: const Text('Effacer')),
      ),
    );
  }

  /// One filament slot: its colour, material and place. Touch it to print with it.
  Widget _trayTile(BuildContext context, AmsTray t) {
    final c = Theme.of(context).colorScheme;
    final on = _tray != null
        ? _tray!.globalIndex == t.globalIndex && _tray!.amsId == t.amsId
        : (_external && t.external);
    final isOther = t.external && t.type == 'Autre';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() {
        if (isOther) {
          _tray = null;
          _external = true;
        } else {
          _choose(t);
        }
      }),
      child: Container(
        width: 150,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: on ? c.primaryContainer : c.surfaceContainerHigh,
          border:
              Border.all(color: on ? c.primary : Colors.transparent, width: 2),
        ),
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.color ?? Colors.transparent,
              border: Border.all(color: Colors.white38),
            ),
            child: t.color == null
                ? const Icon(Icons.help_outline, size: 16)
                : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(isOther ? 'Bobine externe' : (t.type.isEmpty ? '?' : t.type),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis),
              Text(
                  isOther
                      ? 'sans AMS'
                      : (t.external
                          ? 'externe'
                          : 'AMS ${t.amsId >= 128 ? 'HT' : t.amsId + 1}  -  ${t.slot + 1}'),
                  style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ]),
      ),
    );
  }

  // ---- cutting, sending ----

  List<Widget> _slicingView(BuildContext context) => [
        const SizedBox(height: 30),
        Text('Decoupage par Bambu Studio...',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center),
        const SizedBox(height: 16),
        const LinearProgressIndicator(minHeight: 10),
      ];

  List<Widget> _sendingView(
          BuildContext context, String label, double? value) =>
      [
        const SizedBox(height: 30),
        Text(label,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: value, minHeight: 10),
        if (value != null) ...[
          const SizedBox(height: 8),
          Text('${(value * 100).round()} %', textAlign: TextAlign.center),
        ],
        const SizedBox(height: 16),
        const Text('Ne fermez pas l\'application.',
            textAlign: TextAlign.center),
      ];

  // ---- printing ----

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
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: _stop,
              icon: const Icon(Icons.stop),
              label: const Text('Arreter'),
            ),
          ),
        ]),
      if (done || failed)
        FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Termine')),
    ];
  }

  List<Widget> _notStartedView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final reason = _pc.lastRefusal;
    final err = _pc.status.printError;
    return [
      const Icon(Icons.info_outline, size: 56, color: Color(0xFFFFB74D)),
      const SizedBox(height: 8),
      Text('Fichier envoye, impression non demarree',
          style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(
          developerModeHint(reason) ??
              errorStateHint(reason) ??
              (_outcome == StartOutcome.refused
                  ? 'L\'imprimante a refuse de demarrer${reason != null && reason.isNotEmpty ? ' (« $reason »)' : ''}.'
                  : 'L\'imprimante n\'a pas repondu a l\'ordre de demarrage.'),
          textAlign: TextAlign.center),
      if (err != null && err != 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
              'Code d\'erreur de l\'imprimante : 0x${err.toRadixString(16).toUpperCase()}',
              textAlign: TextAlign.center),
        ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Regardez l\'ecran de l\'imprimante', style: text.titleSmall),
            const SizedBox(height: 6),
            const Text(
                'Elle attend peut-etre une confirmation (filament, plateau). Sinon, lancez le fichier vous-meme : Fichiers > cle USB ou carte SD > le fichier > Imprimer.'),
            const SizedBox(height: 4),
            Text('Fichier : $_fileName', style: text.bodySmall),
          ]),
        ),
      ),
      if (_pc.exchanges.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Details techniques'),
          children: [
            for (final e in _pc.exchanges)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SelectableText(e,
                    style:
                        const TextStyle(fontFamily: 'monospace', fontSize: 11)),
              ),
          ],
        ),
      const SizedBox(height: 8),
      FilledButton(
          onPressed: _startNow, child: const Text('Reessayer le demarrage')),
      TextButton.icon(
        onPressed: () => shareBytes(
            _fileName!, _package!, 'application/octet-stream',
            text: 'Fichier decoupe par Linea Measure (Bambu Lab).'),
        icon: const Icon(Icons.ios_share, size: 18),
        label: const Text('Partager le fichier 3MF'),
      ),
      TextButton(
          onPressed: () => setState(() => _phase = _Phase.settings),
          child: const Text('Retour')),
    ];
  }

  List<Widget> _sentView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final r = _lastResult;
    return [
      const Icon(Icons.check_circle, size: 64, color: Color(0xFF3DDC84)),
      const SizedBox(height: 8),
      Text('Fichier envoye',
          style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      const Text(
          'Il est sur le stockage de l\'imprimante (cle USB ou carte SD), rien n\'a ete lance.',
          textAlign: TextAlign.center),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Pour l\'imprimer', style: text.titleSmall),
            const SizedBox(height: 6),
            const Text(
                'Sur l\'ecran de l\'imprimante : Fichiers > cle USB ou carte SD > le fichier > Imprimer.'),
            const SizedBox(height: 4),
            Text('Fichier : $_fileName', style: text.bodySmall),
            if (r != null)
              Text(
                  '${_duration(r.seconds)}   -   ${r.grams.toStringAsFixed(1).replaceAll('.', ',')} g   -   $_filamentText',
                  style: text.bodySmall),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: () async {
          final go = r == null ? true : await _confirm(r);
          if (go == true && mounted) await _startNow();
        },
        icon: const Icon(Icons.print),
        label: const Text('Lancer l\'impression maintenant'),
      ),
      TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Termine')),
    ];
  }

  List<Widget> _failedView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return [
      Icon(Icons.error_outline,
          size: 56, color: Theme.of(context).colorScheme.error),
      const SizedBox(height: 8),
      Text('Envoi impossible',
          style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(_error ?? '', textAlign: TextAlign.center),
      const SizedBox(height: 16),
      if (_package != null)
        OutlinedButton.icon(
          onPressed: () => shareBytes(
              _fileName!, _package!, 'application/octet-stream',
              text: 'Fichier decoupe par Linea Measure (Bambu Lab).'),
          icon: const Icon(Icons.ios_share),
          label: const Text('Partager le fichier 3MF'),
        ),
      FilledButton(
          onPressed: _package != null
              ? () => _send(start: _wantStart)
              : () => setState(() => _phase = _Phase.settings),
          child: const Text('Reessayer')),
      TextButton(
          onPressed: () => setState(() => _phase = _Phase.settings),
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

/// One layer of the cut, as the nozzle will draw it: walls in blue, infill in grey, the layer below faint.
class LayerView extends StatelessWidget {
  const LayerView(
      {super.key,
      required this.result,
      required this.layer,
      this.height = 240});

  final SliceResult result;
  final int layer;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
          color: Colors.black, borderRadius: BorderRadius.circular(12)),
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
    final k = math.min(
        (size.width - 2 * m) / (w + 6), (size.height - 2 * m) / (h + 6));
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
    if (layer > 0)
      draw(r.preview[layer - 1].walls,
          line..color = accent.withValues(alpha: 0.18));
    final cur = r.preview[layer];
    draw(cur.fill,
        line..color = const Color(0xFF9AA3AD).withValues(alpha: 0.85));
    draw(cur.walls, line..color = accent);
  }

  @override
  bool shouldRepaint(_LayerPainter old) => old.layer != layer || old.r != r;
}

/// All the filament profiles of Bambu Studio for the printer: Bambu Lab, Generic, then the other brands, with a search.
class FilamentPicker extends StatefulWidget {
  const FilamentPicker({super.key, required this.profiles, this.selected});
  final List<BambuFilament> profiles;
  final String? selected;

  @override
  State<FilamentPicker> createState() => _FilamentPickerState();
}

class _FilamentPickerState extends State<FilamentPicker> {
  String _q = '';

  static String _group(BambuFilament f) => switch (f.vendor) {
        'Bambu Lab' => 'Bambu Lab',
        'Generic' => 'Generique',
        _ => 'Autres marques',
      };

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final f in widget.profiles)
        if (q.isEmpty ||
            f.label.toLowerCase().contains(q) ||
            f.type.toLowerCase().contains(q) ||
            f.vendor.toLowerCase().contains(q))
          f
    ];
    final rows = <Widget>[];
    String? last;
    for (final f in shown) {
      final g = _group(f);
      if (g != last) {
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(g, style: Theme.of(context).textTheme.titleSmall),
        ));
        last = g;
      }
      rows.add(ListTile(
        dense: true,
        title: Text(f.label),
        subtitle: Text(
            '${f.type}${f.vendor != 'Bambu Lab' && f.vendor != 'Generic' ? '   -   ${f.vendor}' : ''}${f.temp > 0 ? '   -   ${f.temp} °C' : ''}'),
        trailing: f.name == widget.selected ? const Icon(Icons.check) : null,
        onTap: () => Navigator.pop(context, f.name),
      ));
    }
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Chercher (PLA, PETG, Polymaker...)'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: ListView(
              padding: EdgeInsets.only(
                  bottom: 16 + MediaQuery.viewPaddingOf(context).bottom),
              children: rows),
        ),
      ]),
    );
  }
}
