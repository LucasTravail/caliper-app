import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/gear_vision.dart';
import '../ai/plate_vision.dart';
import '../ble/caliper_client.dart';
import '../dxf/dxf.dart';
import '../models/gear.dart';
import '../models/gear_library.dart';
import '../models/plate.dart' show roundTo;
import 'ai_model_picker.dart';
import 'connection_chip.dart';
import 'gear_widgets.dart';
import 'gear_details.dart';
import 'premium.dart';
import 'library_page.dart';
import 'guided_measure.dart';
import 'teeth_counter.dart';

/// Gears: pick the type from the classification, or (premium) photograph it and let the AI recognise it; measure it with the
/// Caliper; the app finds the module and the helix angle, draws the part in 3D and sends it (STL for 3D, DXF for the profile).
class GearPage extends StatefulWidget {
  const GearPage({super.key, required this.client});

  final CaliperClient client;

  @override
  State<GearPage> createState() => _GearPageState();
}

enum _Stage { start, catalogue, photos, analyzing, setup, measure, result }

enum _Family { all, cylindrical, bevel, worm, rack }

class _TypeEntry {
  const _TypeEntry(this.name, this.sub, this.family, this.icon,
      {this.helical, this.available = false});

  final String name, sub;
  final _Family family;
  final GearIconKind icon;

  /// For the supported types: false = spur, true = helical.
  final bool? helical;
  final bool available;
}

const _catalogue = [
  _TypeEntry('Pignon droit', 'Dents paralleles a l\'axe. Le plus simple.',
      _Family.cylindrical, GearIconKind.spur,
      helical: false, available: true),
  _TypeEntry(
      'Pignon helicoidal',
      'Dents inclinees : plus doux et plus silencieux.',
      _Family.cylindrical,
      GearIconKind.helical,
      helical: true,
      available: true),
  _TypeEntry('Denture interieure', 'Couronne dentee a l\'interieur.',
      _Family.cylindrical, GearIconKind.internal),
  _TypeEntry('Pignon conique', 'Axes qui se croisent (renvoi d\'angle).',
      _Family.bevel, GearIconKind.bevel),
  _TypeEntry('Vis sans fin et roue', 'Grande reduction, axes croises.',
      _Family.worm, GearIconKind.worm),
  _TypeEntry('Cremaillere', 'Denture droite sur une barre.', _Family.rack,
      GearIconKind.rack),
];

const _familyNames = {
  _Family.all: 'Tous',
  _Family.cylindrical: 'Cylindriques',
  _Family.bevel: 'Coniques',
  _Family.worm: 'Vis et roue',
  _Family.rack: 'Cremailleres',
};

class _GearPageState extends State<GearPage> {
  _Stage _stage = _Stage.start;
  _Family _family = _Family.all;

  // photos / AI: at least 3 photos of the gear, from different angles
  static const int _minPhotos = 3, _maxPhotos = 6;
  final List<Uint8List> _photos = [];
  AiModel _model = AiModel.maximum;
  GearAnalysis? _analysis;
  String? _error;

  // what the gear is
  bool _helical = false;
  int _z = 20;
  bool _hub = false;
  bool _keyway = false;

  // drilled holes for screws (asked at the end, once everything is measured)
  int _screwCount = 0;
  String? _screwSize; // 'M5'... or null = measured / typed
  final _screwMeasured = TextEditingController();
  static const Map<String, double> _tapDrills = {
    'M1': 0.75,
    'M2': 1.6,
    'M3': 2.5,
    'M4': 3.3,
    'M5': 4.2,
    'M6': 5.0,
    'M8': 6.8,
  };
  double? _betaKnown;
  bool _measureAngle = false; // helix angle measured from the imprint of the teeth
  bool _leftHand = false; // hand of the helix

  /// The teeth the AI pointed at on one photo (positions as fractions of the picture), to be checked by the user.
  List<Offset> _points = [];
  int _countedPhoto = 0; // number of that photo, from 1

  // measures
  Map<String, double> _values = {};
  List<GearMeasure> _measures = [];
  List<String> _missing = [];

  // result
  int _pick = 0;
  final TextEditingController _manualModule = TextEditingController();
  final TextEditingController _manualBeta = TextEditingController();
  final TextEditingController _title = TextEditingController(text: 'pignon');
  double _roundStep = 0.1;
  String? _meshKey;
  GearMesh? _mesh;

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

  @override
  void dispose() {
    _manualModule.dispose();
    _manualBeta.dispose();
    _title.dispose();
    super.dispose();
  }

