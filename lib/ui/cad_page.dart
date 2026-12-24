import 'dart:math' as math;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../ai/cad_background.dart';
import '../ai/cad_client.dart';
import '../ble/caliper_client.dart';
import '../ai/plate_vision.dart' show PlateVisionException;
import '../models/box_project.dart';
import '../models/cad_files.dart';
import '../models/face_pick.dart';
import '../models/mesh_measure.dart';
import '../models/gear.dart' show GearMesh;
import 'connection_chip.dart';
import 'dictation.dart';
import 'figure_diagram.dart';
import 'guided_measure.dart';
import 'gear_details.dart' show safeFileName, shareBytes;
import 'gear_widgets.dart' show GearViewer, renderMeshPng;
import 'linea_brand.dart' show kLineaBlue;
import 'ref_diagram.dart';
import 'library_page.dart' show deleteProjectAsk;
import 'ai_model_picker.dart' show usd;

class _Bubble {
  _Bubble(this.user, this.text, [this.photos = 0, this.cost = 0]);
  final bool user;
  final String text;
  final int photos;

  /// What the answer cost (US dollars), 0 for the user's messages.
  final double cost;
}

/// "CAO par IA": the user describes a part (text, voice, photos), the server (Claude + CadQuery) builds it as a real solid.
/// The part can be turned, faces can be picked to say "this one", the chat goes on to change it, and it is kept in the library.
class CadPage extends StatefulWidget {
  const CadPage({super.key, this.project, this.client, this.network});

  /// The caliper, to answer the assistant's questions by measuring (without it the values are typed).
  final CaliperClient? client;

  /// A project of the library to carry on.
  final BoxProject? project;

  /// For the tests.
  final http.Client? network;

  @override
  State<CadPage> createState() => _CadPageState();
}

