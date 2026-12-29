import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/plate_vision.dart';
import '../ble/caliper_client.dart';
import '../dxf/dxf.dart';
import '../models/gear.dart' show GearMesh, writeBinaryStl;
import '../models/plate.dart';
import '../models/plate_library.dart';
import '../models/plate_mesh.dart';
import 'ai_model_picker.dart' show AiModelPicker, usd;
import 'connection_chip.dart';
import 'gear_details.dart' show shareBytes;
import 'gear_widgets.dart' show GearViewer;
import 'library_page.dart';
import 'premium.dart';
import 'guided_measure.dart';
import 'plate_painter.dart';
import 'sketch_editor.dart';

/// Photo of a plate -> shape recognised by the AI -> the user measures A, B, C... with the Caliper -> DXF to send by mail.
class PlatePage extends StatefulWidget {
  const PlatePage({super.key, required this.client});

  final CaliperClient client;

  @override
  State<PlatePage> createState() => _PlatePageState();
}

enum _Stage { start, analyzing, review, measure, result }

class _PlatePageState extends State<PlatePage> {
  _Stage _stage = _Stage.start;
  Uint8List? _photo;
  PlatePlan? _plan;
  PlateAnalysis? _analysis; // null for the demo plate: no AI call, no cost
  String? _error;
  Map<String, double> _values = {}; // the raw measures, by letter
  List<String> _missing = [];
  Set<int> _sizeSame =
      {}; // groups of holes of the same size (indices in Plate.sizeGroups): diameter measured once
  int _sameLevel =
      0; // 0 = every hole measured, 1 = same diameter, 2 = identical holes
  Set<int> _same =
      {}; // groups of identical holes (indices in Plate.similarGroups) measured only once
  double _roundStep = 0.1; // rounding of the measures in mm, 0 = exact
  AiModel _model =
      AiModel.maximum; // how intelligent (and expensive) the photo analysis is
  Plate?
      _aiPlate; // what the AI found, to come back to after editing the sketch
  bool _edited = false;
  bool _withThickness =
      false; // also measure the thickness, to send the plate in 3D
  final TextEditingController _title = TextEditingController(text: 'plaque');

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final s = p.getDouble('round_step');
      if (s != null && mounted) setState(() => _roundStep = s);
    });
    AiSettings.load().then((m) {
      if (mounted) setState(() => _model = m);
    });
  }

  /// The list of measures for [plate] with the options chosen (identical holes, thickness).
  PlatePlan _planOf(Plate plate) => PlatePlan.of(plate,
      sameGroups: _same, sizeGroups: _sizeSame, withThickness: _withThickness);

  void _setThickness(bool on) {
    setState(() {
      _withThickness = on;
      _plan = _planOf(_plan!.plate);
    });
  }

  String? _meshKey;
  GearMesh? _meshCache;

  /// The solid plate (kept while the measures do not change: it is rebuilt only when they do).
  GearMesh _plateMesh(PlatePlan plan, Map<String, double> eff, double t) {
    final key =
        '${eff.entries.map((e) => '${e.key}=${e.value}').join(',')}|${_same.join(',')}|${_sizeSame.join(',')}|$t';
    if (key != _meshKey) {
      _meshKey = key;
      _meshCache = buildPlateMesh(
          eff['A']!, eff['B']!, t, plan.holePolygons(eff),
          outline: plan.outlinePolygon(eff));
    }
    return _meshCache!;
  }

  /// Keeps this plate (shape, measures, options, photo) in the library.
  Future<void> _savePlate() async {
    final typed = _title.text.trim();
    final name = (typed.isEmpty || typed == 'plaque')
        ? SavedPlate.autoName(_effective)
        : typed;
    await PlateStore.save(
      name: name,
      plate: _plan!.plate,
      sameGroups: _same,
      sizeGroups: _sizeSame,
      withThickness: _withThickness,
      values: _values,
      roundStep: _roundStep,
      photo: _photo,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('« $name » enregistre dans la bibliotheque.'),
      action: SnackBarAction(
        label: 'Voir',
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => LibraryPage(
                client: widget.client, filter: LibraryFilter.plates))),
      ),
    ));
  }

  Future<void> _setModel(AiModel m) async {
    setState(() => _model = m);
    await AiSettings.save(m);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  /// The name typed by the user, made safe for a file name (no / \ : * ? " < > |), "plaque" if empty.
  String get _fileBase {
    final t = _title.text
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\.dxf$', caseSensitive: false), '')
        .trim();
    return t.isEmpty ? 'plaque' : t;
  }

  /// Opens the sketch to add / remove / move holes, then rebuilds the list of dimensions.
  Future<void> _editSketch() async {
    final edited = await Navigator.of(context).push<Plate>(
      MaterialPageRoute(builder: (_) => SketchEditorPage(plate: _plan!.plate)),
    );
    if (edited == null || !mounted) return;
    setState(() {
      _plan = _planOf(edited);
      _same = {};
      _sizeSame = {};
      _sameLevel = 0;
      _edited = true;
    });
  }

  void _backToAi() {
    final p = _aiPlate;
    if (p == null) return;
    setState(() {
      _plan = _planOf(p);
      _same = {};
      _sizeSame = {};
      _sameLevel = 0;
      _edited = false;
    });
  }

  /// Taking the photo costs money: warn first if the caliper is not connected (no point measuring without it).
  Future<bool> _caliperReady() async {
    if (widget.client.isLive) return true;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Le Caliper n\'est pas connecte'),
        content: const Text(
          'Sans Caliper vous devrez saisir toutes les mesures a la main. Connectez-le avant la photo : '
          'l\'analyse de la photo est payante et vous ne voudrez pas la refaire.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'go'),
              child: const Text('Continuer sans')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, 'connect'),
              child: const Text('Connecter d\'abord')),
        ],
      ),
    );
    if (choice == 'connect' && mounted) {
      await showCaliperSheet(context, widget.client);
      return false;
    }
    return choice == 'go';
  }

  /// The measures as they go into the drawing: raw values rounded to [_roundStep].
  Map<String, double> get _effective =>
      {for (final e in _values.entries) e.key: roundTo(e.value, _roundStep)};

  Future<void> _setRound(double step) async {
    setState(() => _roundStep = step);
    (await SharedPreferences.getInstance()).setDouble('round_step', step);
  }

  /// 0 = every hole measured, 1 = same diameter measured once, 2 = identical holes (same sides too) measured once.
  void _setSameLevel(int level) {
    final p = _plan!.plate;
    setState(() {
      _sameLevel = level;
      _sizeSame = level >= 1
          ? {for (var i = 0; i < p.sizeGroups().length; i++) i}
          : <int>{};
      _same = level >= 2
          ? {for (var i = 0; i < p.similarGroups().length; i++) i}
          : <int>{};
      _plan = _planOf(p);
    });
  }

  Future<void> _pick(ImageSource source) async {
    if (!await _caliperReady() || !mounted) return;
    final key = await ApiKeyStore.read();
    if (key == null) {
      if (!mounted) return;
      await _askKey();
      if (await ApiKeyStore.read() == null) return;
    }
    final file = await ImagePicker().pickImage(
        source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    setState(() {
      _photo = bytes;
      _error = null;
      _stage = _Stage.analyzing;
    });
    try {
      final analysis = await PlateVision.analyze(
          bytes, (await ApiKeyStore.read())!,
          model: _model);
      AiUsage.add(analysis.costUsd, analysis.inputTokens,
          analysis.outputTokens); // running total of the AI spending
      if (!mounted) return;
      setState(() {
        _analysis = analysis;
        _same = {};
        _sizeSame = {};
        _sameLevel = 0;
        _withThickness = false;
        _aiPlate = analysis.plate;
        _edited = false;
        _plan = _planOf(analysis.plate);
        _stage = _Stage.review;
      });
    } on PlateVisionException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _stage = _Stage.start;
      });
    }
  }

  void _useDemo([Plate plate = Plate.demo]) {
    setState(() {
      _photo = null;
      _error = null;
      _analysis = null;
      _same = {};
      _sizeSame = {};
      _sameLevel = 0;
      _withThickness = false;
      _aiPlate = plate;
      _edited = false;
      _plan = _planOf(plate);
      _stage = _Stage.review;
    });
  }

  Future<void> _askKey() =>
      showDialog<void>(context: context, builder: (_) => const KeyDialog());

  void _onMeasured(List<double?> values) {
    final plan = _plan!;
    final map = <String, double>{};
    final missing = <String>[];
    for (var i = 0; i < plan.items.length; i++) {
      final v = values[i];
      if (v == null) {
        missing.add(plan.items[i].letter);
      } else {
        map[plan.items[i].letter] = v;
      }
    }
    setState(() {
      _values = map;
      _missing = missing;
      _stage = _Stage.result;
    });
  }

  Future<void> _share(String dxf) async {
    final dir = await getTemporaryDirectory();
    final fileName = '$_fileBase.dxf';
    final file = File('${dir.path}${Platform.pathSeparator}$fileName');
    await file.writeAsString(dxf);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/dxf', name: fileName)],
        subject: _fileBase,
        text: 'Plan DXF genere avec l\'application Caliper.',
      ),
    );
  }

  void _back() {
    setState(() {
      switch (_stage) {
        case _Stage.review:
        case _Stage.analyzing:
          _stage = _Stage.start;
        case _Stage.measure:
          _stage = _Stage.review;
        case _Stage.result:
          _stage = _Stage.review;
        case _Stage.start:
          Navigator.of(context).pop();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _stage == _Stage.start,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Plaques'),
          leading: BackButton(onPressed: _back),
          actions: [
            if (_stage == _Stage.start)
              IconButton(
                  icon: const Icon(Icons.key),
                  tooltip: 'Cle API',
                  onPressed: _askKey),
            const PremiumButton(),
            ConnectionChip(client: widget.client),
          ],
        ),
        body: SafeArea(
          child: switch (_stage) {
            _Stage.start => _start(context),
            _Stage.analyzing => _analyzing(context),
            _Stage.review => _review(context),
            _Stage.measure => GuidedMeasureFlow(
                client: widget.client,
                contextTitle: 'Plaque',
                items: [
                  for (var i = 0; i < _plan!.items.length; i++)
                    GuidedItem(
                      letter: _plan!.items[i].letter,
                      title: _plan!.items[i].title,
                      how: _plan!.items[i].how,
                      // zooms on the dimension being measured; a tap opens the full plate to pinch-zoom and move around
                      diagram: (ctx) => _plan!.items[i].kind ==
                              MeasureKind.thickness
                          ? ThicknessDiagram(letter: _plan!.items[i].letter)
                          : GestureDetector(
                              onTap: () => _openZoom(ctx, i),
                              child: Stack(
                                children: [
                                  PlateSchematic(
                                    plan: _plan!,
                                    current: i,
                                    done: {for (var k = 0; k < i; k++) k},
                                    height: 240,
                                    focus: true,
                                    dark: true,
                                  ),
                                  const Positioned(
                                    right: 8,
                                    bottom: 8,
                                    child: Icon(Icons.zoom_out_map, size: 20),
                                  ),
                                ],
                              ),
                            ),
                    ),
                ],
                onDone: _onMeasured,
              ),
            _Stage.result => _result(context),
          },
        ),
      ),
    );
  }

  /// Full plate with every dimension, to pinch-zoom and move around.
  void _openZoom(BuildContext context, int current) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (ctx) => Scaffold(
          appBar: AppBar(
              title: Text(
                  'Cote ${_plan!.items[current].letter}  -  pincez pour zoomer')),
          body: LayoutBuilder(
            builder: (ctx, box) => InteractiveViewer(
              maxScale: 12,
              child: PlateSchematic(
                plan: _plan!,
                current: current,
                done: {for (var k = 0; k < current; k++) k},
                height: box.maxHeight,
                dark: true,
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _usd(double v) =>
      '${v.toStringAsFixed(v < 1 ? 4 : 2).replaceAll('.', ',')} \$ US';

  Widget _start(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Photographiez une plaque plane',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('A plat sur un fond uni, de face, bien eclairee.'),
        const SizedBox(height: 16),
        // the caliper is needed right after the photo: say now if it is missing (the AI analysis costs money)
        ListenableBuilder(
          listenable: widget.client,
          builder: (context, _) => widget.client.isLive
              ? const SizedBox.shrink()
              : Card(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.bluetooth_disabled),
                    title: const Text('Caliper non connecte'),
                    subtitle: const Text(
                        'Connectez-le avant la photo : vous en aurez besoin juste apres.'),
                    trailing: TextButton(
                        onPressed: () =>
                            showCaliperSheet(context, widget.client),
                        child: const Text('Connecter')),
                  ),
                ),
        ),
        if (_error != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
                padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        AiModelPicker(
          model: _model,
          onChanged: _setModel,
          estimate:
              '${usd(_model.cost(1100, 900))} a ${usd(_model.cost(1600, 3500))}',
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => _pick(ImageSource.camera),
          icon: const Icon(Icons.photo_camera),
          label: const Text('Prendre une photo'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _pick(ImageSource.gallery),
          icon: const Icon(Icons.photo_library),
          label: const Text('Choisir dans la galerie'),
        ),
        const SizedBox(height: 8),
        TextButton(
            onPressed: _useDemo,
            child: const Text(
                'Essayer avec une plaque d\'exemple (sans photo, sans cle)')),
        TextButton(
            onPressed: () => _useDemo(Plate.demoFour),
            child: const Text('Exemple : plaque avec 4 trous identiques')),
        TextButton(
            onPressed: () => _useDemo(Plate.demoEye),
            child: const Text(
                'Exemple : plaque a bout rond, 4 trous et un oblong')),
        const SizedBox(height: 16),
        Text(
          'La photo est envoyee a l\'API Claude (Anthropic) avec votre cle. Elle n\'est pas enregistree par l\'application.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _analyzing(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_photo != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(_photo!, height: 220)),
            ),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          const Text('Analyse de la plaque par l\'IA...'),
        ],
      ),
    );
  }

  Widget _review(BuildContext context) {
    final plan = _plan!;
    final plate = plan.plate;
    final holes = plate.holes;
    final hasSize = plate.sizeGroups().isNotEmpty;
    final hasSame = plate.similarGroups().isNotEmpty;
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // the analysed shape, drawn like the final plan: holes numbered, similar ones in the same colour. A tap opens the sketch.
        GestureDetector(
          onTap: _editSketch,
          child: PlateSchematic(
              plan: plan,
              showArrows: false,
              numbered: true,
              dark: true,
              height: 320),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Text(
                holes.isEmpty
                    ? 'Aucun trou'
                    : '${holes.length} trou${holes.length > 1 ? 's' : ''}'
                        '${_edited ? '  -  modifie' : ''}',
                style: text.titleMedium,
              ),
            ),
            if (_edited && _aiPlate != null)
              TextButton(onPressed: _backToAi, child: const Text('Annuler')),
            FilledButton.tonalIcon(
              onPressed: _editSketch,
              icon: const Icon(Icons.edit),
              label: const Text('Corriger'),
            ),
          ],
        ),
        if (hasSize) ...[
          const SizedBox(height: 12),
          // 3 proposals for similar holes: measure each one, only one diameter, or identical holes (same sides too)
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: 0, label: Text('Chaque trou')),
              const ButtonSegment(value: 1, label: Text('Meme diametre')),
              if (hasSame)
                const ButtonSegment(value: 2, label: Text('Identiques')),
            ],
            selected: {_sameLevel.clamp(0, hasSame ? 2 : 1)},
            onSelectionChanged: (s) => _setSameLevel(s.first),
          ),
        ],
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.view_in_ar),
          title: const Text('Mesurer l\'epaisseur (piece 3D)'),
          value: _withThickness,
          onChanged: _setThickness,
        ),
        if (_analysis != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Analyse IA : ${_usd(_analysis!.costUsd)}',
              style: text.bodySmall,
            ),
          ),
        FilledButton(
          onPressed: () => setState(() => _stage = _Stage.measure),
          child: Text('Commencer les mesures  (${plan.items.length})'),
        ),
        TextButton(
            onPressed: () => setState(() => _stage = _Stage.start),
            child: const Text('Refaire une photo')),
      ],
    );
  }

  Widget _result(BuildContext context) {
    final plan = _plan!;
    final text = Theme.of(context).textTheme;
    if (_missing.isNotEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Il manque des mesures', style: text.titleLarge),
          const SizedBox(height: 8),
          Text('Sans valeur : ${_missing.join(', ')}.'),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: () => setState(() => _stage = _Stage.measure),
              child: const Text('Reprendre les mesures')),
        ],
      );
    }
    final eff = _effective;
    final problems = plan.check(eff);
    final List<DxfEntity> entities =
        problems.isEmpty ? plan.build(eff) : const [];
    final dxf = writeDxf(entities);
    final thickness = plan.thickness(eff);
    final mesh = (thickness != null && thickness > 0 && problems.isEmpty)
        ? _plateMesh(plan, eff, thickness)
        : null;
    String n(double v) => v.toStringAsFixed(2);
    final aligned =
        problems.isEmpty ? plan.alignments(eff) : const <HoleAlignment>[];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final al in aligned)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    const Icon(Icons.vertical_align_center, size: 20),
                    const SizedBox(width: 8),
                    Expanded(child: Text(al.message())),
                  ]),
                  if (al.spread > 0.005) ...[
                    const SizedBox(height: 4),
                    Text(
                        'Tu as mesure ${al.letters.map((l) => '$l ${n(eff[l]!)}').join(', ')} : '
                        '${n(al.spread)} mm d\'ecart, probablement le meme chiffre.',
                        style: text.bodySmall),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => setState(() {
                          for (final l in al.letters) {
                            _values[l] = al.mean;
                          }
                        }),
                        child: Text('Mettre tous a ${n(al.mean)} mm'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (problems.isNotEmpty)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(problems.join('\n'))),
          )
        else ...[
          DxfPreview(entities: entities, height: 300),
          if (mesh != null) ...[
            const SizedBox(height: 12),
            GearViewer(mesh: mesh, height: 240, yaw: 0.5, pitch: 0.9),
          ],
        ],
        const SizedBox(height: 12),
        // the measures, and the value drawn when it was rounded
        Wrap(
          spacing: 14,
          runSpacing: 2,
          children: [
            for (final it in plan.items)
              Text(
                _values[it.letter] == eff[it.letter]
                    ? '${it.letter} ${n(eff[it.letter]!)}'
                    : '${it.letter} ${n(_values[it.letter]!)} > ${n(eff[it.letter]!)}',
                style: text.bodySmall,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('Arrondi', style: text.bodyMedium),
            const SizedBox(width: 12),
            Expanded(
              child: SegmentedButton<double>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 0, label: Text('Exact')),
                  ButtonSegment(value: 0.1, label: Text('0,1')),
                  ButtonSegment(value: 0.5, label: Text('0,5')),
                  ButtonSegment(value: 1, label: Text('1')),
                ],
                selected: {_roundStep},
                onSelectionChanged: (s) => _setRound(s.first),
              ),
            ),
          ],
        ),
        if (problems.isEmpty) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: 'Nom de la plaque',
              suffixIcon: const Icon(Icons.edit_outlined),
              helperText: '$_fileBase.dxf${mesh != null ? ' + .stl' : ''}',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _savePlate,
            icon: const Icon(Icons.bookmark_add_outlined),
            label: const Text('Enregistrer'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: () => _share(dxf),
            icon: const Icon(Icons.email),
            label: const Text('Envoyer le DXF'),
          ),
          if (mesh != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => shareBytes('$_fileBase.stl',
                  writeBinaryStl(mesh, header: _fileBase), 'model/stl',
                  text:
                      'Plaque en 3D generee avec l\'application Linea Measure.'),
              icon: const Icon(Icons.view_in_ar),
              label: const Text('Envoyer le 3D (STL)'),
            ),
          ],
        ],
        const SizedBox(height: 8),
        OutlinedButton(
            onPressed: () => setState(() => _stage = _Stage.measure),
            child: const Text('Corriger les mesures')),
        TextButton(
            onPressed: () => setState(() => _stage = _Stage.start),
            child: const Text('Nouvelle plaque')),
      ],
    );
  }
}

