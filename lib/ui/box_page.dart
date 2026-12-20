import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../ai/ai_common.dart';
import '../ai/box_chat.dart';
import '../ai/plate_vision.dart' show ApiKeyStore;
import '../ble/caliper_client.dart';
import '../models/box.dart';
import '../models/box_project.dart';
import '../models/gear.dart' show GearMesh, writeBinaryStl;
import '../models/face_pick.dart';
import '../models/solid.dart';
import '../printer/printer_client.dart';
import '../printer/slicer.dart' show SlicePart;
import 'ai_model_picker.dart';
import 'board_schematic.dart';
import 'connection_chip.dart';
import 'figure_diagram.dart';
import 'gear_details.dart' show shareBytes;
import 'gear_widgets.dart' show GearViewer, renderMeshPng;
import 'guided_measure.dart';
import 'library_page.dart';
import 'plate_page.dart' show KeyDialog;
import 'print_page.dart';
import 'premium.dart';
import 'tool_icons.dart';

/// "Faire une boite": the user says (typing, voice, photos) what the box is for, the assistant asks what it needs, draws the
/// board flat and has every dimension measured with the Caliper, and the box appears in 3D with its two STL files.
/// The project (name, conversation, plan) is kept on the phone from the first message.
class BoxPage extends StatefulWidget {
  const BoxPage(
      {super.key,
      required this.client,
      this.network,
      this.project,
      this.printer});

  final CaliperClient client;

  /// For the tests: a fake network.
  final http.Client? network;

  /// A saved project to carry on with.
  final BoxProject? project;

  /// The 3D printer link: with it, the box can be printed from here.
  final PrinterClient? printer;

  @override
  State<BoxPage> createState() => _BoxPageState();
}

class _Bubble {
  const _Bubble(this.fromUser, this.text, {this.photos = 0});
  final bool fromUser;
  final String text;
  final int photos;
}

class _BoxPageState extends State<BoxPage> {
  final List<_Bubble> _log = [];
  final List<Map<String, dynamic>> _history =
      []; // what the model gets back each turn
  final TextEditingController _input = TextEditingController();
  final ScrollController _inputScroll = ScrollController();
  bool _reopened =
      false; // the project comes from the library and nothing was sent yet
  String? _thumb; // picture of the part, kept with the project for the library
  GearMesh? _thumbOf; // the mesh the picture was made from
  bool _nameAuto =
      true; // the title is the app's own until the user renames the project
  final TextEditingController _name = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<Uint8List> _photos = [];
  final Map<String, TextEditingController> _answers = {};
  final Map<String, String> _picked = {};

  String _projectId = DateTime.now().microsecondsSinceEpoch.toString();
  AiModel _model = AiModel.standard;
  BoxReply? _reply;
  BoxSpec? _spec;
  GearMesh? _preview;
  BoxParts? _parts;

  // a free-form part (instead of the box): its text, what was built from it, and the preview
  String? _solidText;
  SolidResult? _solid;
  GearMesh? _solidPreview;
  bool _building = false;

  // faces the user touched on the 3D part, to tell the assistant where to act
  bool _selecting = false;
  final List<FaceInfo> _faces = [];
  final List<int> _facePart = [];
  Set<int> _faceTris = {};
  List<String> _problems = const [];
  bool _busy = false;
  String? _error;
  double _spent = 0;

  // voice
  final SpeechToText _speech = SpeechToText();
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    final p = widget.project;
    if (p != null) {
      _restore(p);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _inputScroll.dispose();
    _name.dispose();
    _scroll.dispose();
    for (final c in _answers.values) {
      c.dispose();
    }
    _wantListening = false;
    _micWatch?.cancel();
    _speech.stop();
    super.dispose();
  }

  String _n(double v) => v.toStringAsFixed(2).replaceAll('.', ',');

  // ---- the project ----

  String get _title =>
      _name.text.trim().isEmpty ? 'Modelisation 3D' : _name.text.trim();