class _CadPageState extends State<CadPage> with WidgetsBindingObserver {
  /// The app is not on the screen (the user went elsewhere): the end of a build is then announced by a notification.
  bool _away = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _away = state != AppLifecycleState.resumed;
  }

  final _input = TextEditingController();
  final _inputScroll = ScrollController();
  final _scroll = ScrollController();
  final _name = TextEditingController();
  final _log = <_Bubble>[];

  /// What the AI cost on this project (US dollars).
  double _spent = 0;
  final _history = <Map<String, dynamic>>[];
  final _photos = <Uint8List>[];
  final _faces = <FaceInfo>[];
  late final Dictation _dictation;
  String _id = DateTime.now().microsecondsSinceEpoch.toString();
  bool _nameAuto = true;
  Uint8List? _stl, _step;
  String? _code;
  GearMesh? _mesh, _thumbOf;
  String? _thumb;
  bool _busy = false, _selecting = false;
  Set<int> _faceTris = {};

  /// "Mesurer": what the user touched (up to two things), and whether a tap takes an edge or a face.
  bool _measuring = false, _edgeMode = true;
  final _measured = <MeasureItem>[];
  String? _error;
  List<CadQuestion> _questions = [];

  /// The model of the real object the questions are about (each measure is drawn on it); null if the assistant gave none.
  GearMesh? _ref;
  final _answers = <String, TextEditingController>{};
  final _choices = <String, String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dictation = Dictation(
      controller: _input,
      scroll: _inputScroll,
      isMounted: () => mounted,
      onChange: () => setState(() {}),
      onError: (m) {
        if (mounted) setState(() => _error = m);
      },
    );
    final p = widget.project;
    if (p != null) _restore(p);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dictation.dispose();
    _input.dispose();
    _inputScroll.dispose();
    _scroll.dispose();
    _name.dispose();
    for (final c in _answers.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ---- keeping the project ----

  Future<void> _restore(BoxProject p) async {
    _id = p.id;
    _name.text = p.name;
    _nameAuto = false;
    _thumb = p.thumb;
    _code = p.cadCode;
    _history.addAll(p.history);
    for (final l in p.log) {
      _log.add(_Bubble(l['u'] == true, (l['t'] ?? '').toString(),
          (l['p'] as num?)?.toInt() ?? 0, (l['c'] as num?)?.toDouble() ?? 0));
    }
    _spent = p.spent;
    final f = await CadFiles.read(p.id);
    if (!mounted) return;
    if (f != null) _show(f.stl, f.step);
    setState(() {});
  }

  void _show(Uint8List stl, Uint8List step) {
    _stl = stl;
    _step = step;
    _mesh = parseBinaryStl(stl);
    _clearFaces();
  }

  Future<void> _save() async {
    final code = _code;
    final stl = _stl, step = _step;
    if (code == null || stl == null || step == null) return;
    if (_name.text.trim().isEmpty) {
      _name.text = _log.isEmpty
          ? 'Piece'
          : BoxProjectStore.autoName(
              _log.firstWhere((b) => b.user, orElse: () => _log.first).text);
    }
    await CadFiles.write(_id, stl, step);
    await BoxProjectStore.save(BoxProject(
      id: _id,
      name: _name.text.trim(),
      updatedAt: DateTime.now(),
      history: _history,
      log: [
        for (final b in _log)
          {'u': b.user, 't': b.text, 'p': b.photos, if (b.cost > 0) 'c': b.cost}
      ],
      model: 'cad',
      spent: _spent,
      thumb: _thumb,
      cadCode: code,
    ));
  }

  /// A small picture of the part for the library, made in the background (the project is saved again with it).
  void _renderThumb() {
    final mesh = _mesh;
    if (mesh == null || identical(mesh, _thumbOf)) return;
    _thumbOf = mesh;
    unawaited(() async {
      final png = await renderMeshPng(mesh);
      if (png == null || !mounted) return;
      _thumb = base64Encode(png);
      await _save();
    }());
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: _name.text);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nom du projet'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('OK')),
        ],
      ),
    );
    if (v == null || v.isEmpty || !mounted) return;
    setState(() {
      _name.text = v;
      _nameAuto = false;
    });
    await _save();
  }

  // ---- faces ----

  void _clearFaces() {
    _selecting = false;
    _measuring = false;
    _measured.clear();
    _faces.clear();
    _faceTris = {};
  }

  // ---- measuring ----

  void _onMeasureTap(int tri, List<double> point) {
    final mesh = _mesh;
    if (mesh == null || !_measuring) return;
    final face = faceAround(mesh, tri);
    MeasureItem? item;
    if (_edgeMode) {
      item = edgeNear(MeshTopo.of(mesh), face.tris, point);
    } else {
      item = MeasureItem.face(
          area: face.area,
          planar: face.planar,
          normal: face.normal,
          size: face.size,
          centre: face.centre,
          triangles: face.tris);
    }
    if (item == null) return;
    setState(() {
      if (_measured.length >= 2) _measured.removeAt(0);
      _measured.add(item!);
      _faceTris = {for (final m in _measured) if (m.isFace) ...m.triangles};
    });
  }

  void _measureOverlay(Canvas canvas, Size size,
      Offset Function(double, double, double) project) {
    for (var k = 0; k < _measured.length; k++) {
      final m = _measured[k];
      if (m.isFace) continue;
      final path = Path();
      for (var i = 0; i < m.points.length; i++) {
        final o = project(m.points[i][0], m.points[i][1], m.points[i][2]);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      final color = k == 0 ? const Color(0xFFFFB300) : const Color(0xFF00E5FF);
      canvas.drawPath(
          path,
          Paint()
            ..color = Colors.black
            ..style = PaintingStyle.stroke
            ..strokeWidth = 7
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round);
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round);
    }
  }

  Widget _measurePanel(ColorScheme scheme) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Expanded(
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: true, label: Text('Arete')),
                        ButtonSegment(value: false, label: Text('Face')),
                      ],
                      selected: {_edgeMode},
                      onSelectionChanged: (v) => setState(() {
                        _edgeMode = v.first;
                        _measured.clear();
                        _faceTris = {};
                      }),
                    ),
                  ),
                  if (_measured.isNotEmpty)
                    IconButton(
                        tooltip: 'Effacer',
                        icon: const Icon(Icons.layers_clear),
                        onPressed: () => setState(() {
                              _measured.clear();
                              _faceTris = {};
                            })),
                ]),
                const SizedBox(height: 6),
                if (_measured.isEmpty)
                  Text(
                      _edgeMode
                          ? 'Touchez une arete (le bord d\'une face, d\'un trou, d\'un conge) : sa longueur s\'affiche. Touchez-en une 2e pour l\'ecart.'
                          : 'Touchez une face (un conge ou un chanfrein est pris en entier) : aire et etendue. Touchez-en une 2e pour l\'ecart.',
                      style: tt.bodySmall),
                for (var k = 0; k < _measured.length; k++)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.circle,
                          size: 12,
                          color: k == 0
                              ? const Color(0xFFFFB300)
                              : const Color(0xFF00B8D4)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                            '${_measured[k].title} : ${_measured[k].lines.join(' - ')}',
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ]),
                  ),
                if (_measured.length == 2) ...[
                  const Divider(height: 14),
                  for (final l in between(_measured[0], _measured[1]))
                    Text(l, style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ]),
        ),
      ),
    );
  }

  void _onFaceTap(int tri) {
    final mesh = _mesh;
    if (mesh == null) return;
    final at = _faces.indexWhere((f) => f.tris.contains(tri));
    setState(() {
      if (at >= 0) {
        _faces.removeAt(at);
      } else {
        if (_faces.length >= 6) return;
        _faces.add(faceAround(mesh, tri));
      }
      _faceTris = {for (final f in _faces) ...f.tris};
    });
  }

  String _facesForAssistant() {
    if (_faces.isEmpty) return '';
    final lines = [
      for (var i = 0; i < _faces.length; i++)
        '${i + 1}. ${_faces[i].describe()}'
    ];
    return '\n[Faces choisies par l\'utilisateur sur la piece (memes axes et memes coordonnees que ton code) :\n${lines.join('\n')}\n'
        'Ses indications concernent ces faces.]';
  }

  // ---- sending ----

  /// [override] is a message the app composes itself (the answers to the questions), sent as it is; [shown] is what the chat shows.
  Future<void> _send({String? override, String? shown}) async {
    final text = override ?? _input.text.trim();
    if ((text.isEmpty && _photos.isEmpty) || _busy) return;
    var cfg = await CadServerStore.read();
    if (cfg == null) {
      if (!mounted) return;
      await showDialog<void>(
          context: context, builder: (_) => const CadServerDialog());
      cfg = await CadServerStore.read();
      if (cfg == null) return;
    }
    if (_dictation.listening) await _dictation.stop();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    final photos =
        override != null ? <Uint8List>[] : List<Uint8List>.of(_photos);
    final faces = override != null ? '' : _facesForAssistant();
    final faceCount = override != null ? 0 : _faces.length;
    final shownText = shown ?? (text.isEmpty ? '(photos)' : text);
    final first = _history.isEmpty;
    setState(() {
      _busy = true;
      _error = null;
      _log.add(_Bubble(
          true,
          faceCount == 0
              ? shownText
              : '$shownText\n($faceCount face${faceCount > 1 ? 's' : ''} choisie${faceCount > 1 ? 's' : ''})',
          photos.length));
      if (override == null) {
        _input.clear();
        _photos.clear();
        _clearFaces();
      }
      _questions = [];
    });
    _toEnd();
    final userText = (text.isEmpty ? '(photos seulement)' : text) + faces;
    // the build goes on if the user leaves the app: a service keeps it awake, a notification says when it is over
    var finished = false, failed = '';
    unawaited(CadBackground.start(
        _name.text.trim().isEmpty ? 'La piece se construit...' : _name.text.trim()));
    try {
      final r = await CadClient.design(
        url: cfg.url,
        token: cfg.token,
        messages: [
          ..._history.map((h) => {
                'role': h['role'].toString(),
                'content': h['content'].toString()
              }),
          {'role': 'user', 'content': userText}
        ],
        code: _code,
        images: photos,
        client: widget.network,
      );
      if (!mounted) return;
      final asked = r.questions.isEmpty
          ? ''
          : '\nQuestions posees : ${r.questions.map((q) => q.text).join(' ; ')}';
      _history
        ..add({'role': 'user', 'content': userText})
        ..add({
          'role': 'assistant',
          'content':
              (r.message.isEmpty ? '(piece mise a jour)' : r.message) + asked
        });
      setState(() {
        if (r.hasPart) {
          _code = r.code;
          _show(r.stl!, r.step!);
        }
        _questions = r.questions;
        _ref = r.reference == null ? null : parseBinaryStl(r.reference!);
        if (_ref != null && _ref!.count == 0) _ref = null;
        for (final c in _answers.values) {
          c.dispose();
        }
        _answers.clear();
        _choices.clear();
        _spent += r.costUsd;
        _log.add(_Bubble(
            false,
            r.message.isEmpty ? '(piece mise a jour)' : r.message,
            0,
            r.costUsd));
        if (_nameAuto && first && r.title != null) _name.text = r.title!;
      });
      finished = true;
      if (r.hasPart) {
        await _save();
        _renderThumb();
      }
    } on PlateVisionException catch (e) {
      failed = e.message;
      if (mounted) {
        setState(() {
          _error = e.message;
          if (override == null && text.isNotEmpty && _input.text.isEmpty)
            _input.text = text; // what was typed comes back
          _photos.addAll(photos);
        });
      }
    } finally {
      var name = 'Votre piece';
      try {
        if (_name.text.trim().isNotEmpty) name = _name.text.trim();
      } catch (_) {} // the page was left: its text field is gone
      unawaited(CadBackground.stop(
        notify: _away,
        title: finished ? 'Piece terminee' : 'Construction interrompue',
        body: finished
            ? '$name est prete : touchez pour la voir.'
            : (failed.isEmpty ? 'Touchez pour voir ce qui s\'est passe.' : failed),
      ));
      if (mounted) setState(() => _busy = false);
      _toEnd();
    }
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut);
        }
      });

  Future<void> _addPhoto(ImageSource source) async {
    final f = await ImagePicker().pickImage(
        source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
    if (f == null) return;
    final b = await f.readAsBytes();
    if (mounted && _photos.length < 4) setState(() => _photos.add(b));
  }

  void _photoMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_camera),
            title: const Text('Prendre une photo'),
            onTap: () {
              Navigator.pop(c);
              _addPhoto(ImageSource.camera);
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('Choisir dans la galerie'),
            onTap: () {
              Navigator.pop(c);
              _addPhoto(ImageSource.gallery);
            },
          ),
        ]),
      ),
    );
  }

  // ---- the assistant's questions ----

  TextEditingController _answer(String id) =>
      _answers.putIfAbsent(id, TextEditingController.new);

  bool get _hasAnswer => _questions.any((q) => q.kind == 'choice'
      ? _choices.containsKey(q.id)
      : _answer(q.id).text.trim().isNotEmpty);

  /// The picture of a measure: on the model of the real object when there is one, otherwise the generic drawing.
  Widget _diagram(CadQuestion q, String letter) => _ref != null && q.dim != null
      ? RefDiagram(mesh: _ref!, dim: q.dim!, letter: letter)
      : FigureDiagram(figure: q.figure, letter: letter);

  /// The answer of a question that is not measured, inside the step-by-step flow.
  Widget _answerInput(CadQuestion q) => StatefulBuilder(
        builder: (context, set) => q.kind == 'choice'
            ? Wrap(spacing: 8, runSpacing: 8, children: [
                for (final o in q.options)
                  ChoiceChip(
                    label: Text(o),
                    selected: _choices[q.id] == o,
                    onSelected: (v) => set(
                        () => v ? _choices[q.id] = o : _choices.remove(q.id)),
                  ),
              ])
            : TextField(
                controller: _answer(q.id),
                autofocus: true,
                keyboardType: q.kind == 'text'
                    ? TextInputType.text
                    : const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  suffixText: q.unit.isEmpty ? null : q.unit,
                ),
              ),
      );

  /// All the questions, one after the other (measures with the Caliper and their picture, choices, numbers), then the answers are sent.
  Future<void> _startFlow() async {
    final client = widget.client;
    if (client == null || _questions.isEmpty) return;
    final qs = List.of(_questions);
    final title = _name.text.isEmpty ? 'Mesures' : _name.text;
    final values = await Navigator.of(context).push<List<double?>>(
      MaterialPageRoute(
        builder: (c) => Scaffold(
          appBar: AppBar(
            title: Text(title),
            actions: [ConnectionChip(client: client)],
          ),
          body: GuidedMeasureFlow(
            client: client,
            contextTitle: caliperTitle(title),
            items: [
              for (var i = 0; i < qs.length; i++)
                GuidedItem(
                  letter: String.fromCharCode(65 + i),
                  title: qs[i].text,
                  how: 'Mesurez la cote du dessin.',
                  diagram: (ctx) =>
                      _diagram(qs[i], String.fromCharCode(65 + i)),
                  input: qs[i].isMeasure ? null : (ctx) => _answerInput(qs[i]),
                ),
            ],
            onDone: (v) => Navigator.of(c).pop(v),
          ),
        ),
      ),
    );
    if (values == null || !mounted) return;
    for (var i = 0; i < qs.length; i++) {
      final v = values[i];
      if (qs[i].isMeasure && v != null)
        _answer(qs[i].id).text = v.toStringAsFixed(2);
    }
    await _sendAnswers();
  }

  Future<void> _sendAnswers() async {
    final lines = <String>[];
    for (var i = 0; i < _questions.length; i++) {
      final q = _questions[i];
      final v = q.kind == 'choice'
          ? (_choices[q.id] ?? '')
          : _answer(q.id).text.trim();
      final unit = (q.kind == 'measure' || q.kind == 'number') &&
              v.isNotEmpty &&
              q.unit.isNotEmpty
          ? ' ${q.unit}'
          : '';
      lines.add(
          '${String.fromCharCode(65 + i)}. ${q.text} : ${v.isEmpty ? '(pas de reponse : fais une hypothese)' : '$v$unit'}');
    }
    final text = 'Mes reponses :\n${lines.join('\n')}';
    await _send(override: text, shown: text);
  }

  Widget _questionCard(ColorScheme scheme) {
    if (widget.client != null) {
      final m = _questions.where((q) => q.isMeasure).length;
      final o = _questions.length - m;
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 6),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text([
              if (o > 0) '$o question${o > 1 ? 's' : ''}',
              if (m > 0) '$m mesure${m > 1 ? 's' : ''}',
            ].join(' et ')),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _startFlow,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Commencer les questions et les mesures'),
            ),
          ]),
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < _questions.length; i++) ...[
            Text('${String.fromCharCode(65 + i)}. ${_questions[i].text}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            if (_questions[i].kind == 'choice')
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final o in _questions[i].options)
                  ChoiceChip(
                    label: Text(o),
                    selected: _choices[_questions[i].id] == o,
                    onSelected: (v) => setState(() => v
                        ? _choices[_questions[i].id] = o
                        : _choices.remove(_questions[i].id)),
                  ),
              ])
            else
              TextField(
                controller: _answer(_questions[i].id),
                onChanged: (_) => setState(() {}),
                keyboardType: _questions[i].kind == 'text'
                    ? TextInputType.text
                    : const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixText:
                      _questions[i].unit.isEmpty ? null : _questions[i].unit,
                ),
              ),
            const SizedBox(height: 12),
          ],
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: _busy || !_hasAnswer ? null : _sendAnswers,
              icon: const Icon(Icons.send),
              label: const Text('Envoyer les reponses'),
            ),
          ]),
        ]),
      ),
    );
  }

  String get _base => safeFileName(_name.text.isEmpty ? 'piece' : _name.text,
      fallback: 'piece');

  Future<void> _delete() async {
    if (await deleteProjectAsk(context, id: _id, name: _name.text.trim()) &&
        mounted) {
      Navigator.of(context).pop(true);
    }
  }

  void _reset() {
    _dictation.stop();
    setState(() {
      _log.clear();
      _spent = 0;
      _history.clear();
      _photos.clear();
      _questions = [];
      _ref = null;
      _choices.clear();
      _stl = _step = null;
      _code = null;
      _mesh = null;
      _thumb = null;
      _thumbOf = null;
      _name.clear();
      _nameAuto = true;
      _error = null;
      _id = DateTime.now().microsecondsSinceEpoch.toString();
      _clearFaces();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mesh = _mesh;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Construction en cours'),
            content: const Text(
                'La piece est en train de se construire. Si vous quittez cette page maintenant, elle sera perdue. Vous pouvez a la place quitter l\'application : elle continue et vous previent quand c\'est fini.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Rester')),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Quitter quand meme')),
            ],
          ),
        );
        if (leave == true && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: _code == null ? null : _rename,
          child: Text(_name.text.isEmpty ? 'CAO par IA' : _name.text,
              overflow: TextOverflow.ellipsis),
        ),
        actions: [
          if (_code != null && !_busy)
            IconButton(
                tooltip: 'Supprimer',
                icon: const Icon(Icons.delete_outline),
                onPressed: _delete),
          if (_log.isNotEmpty && !_busy)
            IconButton(
                tooltip: 'Nouvelle piece',
                icon: const Icon(Icons.add),
                onPressed: _reset),
          if (!CadServerStore.hasBuiltIn)
            IconButton(
              tooltip: 'Serveur',
              icon: const Icon(Icons.dns_outlined),
              onPressed: () => showDialog<void>(
                  context: context, builder: (_) => const CadServerDialog()),
            ),
        ],
      ),
      body: LayoutBuilder(builder: (context, box) {
        // Hauteur disponible (elle fond quand le clavier s'ouvre) : la vue 3D
        // et les boutons s'adaptent pour ne jamais deborder.
        final h = box.maxHeight;
        final viewH =
            math.min((_selecting || _measuring) ? 300.0 : 240.0, h * 0.34);
        return Column(
          children: [
            if (mesh != null && mesh.count > 0) ...[
              if (viewH >= 90)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: scheme.surfaceContainerHighest,
                      child: GearViewer(
                        mesh: mesh,
                        height: viewH,
                        yaw: 0.6,
                        pitch: 0.9,
                        color: kLineaBlue,
                        smooth: true,
                        onTriangleTap: _selecting ? _onFaceTap : null,
                        onSurfaceTap: _measuring ? _onMeasureTap : null,
                        overlay: _measuring ? _measureOverlay : null,
                        highlight: _faceTris,
                      ),
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilterChip(
                            avatar: const Icon(Icons.touch_app, size: 18),
                            label: const Text('Choisir des faces'),
                            selected: _selecting,
                            onSelected: (v) => setState(() {
                              _selecting = v;
                              if (v) {
                                _measuring = false;
                                _measured.clear();
                                _faceTris = {for (final f in _faces) ...f.tris};
                              }
                            }),
                          ),
                          FilterChip(
                            avatar: const Icon(Icons.straighten, size: 18),
                            label: const Text('Mesurer'),
                            selected: _measuring,
                            onSelected: (v) => setState(() {
                              _measuring = v;
                              _measured.clear();
                              _faceTris = {};
                              if (v) {
                                _selecting = false;
                              } else {
                                _faceTris = {for (final f in _faces) ...f.tris};
                              }
                            }),
                          ),
                          if (_step != null)
                            FilledButton.tonalIcon(
                              onPressed: () => shareBytes(
                                  '$_base.step', _step!, 'model/step'),
                              icon: const Icon(Icons.ios_share, size: 18),
                              label: const Text('STEP'),
                            ),
                          if (_stl != null)
                            FilledButton.tonalIcon(
                              onPressed: () =>
                                  shareBytes('$_base.stl', _stl!, 'model/stl'),
                              icon: const Icon(Icons.ios_share, size: 18),
                              label: const Text('STL'),
                            ),
                        ],
                      ),
                    ),
                    if (_measuring) _measurePanel(scheme),
                    if (_selecting && _faces.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                              'Touchez les faces concernees, puis ecrivez ce que vous voulez.',
                              style: Theme.of(context).textTheme.bodySmall),
                        ),
                      ),
                    if (_faces.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                        child: Wrap(spacing: 6, children: [
                          for (var i = 0; i < _faces.length; i++)
                            InputChip(
                              label: Text('${i + 1}. ${_faces[i].label}'),
                              onDeleted: () => setState(() {
                                _faces.removeAt(i);
                                _faceTris = {for (final f in _faces) ...f.tris};
                              }),
                            ),
                        ]),
                      ),
                  ]),
                ),
              ),
            ],
            Expanded(flex: 2, child: _chat(scheme)),
            _composer(scheme, h),
          ],
        );
      }),
    ));
  }

  Widget _chat(ColorScheme scheme) {
    if (_log.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
              'Decrivez la piece : forme, cotes, trous... ou envoyez une photo.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 16)),
        ),
      );
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      children: [
        for (final b in _log)
          Align(
            alignment: b.user ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.82),
              decoration: BoxDecoration(
                color: b.user
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (b.photos > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.photo, size: 16),
                          const SizedBox(width: 4),
                          Text('${b.photos} photo${b.photos > 1 ? 's' : ''}',
                              style: const TextStyle(fontSize: 12)),
                        ]),
                      ),
                    if (b.text != '(photos)') Text(b.text),
                    if (b.cost > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(usd(b.cost),
                            style: TextStyle(
                                fontSize: 11, color: scheme.onSurfaceVariant)),
                      ),
                  ]),
            ),
          ),
        if (_questions.isNotEmpty && !_busy) _questionCard(scheme),
        if (_spent > 0 && !_busy)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Cout de l\'IA : ${usd(_spent)}',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center),
          ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Row(children: [
              SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Text('Construction de la piece...'),
            ]),
          ),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_error!, style: TextStyle(color: scheme.error))),
      ],
    );
  }

  Widget _composer(ColorScheme scheme, double h) {
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_photos.isNotEmpty)
              SizedBox(
                height: 64,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (var i = 0; i < _photos.length; i++)
                    Stack(children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6, top: 4),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(_photos[i],
                              width: 56, height: 56, fit: BoxFit.cover),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        child: GestureDetector(
                          onTap: () => setState(() => _photos.removeAt(i)),
                          child: const CircleAvatar(
                              radius: 9, child: Icon(Icons.close, size: 12)),
                        ),
                      ),
                    ]),
                ]),
              ),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(
                  tooltip: 'Photo',
                  onPressed: _busy ? null : _photoMenu,
                  icon: const Icon(Icons.add_a_photo_outlined)),
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: math.max(
                          48,
                          math.min(MediaQuery.sizeOf(context).height * 0.3,
                              h * 0.25))),
                  child: TextField(
                    controller: _input,
                    scrollController: _inputScroll,
                    minLines: 1,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText: _dictation.listening
                          ? 'Je vous ecoute...'
                          : (_code == null
                              ? 'Votre piece'
                              : 'Une modification ?'),
                      isDense: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18)),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Dicter',
                onPressed: _busy ? null : _dictation.toggle,
                icon: Icon(_dictation.listening ? Icons.mic : Icons.mic_none,
                    color: _dictation.listening ? scheme.error : null),
              ),
              IconButton.filled(
                  tooltip: 'Envoyer',
                  onPressed: _busy ? null : _send,
                  icon: const Icon(Icons.send)),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// [min, max] box of a mesh as its three sizes in mm.