/// Dialog to enter / replace / delete the API key. It owns its text controller (disposing it from outside, while the
/// dialog is still closing, crashes Flutter).
class KeyDialog extends StatefulWidget {
  const KeyDialog();

  @override
  State<KeyDialog> createState() => KeyDialogState();
}

class KeyDialogState extends State<KeyDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _has = false;

  @override
  void initState() {
    super.initState();
    ApiKeyStore.read().then((k) {
      if (mounted) setState(() => _has = k != null);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _close(Future<void> Function() action) async {
    FocusScope.of(context).unfocus();
    await action();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cle API Anthropic'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'La cle sert a envoyer la photo a l\'IA (Claude) pour reconnaitre la forme de la plaque. '
              'Elle reste dans le coffre securise du telephone, jamais dans le code.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: _has
                    ? 'Nouvelle cle (une est deja enregistree)'
                    : 'Cle API (sk-ant-...)',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (_has)
          TextButton(
              onPressed: () => _close(ApiKeyStore.clear),
              child: const Text('Supprimer la cle')),
        TextButton(
            onPressed: () => _close(() async {}), child: const Text('Annuler')),
        FilledButton(
          onPressed: () => _close(() async {
            if (_controller.text.trim().isNotEmpty)
              await ApiKeyStore.save(_controller.text);
          }),
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