  Future<void> _save({bool say = false}) async {
    if (_name.text.trim().isEmpty) {
      _name.text = _log.isEmpty
          ? 'Boite'
          : BoxProjectStore.autoName(_log.firstWhere((b) => b.fromUser).text);
    }
    await BoxProjectStore.save(BoxProject(
      id: _projectId,
      name: _name.text.trim(),
      updatedAt: DateTime.now(),
      history: _history,
      log: [
        for (final b in _log) {'u': b.fromUser, 't': b.text, 'p': b.photos}
      ],
      lastReply: _reply?.raw,
      spec: _spec?.toJson(),
      solid: _solidText,
      model: _model.id,
      spent: _spent,
      thumb: _thumb,
    ));
    if (!mounted) return;
    setState(() {});
    if (say) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text('« ${_name.text.trim()} » enregistre dans Ma bibliotheque.'),
        action: SnackBarAction(
          label: 'Voir',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => LibraryPage(
                  client: widget.client, filter: LibraryFilter.boxes))),
        ),
      ));
    }
  }

  void _restore(BoxProject p) {
    _projectId = p.id;
    _name.text = p.name;
    _nameAuto = false;
    _thumb = p.thumb;
    _reopened = true;
    _history
      ..clear()
      ..addAll(p.history);
    _log
      ..clear()
      ..addAll([
        for (final l in p.log)
          _Bubble(l['u'] == true, (l['t'] ?? '').toString(),
              photos: (l['p'] as num?)?.toInt() ?? 0)
      ]);
    _model = AiModel.byId(p.model);
    _spent = p.spent;
    if (p.lastReply != null) {
      try {
        _reply = BoxChat.parse(AiReply(p.lastReply!, 0, 0), model: _model);
      } catch (_) {
        _reply = null;
      }
    }
    if (p.spec != null) {
      try {
        _setSpec(BoxSpec.fromJson(p.spec!));
      } catch (_) {}
    }
    if (p.solid != null) _setSolid(p.solid!);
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

  // ---- sending ----

  /// What the user answered to the current questions, as lines of text, then what they typed.
  String _compose() {
    final lines = <String>[];
    final r = _reply;
    if (r != null) {
      for (final q in r.questions) {
        if (q.isPhoto) continue;
        final a =
            q.kind == 'choice' ? _picked[q.id] : _answers[q.id]?.text.trim();
        if (a != null && a.isNotEmpty) {
          lines.add('${q.text} : $a'
              '${q.isMeasure ? ' mm' : (q.kind == 'choice' || q.unit.isEmpty ? '' : ' ${q.unit}')}');
        }
      }
    }
    final t = _input.text.trim();
    if (t.isNotEmpty) lines.add(t);
    return lines.join('\n');
  }

  /// How many times in a row the assistant was asked to correct a plan that could not be built (reset by the user's own messages).
  int _fixTries = 0;

  /// [auto] is a message the app sends by itself (the reason why the plan could not be built), not typed by the user.
  Future<void> _send({String? auto}) async {
    _reopened = false;
    if (_busy) return;
    if (auto == null) _fixTries = 0;
    final text = auto ?? _compose();
    if (text.isEmpty && _photos.isEmpty) return;
    var key = await ApiKeyStore.read();
    if (key == null) {
      if (!mounted) return;
      await showDialog<void>(
          context: context, builder: (_) => const KeyDialog());
      key = await ApiKeyStore.read();
      if (key == null) return;
    }
    if (_listening) await _stopListening();
    final photos = List<Uint8List>.of(_photos);
    // what the assistant gets: the message, and the reasons why its last free-form part could not be built, if any
    final faces = _facesForAssistant();
    final faceNames = [for (final f in _faces) f.label];
    final aiText = (_solid != null && _solid!.problems.isNotEmpty
            ? '$text\n[L\'application n\'a pas pu construire ta derniere piece : ${_solid!.problems.join(' ')} Corrige le solid.]'
            : text) +
        faces;
    // the field empties as soon as the message is sent (and gets its text back if the sending fails)
    final typed = _input.text;
    setState(() {
      _input.clear();
      _photos.clear();
      _busy = true;
      _error = null;
      _log.add(_Bubble(
          true,
          (auto != null
                  ? '(La boite ne tient pas : je demande une correction a l\'IA.)'
                  : (text.isEmpty ? '(photos)' : text)) +
              (faceNames.isEmpty
                  ? ''
                  : '\n(${faceNames.length} face${faceNames.length > 1 ? 's' : ''} : ${faceNames.join(' ; ')})'),
          photos: photos.length));
      _clearFaces();
      if (_name.text.trim().isEmpty && text.isNotEmpty) {
        _name.text = BoxProjectStore.autoName(text);
      }
    });
    _toEnd();
    try {
      final reply = await BoxChat.send(
        apiKey: key,
        model: _model,
        history: _history,
        userText: aiText,
        photos: photos,
        client: widget.network,
        research: widget.network == null,
      );
      _history
        ..add({
          'role': 'user',
          'content': photos.isEmpty
              ? text
              : '$text\n[${photos.length} photo(s) envoyee(s)]'
        })
        ..add({'role': 'assistant', 'content': reply.raw});
      await AiUsage.add(reply.costUsd, reply.inputTokens, reply.outputTokens);
      if (!mounted) return;
      _apply(reply);
      await _save();
      // the first time: the assistant gives the project a short title (the user can rename it afterwards)
      if (_nameAuto &&
          _history.length == 2 &&
          auto == null &&
          text.isNotEmpty) {
        final t = await BoxChat.title(
            apiKey: key, firstMessage: text, client: widget.network);
        if (t != null && mounted && _nameAuto) {
          setState(() => _name.text = t);
          await _save();
        }
      }
    } on PlateVisionException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          if (_input.text.isEmpty) _input.text = typed;
          if (_photos.isEmpty) _photos.addAll(photos);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // a plan that cannot be built (a board touching a post, a tab too thin...): the assistant gets the reason and corrects it, twice at most
    if (mounted && _spec != null && _problems.isNotEmpty && _fixTries < 2) {
      _fixTries++;
      await _send(
          auto:
              '[L\'application n\'a pas pu construire la boite : ${_problems.join(' ')} Corrige la spec (sans redemander les mesures deja donnees).]');
    }
  }

  /// Builds the 3D parts of [spec] (or lists why not) and keeps them for the screen. A box with rounded corners or sunk screw heads
  /// is built as a free-form solid, in the background (a few seconds); a square one at once.
  void _setSpec(BoxSpec spec) {
    final problems = spec.problems();
    _spec = spec;
    _problems = problems;
    if (problems.isNotEmpty) {
      _parts = null;
      _preview = null;
      return;
    }
    if (spec.needsDesign) {
      _building = true;
      _buildDesigned(spec);
      return;
    }
    try {
      _parts = buildBox(spec);
      _preview = boxPreview(_parts!, spec);
    } catch (e) {
      _parts = null;
      _preview = null;
      _problems = ['$e'];
    }
  }

  Future<void> _buildDesigned(BoxSpec spec) async {
    BoxParts? parts;
    String? error;
    try {
      parts = await compute(_designIn, spec);
    } catch (e) {
      error = '$e'.replaceFirst('Bad state: ', '');
    }
    if (!mounted || !identical(_spec, spec)) return;
    setState(() {
      _building = false;
      _parts = parts;
      _preview = parts == null ? null : boxPreviewOf(parts, designed: true);
      if (error != null) _problems = [error];
    });
    _saveThumb();
  }

  /// Builds a free-form part in the background (it takes a few seconds for a big one) and shows it when done.
  Future<void> _setSolid(String text) async {
    _solidText = text;
    _clearFaces();
    _building = true;
    if (mounted) setState(() {});
    SolidResult r;
    try {
      r = await compute(_buildSolidIn, text);
    } catch (e) {
      r = SolidResult(const [], const [], ['$e']);
    }
    if (!mounted || _solidText != text) return;
    setState(() {
      _building = false;
      _solid = r;
      _solidPreview = r.meshes.isEmpty ? null : previewOfSolids(r.meshes);
    });
    _saveThumb();
  }

  /// The part has just been built: the project is saved again, with its picture (not when it is only being reopened).
  void _saveThumb() {
    if (_log.isEmpty || (_reopened && _thumb != null)) return;
    _renderThumb(); // in the background: nothing waits for it
  }

  Future<void> _renderThumb() async {
    final mesh = _preview ?? _solidPreview;
    if (mesh == null || identical(mesh, _thumbOf)) return;
    _thumbOf = mesh;
    final png = await renderMeshPng(mesh);
    if (png == null || !mounted) return;
    _thumb = base64Encode(png);
    await _save();
  }

  void _clearFaces() {
    _selecting = false;
    _faces.clear();
    _facePart.clear();
    _faceTris = {};
  }

  /// A tap on the 3D part: the face around the touched triangle is selected, or unselected if it already was.
  void _onFaceTap(int tri) {
    final r = _solid;
    final mesh = _solidPreview;
    if (r == null || mesh == null) return;
    final at = _faces.indexWhere((f) => f.tris.contains(tri));
    setState(() {
      if (at >= 0) {
        _faces.removeAt(at);
        _facePart.removeAt(at);
      } else {
        if (_faces.length >= 6) return;
        _faces.add(faceAround(mesh, tri));
        var part = 0, seen = 0;
        for (var i = 0; i < r.meshes.length; i++) {
          if (tri < seen + r.meshes[i].count) {
            part = i;
            break;
          }
          seen += r.meshes[i].count;
        }
        _facePart.add(part);
      }
      _faceTris = {for (final f in _faces) ...f.tris};
    });
  }

  /// The selected faces, told to the assistant in the frame of its own text.
  String _facesForAssistant() {
    final r = _solid;
    if (r == null || _faces.isEmpty) return '';
    final shifts = r.meshes.length == 1 ? const [0.0] : previewShifts(r.meshes);
    final lines = <String>[];
    for (var i = 0; i < _faces.length; i++) {
      final p = _facePart[i];
      final off = p < r.offsets.length ? r.offsets[p] : const [0.0, 0.0, 0.0];
      lines.add('${i + 1}. ${_faces[i].describe(shift: [
            off[0] - shifts[p],
            off[1],
            off[2]
          ], part: r.names[p])}');
    }
    return '\n[Faces choisies par l\'utilisateur sur la piece (memes axes et memes coordonnees que ton "solid" : '
        'X vers la droite, Y vers l\'arriere, Z vers le haut) :\n${lines.join('\n')}\n'
        'Ses indications concernent ces faces.]';
  }

  void _apply(BoxReply reply) {
    for (final c in _answers.values) {
      c.dispose();
    }
    _answers.clear();
    _picked.clear();
    _photos.clear();
    _input.clear();
    setState(() {
      _reply = reply;
      if (reply.solid != null) {
        // a free-form part replaces the box
        _spec = null;
        _parts = null;
        _preview = null;
        _problems = const [];
        _setSolid(reply.solid!);
      } else {
        final spec = reply.spec ??
            _spec; // keep the last good plan if this answer has none
        if (spec != null) {
          _setSpec(spec);
          if (reply.spec != null) {
            _solidText = null;
            _solid = null;
            _solidPreview = null;
          }
        }
      }
      _spent += reply.costUsd;
      _log.add(_Bubble(false, reply.message));
    });
    _toEnd();
  }

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  // ---- voice and photos ----

  /// The microphone stays open until the user closes it (or sends): when the phone's recogniser stops by itself, after a silence
  /// for instance, it is started again at once and what was said so far is kept in the field.
  bool _wantListening = false;
  String _micBase = '';
  int _micSession = 0;
  bool _restarting = false;
  Timer? _micWatch;

  Future<void> _toggleListening() async {
    if (_listening) return _stopListening();
    try {
      final ok = await _speech.initialize(
        onStatus: (s) {
          if ((s == 'done' || s == 'notListening') && _wantListening)
            _restartListening();
        },
        onError: (e) {
          if (!_wantListening) return;
          if (e.permanent && !_retryable(e.errorMsg)) {
            _wantListening = false;
            _micWatch?.cancel();
            if (mounted) setState(() => _listening = false);
          } else {
            _restartListening();
          }
        },
      );
      if (!ok) {
        if (mounted) {
          setState(() =>
              _error = 'Reconnaissance vocale indisponible sur ce telephone.');
        }
        return;
      }
      _wantListening = true;
      _micBase = _input.text.trim();
      setState(() => _listening = true);
      await _startRecognizer();
      // a watchdog: whatever the phone does (the recogniser stops after a silence, after an error, with no event at all), the
      // microphone is brought back as long as the user has not closed it
      _micWatch?.cancel();
      _micWatch = Timer.periodic(const Duration(milliseconds: 700), (_) {
        if (_wantListening && mounted && !_restarting && !_speech.isListening)
          _restartListening();
      });
    } catch (_) {
      _wantListening = false;
      _micWatch?.cancel();
      if (mounted) {
        setState(() {
          _listening = false;
          _error = 'Le micro n\'a pas pu demarrer.';
        });
      }
    }
  }

  // silence and "nothing understood" are not reasons to close the microphone
  bool _retryable(String m) =>
      m.contains('no_match') || m.contains('timeout') || m.contains('busy');

  Future<void> _restartListening() async {
    if (_restarting || !_wantListening || !mounted) return;
    _restarting = true;
    try {
      // the last words of the session that ended can still arrive: let them in, then start the next one from what is written
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!_wantListening || !mounted) return;
      try {
        await _speech.cancel();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!_wantListening || !mounted) return;
      _micBase = _input.text.trim();
      await _startRecognizer();
    } catch (_) {
      // the watchdog tries again
    } finally {
      _restarting = false;
    }
  }

  String _micLast = '';

  Future<void> _startRecognizer() {
    final session = ++_micSession;
    _micLast = '';
    return _speech.listen(
      listenFor: const Duration(minutes: 30),
      pauseFor: const Duration(minutes: 30),
      listenOptions: SpeechListenOptions(
          partialResults: true,
          localeId: 'fr_FR',
          cancelOnError: false,
          listenMode: ListenMode.dictation),
      onResult: (r) {
        // the words of a session that has been replaced are not written
        if (!mounted || !_wantListening || session != _micSession) return;
        final w = r.recognizedWords.trim();
        if (w.isEmpty) return;
        // after a pause the phone may start a new sentence in the same session and drop the previous words: what was
        // recognised before is then written for good, and the new words come after it
        if (_micLast.isNotEmpty &&
            _micLast.split(' ').first.toLowerCase() !=
                w.split(' ').first.toLowerCase()) {
          _micBase = _micBase.isEmpty ? _micLast : '$_micBase $_micLast';
        }
        _micLast = w;
        setState(() {
          _input.text = _micBase.isEmpty ? w : '$_micBase $w';
          _input.selection =
              TextSelection.collapsed(offset: _input.text.length);
        });
        // the field shows the end of what is being said, not its beginning
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_inputScroll.hasClients)
            _inputScroll.jumpTo(_inputScroll.position.maxScrollExtent);
        });
        if (r.finalResult) {
          _micBase = _input.text.trim();
          _micLast = '';
        }
      },
    );
  }

  Future<void> _stopListening() async {
    _wantListening = false;
    _micWatch?.cancel();
    try {
      await _speech.stop();
    } catch (_) {}
    if (mounted) setState(() => _listening = false);
  }

  Future<void> _addPhoto(ImageSource source) async {
    final f = await ImagePicker().pickImage(
        source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
    if (f == null) return;
    final b = await f.readAsBytes();
    if (mounted) setState(() => _photos.add(b));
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

  // ---- measuring ----

  List<BoxQuestion> get _measureQuestions => [
        for (final q in _reply?.questions ?? const <BoxQuestion>[])
          if (q.isMeasure) q
      ];

  /// The board with the arrow to measure; when that arrow is small on the whole board, a close-up under it shows exactly what to
  /// measure, and a frame on the board shows where the close-up is.
  Widget _boardDiagram(BoardLayout layout, List<MeasureArrow?> arrows, int i) {
    final zoom = BoardSchematic.closeUp(layout, arrows[i]!);
    if (zoom == null)
      return BoardSchematic(
          layout: layout, arrows: arrows, current: i, height: 230);
    return Column(children: [
      BoardSchematic(
          layout: layout, arrows: arrows, current: i, height: 150, mark: zoom),
      const SizedBox(height: 6),
      BoardSchematic(
          layout: layout, arrows: arrows, current: i, height: 260, view: zoom),
    ]);
  }

  List<MeasureArrow?> get _arrows =>
      [for (final q in _measureQuestions) q.arrow];

  /// Measures every `measure` question with the Caliper, one after the other: the flat view shows the current one.
  Future<void> _measure() async {
    final qs = _measureQuestions;
    final layout = _reply?.layout;
    if (qs.isEmpty) return;
    final arrows = _arrows;
    final values = await Navigator.of(context).push<List<double?>>(
      MaterialPageRoute(
        builder: (c) => Scaffold(
          appBar: AppBar(
            title: Text(_title),
            actions: [ConnectionChip(client: widget.client)],
          ),
          body: GuidedMeasureFlow(
            client: widget.client,
            contextTitle: caliperTitle(_title),
            items: [
              for (var i = 0; i < qs.length; i++)
                GuidedItem(
                  letter: String.fromCharCode(65 + i),
                  title: qs[i].text,
                  how: qs[i].arrow == null
                      ? 'Mesurez la cote du dessin.'
                      : 'Mesurez la fleche bleue du plan.',
                  diagram: (ctx) => layout != null && qs[i].arrow != null
                      ? _boardDiagram(layout, arrows, i)
                      : FigureDiagram(
                          figure: qs[i].figure,
                          letter: String.fromCharCode(65 + i)),
                ),
            ],
            onDone: (v) => Navigator.of(c).pop(v),
          ),
        ),
      ),
    );
    if (values == null || !mounted) return;
    setState(() {
      for (var i = 0; i < qs.length; i++) {
        final v = values[i];
        if (v != null) {
          (_answers[qs[i].id] ??= TextEditingController()).text =
              v.toStringAsFixed(2);
        }
      }
    });
    // the measures go to the assistant at once, with the answers already given
    if (values.any((v) => v != null)) await _send();
  }

  // ---- screen ----

  Future<void> _resetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remise a zero'),
        content: const Text(
            'Effacer cette conversation et repartir de zero ? Ce qui est dans Ma bibliotheque reste.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Remettre a zero')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    for (final c in _answers.values) {
      c.dispose();
    }
    setState(() {
      _answers.clear();
      _picked.clear();
      _photos.clear();
      _log.clear();
      _history.clear();
      _input.clear();
      _name.clear();
      _reply = null;
      _spec = null;
      _preview = null;
      _parts = null;
      _solidText = null;
      _solid = null;
      _solidPreview = null;
      _clearFaces();
      _problems = const [];
      _error = null;
      _spent = 0;
      _projectId = DateTime.now().microsecondsSinceEpoch.toString();
    });
  }

  Future<void> _delete() async {
    if (await deleteProjectAsk(context,
            id: _projectId, name: _name.text.trim(), files: false) &&
        mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: _log.isEmpty ? null : _rename,
          child: Text(_title, overflow: TextOverflow.ellipsis),
        ),
        actions: [
          if (_log.isNotEmpty && !_busy)
            IconButton(
              tooltip: 'Supprimer',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
            ),
          IconButton(
            tooltip: 'Enregistrer dans Ma bibliotheque',
            onPressed: () => _save(say: true),
            icon: const Icon(Icons.bookmark_add_outlined),
          ),
          IconButton(
            tooltip: 'Remise a zero',
            onPressed: _log.isEmpty && _reply == null ? null : _resetAll,
            icon: const Icon(Icons.restart_alt),
          ),
          ConnectionChip(client: widget.client),
        ],
      ),
      body: Column(
        children: [
          _liveBar(context),
          Expanded(child: _content(context)),
          _inputBar(context),
        ],
      ),
    );
  }

  /// The caliper is the centre of the screen: its reading, live, or the way to connect it.
  Widget _liveBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.client,
      builder: (context, _) {
        final c = widget.client;
        final busy =
            c.state == LinkState.scanning || c.state == LinkState.connecting;
        return Container(
          width: double.infinity,
          color: scheme.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            children: [
              Icon(Icons.straighten,
                  size: 20, color: c.isLive ? scheme.primary : scheme.outline),
              const SizedBox(width: 10),
              if (c.isLive) ...[
                Text(c.last?.text ?? '0.00',
                    style: const TextStyle(
                        fontFamily: 'Orbitron',
                        fontSize: 22,
                        fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                Text(c.last?.unit ?? 'mm'),
              ] else ...[
                const Expanded(child: Text('Caliper non connecte')),
                FilledButton.tonal(
                  onPressed: busy ? null : c.connect,
                  child: Text(busy ? 'Patientez...' : 'Connecter'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _content(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    if (_log.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
              child: ToolIcon(ToolKind.box, size: 64, color: scheme.primary)),
          const SizedBox(height: 8),
          Text('Quelle boite voulez-vous ?',
              style: text.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          const Text('Dites-le, ecrivez-le ou envoyez une photo.',
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          AiModelPicker(
            model: _model,
            onChanged: (m) => setState(() => _model = m),
            estimate: '',
          ),
        ],
      );
    }
    final r = _reply;
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      children: [
        for (final b in _log) _bubble(context, b),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (_error != null)
          Card(
            color: scheme.errorContainer,
            child: Padding(
                padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        if (!_busy && r != null) ..._questions(context, r),
        if (_spec != null) _boxCard(context),
        if (_solidText != null) _solidCard(context),
        if (_spent > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Cout de l\'IA : ${usd(_spent)}',
                style: text.bodySmall, textAlign: TextAlign.center),
          ),
      ],
    );
  }

  Widget _bubble(BuildContext context, _Bubble b) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: b.fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.85),
        decoration: BoxDecoration(
          color: b.fromUser
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (b.photos > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.photo, size: 16),
                  const SizedBox(width: 4),
                  Text('${b.photos} photo${b.photos > 1 ? 's' : ''}'),
                ]),
              ),
            Text(b.text),
          ],
        ),
      ),
    );
  }

  List<Widget> _questions(BuildContext context, BoxReply r) {
    if (r.questions.isEmpty) return const [];
    final text = Theme.of(context).textTheme;
    final layout = r.layout;
    final measures = _measureQuestions;
    return [
      if (layout != null && measures.isNotEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    '${measures.length} cote${measures.length > 1 ? 's' : ''} a mesurer',
                    style: text.titleMedium),
                const SizedBox(height: 8),
                BoardSchematic(layout: layout, arrows: _arrows, height: 280),
              ],
            ),
          ),
        ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final q in r.questions.where((q) => !q.isMeasure)) ...[
                Text(q.text, style: text.titleSmall),
                const SizedBox(height: 6),
                if (q.isPhoto)
                  OutlinedButton.icon(
                    onPressed: _photoMenu,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: Text(_photos.isEmpty
                        ? 'Ajouter la photo'
                        : '${_photos.length} photo${_photos.length > 1 ? 's' : ''} prete${_photos.length > 1 ? 's' : ''}'),
                  )
                else if (q.kind == 'choice')
                  Wrap(spacing: 8, children: [
                    for (final o in q.options)
                      ChoiceChip(
                        label: Text(o),
                        selected: _picked[q.id] == o,
                        onSelected: (_) => setState(() => _picked[q.id] = o),
                      ),
                  ])
                else
                  TextField(
                    controller: _answers[q.id] ??= TextEditingController(),
                    keyboardType: q.kind == 'text'
                        ? TextInputType.text
                        : const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixText:
                          q.isMeasure ? 'mm' : (q.unit.isEmpty ? null : q.unit),
                      // the caliper's reading goes straight into the field
                      suffixIcon: q.isMeasure && widget.client.isLive
                          ? IconButton(
                              tooltip: 'Prendre la mesure du Caliper',
                              icon: const Icon(Icons.straighten),
                              onPressed: () {
                                final m = widget.client.last;
                                if (m == null) return;
                                setState(() => _answers[q.id]!.text =
                                    m.mm.toStringAsFixed(2));
                              },
                            )
                          : null,
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              if (measures.isNotEmpty)
                FilledButton.icon(
                  onPressed: _measure,
                  icon: const Icon(Icons.straighten),
                  label: Text(measures.length == 1
                      ? 'Mesurer avec le Caliper'
                      : 'Mesurer les ${measures.length} cotes avec le Caliper'),
                ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _boxCard(BuildContext context) {
    final s = _spec!;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              ToolIcon(ToolKind.box, size: 22, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    'Boite ${_n(s.outerWidth)} x ${_n(s.outerDepth)} x ${_n(s.height + s.floor + s.lid)} mm',
                    style: text.titleMedium),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
                'Interieur ${_n(s.width)} x ${_n(s.depth)} x ${_n(s.height)} mm   -   vis ${s.screw.name}'
                '${s.board != null ? '   -   carte sur ${s.board!.holes.length} entretoises' : ''}'
                '${s.cutouts.isNotEmpty ? '   -   ${s.cutouts.length} ouverture${s.cutouts.length > 1 ? 's' : ''}' : ''}',
                style: text.bodySmall),
            const SizedBox(height: 8),
            if (_problems.isNotEmpty)
              Text(_problems.join('\n'), style: TextStyle(color: scheme.error))
            else if (_preview != null || _building) ...[
              if (_building) const LinearProgressIndicator(),
              if (_preview != null)
                GearViewer(mesh: _preview!, height: 240, yaw: 0.6, pitch: 0.9),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _share('base'),
                    icon: const Icon(Icons.view_in_ar),
                    label: const Text('Socle (STL)'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => _share('lid'),
                    icon: const Icon(Icons.view_in_ar),
                    label: const Text('Couvercle (STL)'),
                  ),
                ),
              ]),
              if (widget.printer != null) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _print,
                  icon: const Icon(Icons.print),
                  label: const Text('Imprimer sur mon imprimante 3D'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _solidCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final r = _solid;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              ToolIcon(ToolKind.box, size: 22, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(
                      r == null || r.names.isEmpty
                          ? 'Piece'
                          : r.names.length == 1
                              ? r.names.first
                              : '${r.names.length} pieces',
                      style: text.titleMedium)),
            ]),
            const SizedBox(height: 8),
            if (_building)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (r != null && r.problems.isNotEmpty)
                Text(r.problems.join('\n'),
                    style: TextStyle(color: scheme.error)),
              if (_solidPreview != null) ...[
                GearViewer(
                  mesh: _solidPreview!,
                  height: _selecting ? 340 : 260,
                  yaw: 0.6,
                  pitch: 0.9,
                  onTriangleTap: _selecting ? _onFaceTap : null,
                  highlight: _faceTris,
                ),
                const SizedBox(height: 8),
                Row(children: [
                  FilterChip(
                    avatar: const Icon(Icons.touch_app, size: 18),
                    label: const Text('Choisir des faces'),
                    selected: _selecting,
                    onSelected: (v) => setState(() => _selecting = v),
                  ),
                ]),
                if (_selecting && _faces.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                        'Touchez les faces concernees, puis ecrivez ce que vous voulez.',
                        style: text.bodySmall),
                  ),
                if (_faces.isNotEmpty)
                  Wrap(spacing: 6, children: [
                    for (var i = 0; i < _faces.length; i++)
                      InputChip(
                        label: Text('${i + 1}. ${_faces[i].label}'),
                        onDeleted: () => setState(() {
                          _faces.removeAt(i);
                          _facePart.removeAt(i);
                          _faceTris = {for (final f in _faces) ...f.tris};
                        }),
                      ),
                  ]),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var i = 0; i < r!.names.length; i++)
                    FilledButton.tonalIcon(
                      onPressed: () => _shareSolid(i),
                      icon: const Icon(Icons.view_in_ar),
                      label: Text('${r.names[i]} (STL)'),
                    ),
                ]),
                if (widget.printer != null) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _printSolid,
                    icon: const Icon(Icons.print),
                    label: const Text('Imprimer sur mon imprimante 3D'),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }

  void _printSolid() {
    final r = _solid;
    if (r == null || r.meshes.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PrintPage(
        printer: widget.printer!,
        title: _title,
        parts: [
          for (var i = 0; i < r.meshes.length; i++)
            SlicePart(r.names[i], r.meshes[i].tris)
        ],
      ),
    ));
  }

  Future<void> _shareSolid(int i) async {
    final r = _solid;
    if (r == null || i >= r.meshes.length) return;
    String slug(String s) =>
        s.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_').toLowerCase();
    await shareBytes(
      '${slug(caliperTitle(_title))}_${slug(r.names[i])}.stl',
      writeBinaryStl(r.meshes[i], header: 'Linea piece'),
      'model/stl',
      text: 'Piece generee avec l\'application Linea Measure (millimetres).',
    );
  }

  void _print() {
    final p = _parts;
    if (p == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PrintPage(
        printer: widget.printer!,
        title: _title,
        parts: [
          SlicePart('Socle', p.base.tris),
          SlicePart('Couvercle', p.lid.tris),
        ],
      ),
    ));
  }

  Future<void> _share(String which) async {
    final p = _parts;
    if (p == null) return;
    final lid = which == 'lid';
    final base = caliperTitle(_title).replaceAll(' ', '_').toLowerCase();
    await shareBytes(
      lid ? '${base}_couvercle.stl' : '${base}_socle.stl',
      writeBinaryStl(lid ? p.lid : p.base,
          header: lid ? 'Linea boite couvercle' : 'Linea boite socle'),
      'model/stl',
      text: 'Boite generee avec l\'application Linea Measure (millimetres).',
    );
  }

  Widget _inputBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_photos.isNotEmpty)
                SizedBox(
                  height: 64,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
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
                                  radius: 9,
                                  child: Icon(Icons.close, size: 12)),
                            ),
                          ),
                        ]),
                    ],
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Photo',
                    onPressed: _busy ? null : _photoMenu,
                    icon: const Icon(Icons.add_a_photo_outlined),
                  ),
                  // the field grows with what is typed or dictated, up to 40 % of the screen, then it scrolls inside
                  Expanded(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.4),
                      child: TextField(
                        controller: _input,
                        scrollController: _inputScroll,
                        minLines: 1,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        decoration: InputDecoration(
                          hintText: _listening
                              ? 'Je vous ecoute...'
                              : 'Votre message',
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18)),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dicter',
                    onPressed: _busy ? null : _toggleListening,
                    icon: Icon(_listening ? Icons.mic : Icons.mic_none,
                        color: _listening ? scheme.error : null),
                  ),
                  IconButton.filled(
                    tooltip: 'Envoyer',
                    onPressed: _busy ? null : _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

SolidResult _buildSolidIn(String text) => buildSolid(text);

BoxParts _designIn(BoxSpec spec) => buildBoxDesigned(spec);