  String get _fileBase {
    final t = _title.text
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\.(stl|dxf)$', caseSensitive: false), '')
        .trim();
    return t.isEmpty ? 'pignon' : t;
  }

  // ---- photo (premium) ----

  Future<bool> _caliperReady() async {
    if (widget.client.isLive) return true;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Le Caliper n\'est pas connecte'),
        content: const Text(
          'Connectez-le avant la photo : l\'analyse est payante et vous en aurez besoin juste apres pour mesurer.',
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

  Future<void> _setModel(AiModel m) async {
    setState(() => _model = m);
    await AiSettings.save(m);
  }

  /// Rough price before the call: about 1.1k tokens per photo + the reasoning of the model (more with the best models).
  String get _estimate {
    final n = _photos.isEmpty ? _minPhotos : _photos.length;
    // measured on real calls: about 2000 tokens in per photo, 1500 to 4500 out (the reasoning of the model)
    final lo = _model.cost(2000 * n, 1500), hi = _model.cost(2000 * n, 4500);
    return '${_usd(lo)} a ${_usd(hi)}';
  }

  /// Opens the "photos" step (needs the caliper, to measure right after, and the API key).
  Future<void> _beginPhotos() async {
    if (!await _caliperReady() || !mounted) return;
    if (await ApiKeyStore.read() == null) {
      setState(() => _error =
          'Pas de cle API : saisissez-la dans l\'ecran « Photo vers DXF » (icone de cle). '
              'Vous pouvez aussi choisir le pignon dans la classification.');
      return;
    }
    setState(() {
      _error = null;
      _photos.clear();
      _stage = _Stage.photos;
    });
  }

  Future<void> _addPhoto(ImageSource source) async {
    if (_photos.length >= _maxPhotos) return;
    final file = await ImagePicker().pickImage(
        source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (mounted) setState(() => _photos.add(bytes));
  }

  Future<void> _addFromGallery() async {
    final room = _maxPhotos - _photos.length;
    if (room <= 0) return;
    final files = await ImagePicker().pickMultiImage(
        maxWidth: 1600, maxHeight: 1600, imageQuality: 85, limit: room);
    final bytes = [for (final f in files.take(room)) await f.readAsBytes()];
    if (mounted) setState(() => _photos.addAll(bytes));
  }

  Future<void> _analyze() async {
    final key = await ApiKeyStore.read();
    if (key == null || _photos.length < _minPhotos) return;
    setState(() {
      _error = null;
      _stage = _Stage.analyzing;
    });
    try {
      final a = await GearVision.analyze(List.of(_photos), key, model: _model);
      AiUsage.add(a.costUsd, a.inputTokens,
          a.outputTokens); // the running total of the AI spending
      if (!mounted) return;
      setState(() {
        _analysis = a;
        final i = a.info;
        _helical = i
            .helical; // what the AI saw is pre-selected; the user can still change it
        _z = i.teeth > 0 ? i.teeth : 20;
        _hub = i.hasHub;
        _keyway = i.hasKeyway;
        _betaKnown = null;
        _measureAngle = false;
        _countedPhoto = i.countedPhoto;
        _points = [
          for (final p in i.points)
            if (p.photo == i.countedPhoto) p.at
        ];
        _stage = _Stage.setup;
      });
    } on PlateVisionException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _stage = _Stage.photos;
      });
    }
  }

  /// Keeps this gear in "Mes pignons" under the name typed (or one made from the gear itself).
  Future<void> _saveGear(GearSpec spec) async {
    final typed = _title.text.trim();
    final name =
        (typed.isEmpty || typed == 'pignon') ? SavedGear.autoName(spec) : typed;
    await GearStore.save(name, spec,
        source: _analysis == null ? 'classification' : 'photo');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('« $name » enregistre dans Mes pignons.'),
      action: SnackBarAction(
        label: 'Voir',
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const LibraryPage(filter: LibraryFilter.gears))),
      ),
    ));
  }

  /// Opens the photo with the AI's dots on the teeth; the corrected count becomes the number of teeth.
  Future<void> _openCounter() async {
    if (_countedPhoto < 1 || _countedPhoto > _photos.length) return;
    final r = await Navigator.of(context).push<List<Offset>>(
      MaterialPageRoute(
          builder: (_) => TeethCounterPage(
              photo: _photos[_countedPhoto - 1], points: _points)),
    );
    if (r == null || !mounted) return;
    setState(() {
      _points = r;
      if (r.length >= 6) _z = r.length.clamp(6, 200);
    });
  }

  void _pickFromCatalogue(_TypeEntry t) {
    setState(() {
      _analysis = null;
      _photos.clear();
      _points = [];
      _countedPhoto = 0;
      _helical = t.helical ?? false;
      _hub = false;
      _keyway = false;
      _betaKnown = null;
      _measureAngle = false;
      _stage = _Stage.setup;
    });
  }

  // ---- measuring ----

  void _startMeasures() {
    setState(() {
      _measures = gearMeasures(
          z: _z,
          hub: _hub,
          key: _keyway,
          shift: _helical && _measureAngle);
      _stage = _Stage.measure;
    });
  }

  void _onMeasured(List<double?> values) {
    final map = <String, double>{};
    final missing = <String>[];
    for (var i = 0; i < _measures.length; i++) {
      final v = values[i];
      if (v == null) {
        missing.add(_measures[i].letter);
      } else {
        map[_measures[i].letter] = v;
      }
    }
    setState(() {
      _values = map;
      _missing = missing;
      _pick = 0;
      _manualModule.clear();
      _manualBeta.clear();
      _stage = _Stage.result;
    });
  }

  double? _val(GearDim d) {
    for (final m in _measures) {
      if (m.dim == d) return _values[m.letter];
    }
    return null;
  }

  // ---- sharing ----

  void _back() {
    setState(() {
      switch (_stage) {
        case _Stage.start:
          Navigator.of(context).pop();
        case _Stage.catalogue:
        case _Stage.photos:
          _stage = _Stage.start;
        case _Stage.analyzing:
          _stage = _Stage.photos;
        case _Stage.setup:
          _stage = _analysis == null ? _Stage.catalogue : _Stage.photos;
        case _Stage.measure:
          _stage = _Stage.setup;
        case _Stage.result:
          _stage = _Stage.setup;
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
          title: const Text('Pignons'),
          leading: BackButton(onPressed: _back),
          actions: [
            const PremiumButton(),
            ConnectionChip(client: widget.client)
          ],
        ),
        body: SafeArea(
          child: switch (_stage) {
            _Stage.start => _start(context),
            _Stage.catalogue => _catalogueView(context),
            _Stage.photos => _photosView(context),
            _Stage.analyzing => _analyzing(context),
            _Stage.setup => _setup(context),
            _Stage.measure => GuidedMeasureFlow(
                client: widget.client,
                contextTitle: 'Pignon',
                items: [
                  for (final m in _measures)
                    GuidedItem(
                      letter: m.letter,
                      title: m.title,
                      how: m.how,
                      diagram: (_) => GearDiagram(dim: m.dim, letter: m.letter),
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

  // ---- screens ----

  Widget _start(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Quel pignon ?', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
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
                        'Connectez-le avant, vous en aurez besoin pour mesurer.'),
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
        FutureBuilder<List<SavedGear>>(
          future: GearStore.load(),
          builder: (context, snap) => Card(
            child: ListTile(
              leading: const Icon(Icons.bookmarks_outlined, size: 32),
              title: Text(
                  'Mes pignons${snap.hasData ? '  (${snap.data!.length})' : ''}'),
              subtitle: const Text(
                  'Retrouvez les pignons que vous avez enregistres.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) =>
                        const LibraryPage(filter: LibraryFilter.gears)));
                if (mounted) setState(() {});
              },
            ),
          ),
        ),
        Card(
          child: InkWell(
            onTap: () => setState(() => _stage = _Stage.catalogue),
            child: const Padding(
              padding: EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(Icons.view_list, size: 40),
                  SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Choisir dans la classification',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold)),
                        SizedBox(height: 4),
                        Text(
                            'Droit, helicoidal... vous indiquez le type et le nombre de dents. Gratuit.'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        PremiumCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.auto_awesome, size: 40, color: kGold),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text('Photo par IA',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(
                                          color: kGold,
                                          fontWeight: FontWeight.w700)),
                            ),
                            const SizedBox(width: 8),
                            const PremiumBadge(),
                          ],
                        ),
                        const SizedBox(height: 4),
                        const Text(
                            'L\'IA reconnait le type (droit ou helicoidal, ce qu\'elle voit est pre-selectionne), compte les dents '
                            'et repere le moyeu et la rainure de clavette. Il faut au moins 3 photos.'),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _modelPicker(context),
              const SizedBox(height: 12),
              GoldButton(
                onPressed: _beginPhotos,
                icon: Icons.photo_camera,
                label: 'Commencer les photos',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _modelPicker(BuildContext context) =>
      AiModelPicker(model: _model, onChanged: _setModel, estimate: _estimate);

  /// Takes 3 to 6 photos of the gear, each with what it should show.
  Widget _photosView(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final n = _photos.length;
    final next = n < _maxPhotos ? GearVision.photoGuide[n] : null;
    final ready = n >= _minPhotos;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Photos du pignon  ($n sur ${_minPhotos} minimum)',
            style: text.titleLarge),
        const SizedBox(height: 8),
        const Text(
            'Plusieurs angles permettent a l\'IA de bien compter les dents et de voir si elles sont inclinees. '
            'Fond uni, bonne lumiere, le pignon bien net.'),
        const SizedBox(height: 12),
        if (_error != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
                padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        for (var i = 0; i < n; i++)
          Card(
            child: ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(_photos[i],
                    width: 64, height: 64, fit: BoxFit.cover),
              ),
              title: Text('Photo ${i + 1}'),
              subtitle: Text(GearVision
                  .photoGuide[i.clamp(0, GearVision.photoGuide.length - 1)]),
              trailing: IconButton(
                tooltip: 'Retirer',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _photos.removeAt(i)),
              ),
            ),
          ),
        if (next != null)
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Photo ${n + 1} : $next', style: text.titleSmall),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: () => _addPhoto(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('Prendre la photo'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _addFromGallery,
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Choisir dans la galerie (plusieurs)'),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        GoldButton(
          onPressed: ready ? _analyze : null,
          icon: Icons.auto_awesome,
          label: ready
              ? 'Analyser ($n photos)'
              : 'Encore ${_minPhotos - n} photo${_minPhotos - n > 1 ? 's' : ''} minimum',
        ),
        const SizedBox(height: 8),
        _modelPicker(context),
        const SizedBox(height: 4),
        Text('Les photos ne sont pas enregistrees par l\'application.',
            style: text.bodySmall),
      ],
    );
  }

  Widget _catalogueView(BuildContext context) {
    final shown = _catalogue
        .where((t) => _family == _Family.all || t.family == _family)
        .toList();
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Quel type de pignon ?',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final f in _Family.values)
              ChoiceChip(
                  label: Text(_familyNames[f]!),
                  selected: _family == f,
                  onSelected: (_) => setState(() => _family = f)),
          ],
        ),
        const SizedBox(height: 8),
        for (final t in shown)
          Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: t.available ? () => _pickFromCatalogue(t) : null,
              child: Opacity(
                opacity: t.available ? 1 : 0.45,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                      minHeight:
                          112), // grows with the text (big fonts) instead of overflowing
                  child: Row(
                    children: [
                      SizedBox.square(
                          dimension: 112,
                          child:
                              Center(child: GearIcon(kind: t.icon, size: 92))),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(t.name,
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 4),
                              Text(t.sub,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall),
                              const SizedBox(height: 6),
                              Text(
                                t.available ? 'Disponible' : 'Bientot',
                                style: TextStyle(
                                    color: t.available
                                        ? scheme.primary
                                        : scheme.outline,
                                    fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
              'Icones dessinees par l\'application (pas de photos pour l\'instant).',
              style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }

  Widget _analyzing(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_photos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: _thumbnails(height: 110),
            ),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text('Analyse du pignon par l\'IA (${_model.name})...'),
          const SizedBox(height: 4),
          Text(
              '${_photos.length} photos : jusqu\'a une minute avec les modeles puissants.',
              style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  /// The photos side by side, scrolling sideways.
  Widget _thumbnails({double height = 100}) => SizedBox(
        height: height,
        child: ListView(
          scrollDirection: Axis.horizontal,
          shrinkWrap: true,
          children: [
            for (final p in _photos)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(p, height: height)),
              ),
          ],
        ),
      );

  static String _usd(double v) =>
      '${v.toStringAsFixed(v < 1 ? 4 : 2).replaceAll('.', ',')} \$ US';

  String _typeName(GearPhotoType t) => switch (t) {
        GearPhotoType.spur => 'pignon droit',
        GearPhotoType.helical => 'pignon helicoidal',
        GearPhotoType.bevel => 'pignon conique',
        GearPhotoType.wormWheel => 'roue de vis sans fin',
        GearPhotoType.worm => 'vis sans fin',
        GearPhotoType.rack => 'cremaillere',
        GearPhotoType.internal => 'denture interieure',
        GearPhotoType.other => 'type non reconnu',
      };

  Widget _setup(BuildContext context) {
    final a = _analysis;
    final i = a?.info;
    final text = Theme.of(context).textTheme;
    final unsupported = i != null &&
        i.type != GearPhotoType.spur &&
        i.type != GearPhotoType.helical;
    final doubt = i != null && (i.confidence != 'high' || i.teeth == 0);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(i == null ? 'Votre pignon' : 'Ce que l\'IA a vu',
            style: text.titleLarge),
        const SizedBox(height: 8),
        if (_photos.isNotEmpty) _thumbnails(height: 90),
        if (i != null) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_typeName(i.type)[0].toUpperCase()}${_typeName(i.type).substring(1)}'
                    '${i.helical && i.helixHand != 'unknown' ? ', helice a ${i.helixHand == 'right' ? 'droite' : 'gauche'}' : ''}',
                    style: text.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(i.teeth > 0
                      ? '${i.teeth} dents comptees (confiance ${switch (i.confidence) {
                          'high' => 'bonne',
                          'medium' => 'moyenne',
                          _ => 'faible',
                        }})'
                      : 'Dents : l\'IA n\'a pas pu compter.'),
                  Text(
                      'Moyeu : ${i.hasHub ? 'oui' : 'non'}   -   Rainure de clavette : ${i.hasKeyway ? 'oui' : 'non'}'),
                  if (i.helicalEvidence.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                          '${i.helical ? 'Pourquoi helicoidal' : 'Denture'} : ${i.helicalEvidence}',
                          style: text.bodySmall),
                    ),
                  if (i.helical && i.helixAngleGuess > 0)
                    Text(
                        'Angle d\'helice estime : ~${i.helixAngleGuess.round()} degres (indicatif, a verifier).'),
                  if (i.notes.isNotEmpty) Text(i.notes, style: text.bodySmall),
                ],
              ),
            ),
          ),
          for (final o in i.unusable)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.image_not_supported_outlined),
                title: Text('Photo ${o.photo} peu utilisable'),
                subtitle: Text(o.problem.isEmpty
                    ? 'L\'IA n\'a pas pu s\'en servir. Reprenez-la plus nette et mieux eclairee pour une analyse plus sure.'
                    : '${o.problem}. Reprenez-la pour une analyse plus sure.'),
              ),
            ),
          if (_countedPhoto >= 1 &&
              _countedPhoto <= _photos.length &&
              _points.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Comptage des dents : $_z', style: text.titleMedium),
                    const SizedBox(height: 8),
                    Center(
                        child: TeethOverlay(
                            photo: _photos[_countedPhoto - 1],
                            points: _points,
                            height: 190)),
                    const SizedBox(height: 8),
                    Text(
                      'Chaque point jaune est une dent pointee par l\'IA sur la photo $_countedPhoto. '
                      '${i.teeth != _points.length && i.teeth > 0 ? 'Elle a compte ${i.teeth} dents au total mais n\'en a pointe que ${_points.length} : le reste est cache. ' : ''}'
                      'Verifiez : une dent sans point ou un point en trop, et le module sera faux.',
                      style: text.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: _openCounter,
                      icon: const Icon(Icons.touch_app),
                      label: const Text('Verifier / corriger sur la photo'),
                    ),
                  ],
                ),
              ),
            ),
          if (doubt)
            Card(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              child: const ListTile(
                leading: Icon(Icons.warning_amber),
                title: Text('Verifiez le nombre de dents'),
                subtitle: Text(
                    'Les IA se trompent facilement en comptant. Comptez les dents vous-meme et corrigez ci-dessous : '
                    'le module en depend.'),
              ),
            ),
          if (unsupported)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text('${_typeName(i.type)} : pas encore gere'),
                subtitle: const Text(
                    'Pour l\'instant seuls les pignons cylindriques droits et helicoidaux sont geres. '
                    'Si c\'est en fait l\'un d\'eux, choisissez-le ci-dessous.'),
              ),
            ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.payments_outlined),
              title: Text(
                'Prix de l\'analyse IA : ${_usd(a!.costUsd)}\n'
                '(${a.photos} photos, ${a.model.name} : ${a.inputTokens} tokens envoyes dont les photos, '
                '${a.outputTokens} recus - tarif ${_usd(a.model.usdInput).replaceAll(' US', '')} / ${_usd(a.model.usdOutput).replaceAll(' US', '')} par million)',
                style: text.bodyMedium,
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text('Type de denture', style: text.titleSmall),
        const SizedBox(height: 4),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: Text('Droite')),
            ButtonSegment(value: true, label: Text('Helicoidale')),
          ],
          selected: {_helical},
          onSelectionChanged: (s) => setState(() => _helical = s.first),
        ),
        const SizedBox(height: 16),
        Text('Nombre de dents', style: text.titleSmall),
        Row(
          children: [
            IconButton.filledTonal(
                onPressed: _z > 6 ? () => setState(() => _z--) : null,
                icon: const Icon(Icons.remove)),
            SizedBox(
                width: 90,
                child: Center(child: Text('$_z', style: text.displaySmall))),
            IconButton.filledTonal(
                onPressed: _z < 200 ? () => setState(() => _z++) : null,
                icon: const Icon(Icons.add)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _z.isEven
                    ? 'Nombre pair : on pourra mesurer le diametre de pied.'
                    : 'Nombre impair : pas de mesure du pied, l\'application corrige le diametre exterieur.',
                style: text.bodySmall,
              ),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Il y a un moyeu'),
          subtitle: const Text(
              'Partie cylindrique sans dents qui depasse d\'un cote.'),
          value: _hub,
          onChanged: (v) => setState(() => _hub = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Il y a une rainure de clavette'),
          subtitle: const Text(
              'Rainure dans l\'alesage : elle sera mesuree et dessinee en 3D.'),
          value: _keyway,
          onChanged: (v) => setState(() => _keyway = v),
        ),
        if (_helical) ...[
          Text('Angle d\'helice',
              style: text.titleSmall),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                  label: const Text('Inconnu'),
                  selected: _betaKnown == null && !_measureAngle,
                  onSelected: (_) => setState(() {
                        _betaKnown = null;
                        _measureAngle = false;
                      })),
              ChoiceChip(
                  label: const Text('Mesurer'),
                  selected: _measureAngle,
                  onSelected: (_) => setState(() {
                        _betaKnown = null;
                        _measureAngle = true;
                      })),
              for (final b in const [
                8.0,
                10.0,
                12.0,
                15.0,
                20.0,
                25.0,
                30.0,
                45.0
              ])
                ChoiceChip(
                    label: Text('${b.round()}°'),
                    selected: _betaKnown == b,
                    onSelected: (_) => setState(() {
                          _betaKnown = b;
                          _measureAngle = false;
                        })),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Mesurer : une mesure en plus (empreinte des dents sur papier). Inconnu : calcule avec le diametre de pied si le nombre de dents est pair.',
              style: text.bodySmall,
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
            onPressed: _startMeasures,
            child: const Text('Commencer les mesures')),
        const SizedBox(height: 4),
        Text(
          'A mesurer : ${gearMeasures(z: _z, hub: _hub, key: _keyway, shift: _helical && _measureAngle).map((m) => m.letter).join(', ')}. La remise a zero se fait toujours en premier.',
          style: text.bodySmall,
        ),
      ],
    );
  }

  /// The drill diameter: the tapping size picked (M5 -> 4.2) or the value measured / typed.
  double? get _screwDiameter => _screwSize != null
      ? _tapDrills[_screwSize]
      : double.tryParse(_screwMeasured.text.replaceAll(',', '.'));

  /// How many screw holes, and their diameter: a tapping size (the drill, not the thread) or measured with the Caliper.
  Widget _screwCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Vis de blocage sur l\'arbre', style: text.titleSmall)),
              IconButton(
                onPressed: _screwCount > 0
                    ? () => setState(() => _screwCount--)
                    : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              SizedBox(
                  width: 28,
                  child: Text('$_screwCount',
                      textAlign: TextAlign.center, style: text.titleMedium)),
              IconButton(
                onPressed: _screwCount < 12
                    ? () => setState(() => _screwCount++)
                    : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          if (_screwCount > 0) ...[
            Wrap(
              spacing: 8,
              children: [
                for (final e in _tapDrills.entries)
                  ChoiceChip(
                    label: Text(e.key),
                    selected: _screwSize == e.key,
                    onSelected: (_) => setState(() => _screwSize = e.key),
                  ),
                ChoiceChip(
                  label: const Text('Mesurer'),
                  selected: _screwSize == null,
                  onSelected: (_) => setState(() => _screwSize = null),
                ),
              ],
            ),
            if (_screwSize != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                    'Trou de percage ${_tapDrills[_screwSize]!.toString().replaceAll('.', ',')} mm',
                    style: text.bodySmall),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextField(
                  controller: _screwMeasured,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Diametre du trou (mm)',
                    border: const OutlineInputBorder(),
                    suffixIcon: widget.client.isLive
                        ? IconButton(
                            tooltip: 'Prendre la mesure du Caliper',
                            icon: const Icon(Icons.straighten),
                            onPressed: () {
                              final m = widget.client.last;
                              if (m == null) return;
                              setState(() => _screwMeasured.text =
                                  m.mm.toStringAsFixed(2));
                            },
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
          ],
        ],
      ),
    );
  }

  GearMesh _meshFor(GearSpec s) {
    final key =
        '${s.z}|${s.mn}|${s.beta}|${s.faceWidth}|${s.bore}|${s.hubDia}|${s.hubLen}|${s.keyWidth}|${s.keyTotal}|${s.screwCount}|${s.screwDia}|${s.leftHand}';
    if (key != _meshKey) {
      _meshKey = key;
      _mesh = buildGearMesh(s, steps: 5);
    }
    return _mesh!;
  }

  Widget _result(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (_missing.isNotEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Il manque des mesures', style: text.titleLarge),
          const SizedBox(height: 8),
          Text('Cotes sans valeur : ${_missing.join(', ')}.'),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: () => setState(() => _stage = _Stage.measure),
              child: const Text('Reprendre les mesures')),
        ],
      );
    }
    final tipRaw = _val(GearDim.tip)!;
    // helix angle: chosen in the set-up, or measured from the imprint of the teeth (snapped to a standard angle when close)
    double? betaKnown = _betaKnown;
    final shift = _val(GearDim.shift), faceMm = _val(GearDim.face);
    double? betaMeasured;
    if (_helical && shift != null && faceMm != null && faceMm > 0) {
      betaMeasured = helixAngleFromShift(shift: shift, faceWidth: faceMm, z: _z);
      betaKnown = snapHelixAngle(betaMeasured);
    }
    final tip = tipRaw * oddToothCorrection(_z);
    final root = _val(GearDim.root);
    final cands = gearCandidates(
        z: _z,
        tipDia: tip,
        rootDia: root,
        helical: _helical,
        betaKnown: betaKnown);
    final pick = _pick.clamp(0, cands.isEmpty ? 0 : cands.length - 1);

    // module / helix angle: the picked candidate, unless typed by hand
    final manualMn = double.tryParse(_manualModule.text.replaceAll(',', '.'));
    final manualBeta = double.tryParse(_manualBeta.text.replaceAll(',', '.'));
    double? mn = manualMn ?? (cands.isEmpty ? null : cands[pick].mn);
    double beta = !_helical
        ? 0
        : (manualBeta ??
            (betaKnown ?? (cands.isEmpty ? 0 : cands[pick].betaUsed)));
    GearSpec? spec;
    if (mn != null) {
      final hubDia = _val(GearDim.hubDia), hubLen = _val(GearDim.hubLen);
      spec = GearSpec(
        z: _z,
        mn: mn,
        beta: beta,
        faceWidth: roundTo(_val(GearDim.face)!, _roundStep),
        bore: roundTo(_val(GearDim.bore)!, _roundStep),
        hubDia: hubDia == null ? null : roundTo(hubDia, _roundStep),
        hubLen: hubLen == null ? null : roundTo(hubLen, _roundStep),
        keyWidth: _val(GearDim.keyWidth) == null
            ? null
            : roundTo(_val(GearDim.keyWidth)!, _roundStep),
        keyTotal: _val(GearDim.keyTotal) == null
            ? null
            : roundTo(_val(GearDim.keyTotal)!, _roundStep),
        screwCount: _screwCount > 0 ? _screwCount : null,
        screwDia: _screwCount > 0 ? _screwDiameter : null,
        leftHand: _helical && _leftHand,
      );
    }
    final problems = spec?.problems() ?? const <String>[];
    String n(double v, [int d = 2]) =>
        v.toStringAsFixed(d).replaceAll('.', ',');

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Votre pignon', style: text.titleLarge),
        const SizedBox(height: 4),
        Text(
          '${_helical ? 'Helicoidal' : 'Droit'}, $_z dents. '
          'Diametre exterieur mesure ${n(tipRaw)} mm${_z.isOdd ? ' (corrige : ${n(tip)} mm, dents impaires)' : ''}'
          '${root != null ? ', pied ${n(root)} mm' : ''}.',
        ),
        const SizedBox(height: 12),
        if (_helical) ...[
          Row(
            children: [
              const Text('Sens de l\'helice'),
              const SizedBox(width: 12),
              Expanded(
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('Droite')),
                    ButtonSegment(value: true, label: Text('Gauche')),
                  ],
                  selected: {_leftHand},
                  onSelectionChanged: (s) => setState(() => _leftHand = s.first),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (betaMeasured != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
                'Angle mesure : ${n(betaMeasured, 1)}°${betaKnown != null && (betaKnown - betaMeasured).abs() > 0.05 ? ' (standard le plus proche : ${n(betaKnown, 0)}°)' : ''}',
                style: text.bodyMedium),
          ),
        Text('Module trouve', style: text.titleSmall),
        if (cands.isEmpty)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                  'Aucun module standard ne correspond a ces mesures. Verifiez le nombre de dents (c\'est la cause la plus frequente) '
                  'et les mesures, ou entrez le module a la main plus bas. Peut-etre un module en pas diametral (pouces).'),
            ),
          )
        else
          RadioGroup<int>(
            groupValue: pick,
            onChanged: (v) => setState(() {
              _pick = v ?? 0;
              _manualModule.clear();
              _manualBeta.clear();
            }),
            child: Column(
              children: [
                for (var k = 0; k < cands.length; k++)
                  RadioListTile<int>(
                    contentPadding: EdgeInsets.zero,
                    value: k,
                    title: Text(
                      'Module ${n(cands[k].mn, cands[k].mn == cands[k].mn.roundToDouble() ? 0 : 2)}'
                      '${_helical ? '   -   helice ${n(cands[k].beta, 1)}°${cands[k].typicalBeta != null ? ' (standard ${cands[k].typicalBeta!.round()}°)' : ''}' : ''}',
                    ),
                    subtitle: Text(
                      'Ecart sur le diametre exterieur : ${n(cands[k].tipError)} mm'
                      '${cands[k].rootError != null ? '   -   pied : ${n(cands[k].rootError!)} mm' : ''}'
                      '${k == 0 ? '   -   le plus probable' : ''}',
                    ),
                  ),
              ],
            ),
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Entrer le module a la main'),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _manualModule,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: 'Module (mm)', border: OutlineInputBorder()),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (_helical) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _manualBeta,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                          labelText: 'Helice (degres)',
                          border: OutlineInputBorder()),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
        _screwCard(context),
        if (spec != null && problems.isEmpty) ...[
          const Divider(),
          Text('Caracteristiques', style: text.titleSmall),
          const SizedBox(height: 4),
          GearSpecTable(spec: spec),
          const SizedBox(height: 12),
          GearViewer(mesh: _meshFor(spec)),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Glissez pour tourner, pincez pour zoomer.',
                style: text.bodySmall),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            decoration: InputDecoration(
              labelText: 'Nom du pignon',
              helperText:
                  'Fichiers envoyes : $_fileBase.stl  /  $_fileBase.dxf',
              border: const OutlineInputBorder(),
              suffixIcon: const Icon(Icons.edit_outlined),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => _saveGear(spec!),
            icon: const Icon(Icons.bookmark_add_outlined),
            label: const Text('Enregistrer dans Mes pignons'),
          ),
          const SizedBox(height: 8),
          GearExportButtons(spec: spec!, name: _fileBase),
        ] else if (problems.isNotEmpty)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(problems.join('\n'))),
          ),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
            leading: const Icon(Icons.payments_outlined),
            title: Text(
              _analysis == null
                  ? 'Choisi dans la classification : aucun appel a l\'IA, donc gratuit.'
                  : 'Cout de l\'IA pour ce pignon : ${_usd(_analysis!.costUsd)} '
                      '(${_analysis!.photos} photos, ${_analysis!.model.name}). Les mesures et les fichiers ne coutent rien.',
              style: text.bodyMedium,
            ),
          ),
        ),
        OutlinedButton(
            onPressed: () => setState(() => _stage = _Stage.measure),
            child: const Text('Corriger les mesures')),
        TextButton(
            onPressed: () => setState(() {
                  _screwCount = 0;
                  _leftHand = false;
                  _screwSize = null;
                  _screwMeasured.clear();
                  _stage = _Stage.start;
                }),
            child: const Text('Nouveau pignon')),
      ],
    );
  }
}