List<double> meshBox(GearMesh m) {
  if (m.count == 0) return const [];
  final lo = [double.infinity, double.infinity, double.infinity],
      hi = [-double.infinity, -double.infinity, -double.infinity];
  final v = m.tris;
  for (var i = 0; i < v.length; i += 3) {
    for (var q = 0; q < 3; q++) {
      final x = v[i + q].toDouble();
      if (x < lo[q]) lo[q] = x;
      if (x > hi[q]) hi[q] = x;
    }
  }
  return [for (var q = 0; q < 3; q++) hi[q] - lo[q]];
}

/// Address and token of the CAD server.
class CadServerDialog extends StatefulWidget {
  const CadServerDialog({super.key});

  @override
  State<CadServerDialog> createState() => _CadServerDialogState();
}

class _CadServerDialogState extends State<CadServerDialog> {
  final _url = TextEditingController(), _token = TextEditingController();
  bool _has = false;

  @override
  void initState() {
    super.initState();
    CadServerStore.read().then((c) {
      if (c != null && mounted) {
        setState(() {
          _has = true;
          _url.text = c.url;
        });
      }
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Serveur CAO'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
                labelText: 'Adresse',
                hintText: 'https://...',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText:
                  _has ? 'Nouveau jeton (un est enregistre)' : 'Jeton d\'acces',
              border: const OutlineInputBorder(),
            ),
          ),
        ]),
      ),
      actions: [
        if (_has)
          TextButton(
            onPressed: () async {
              await CadServerStore.clear();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Supprimer'),
          ),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler')),
        FilledButton(
          onPressed: () async {
            final old = await CadServerStore.read();
            final token =
                _token.text.trim().isEmpty ? (old?.token ?? '') : _token.text;
            if (_url.text.trim().isNotEmpty && token.isNotEmpty)
              await CadServerStore.save(_url.text, token);
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
