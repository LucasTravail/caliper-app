import 'dart:typed_data';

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
import '../printer/printer_client.dart';
import '../printer/slicer.dart' show SlicePart;
import 'ai_model_picker.dart';
import 'board_schematic.dart';
import 'connection_chip.dart';
import 'figure_diagram.dart';
import 'gear_details.dart' show shareBytes;
import 'gear_widgets.dart' show GearViewer;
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
      {super.key, required this.client, this.network, this.project, this.printer});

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
  final List<Map<String, dynamic>> _history = []; // what the model gets back each turn
  final TextEditingController _input = TextEditingController();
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
  List<String> _problems = const [];
  bool _busy = false;
  String? _error;
  double _spent = 0;

  // voice
  final SpeechToText _speech = SpeechToText();
  bool _listening = false;

  static const _examples = [
    'Une boite pour un ESP32 DevKit',
    'Une boite pour un Arduino Uno',
    'Une boite pour une carte avec 5 prises RJ45',
    'Un boitier pour une batterie 18650',
  ];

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
    _name.dispose();
    _scroll.dispose();
    for (final c in _answers.values) {
      c.dispose();
    }
    _wantListening = false;
    _speech.stop();
    super.dispose();
  }

  String _n(double v) => v.toStringAsFixed(2).replaceAll('.', ',');

  // ---- the project ----

  String get _title => _name.text.trim().isEmpty ? 'Faire une boite' : _name.text.trim();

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
      model: _model.id,
      spent: _spent,
    ));
    if (!mounted) return;
    setState(() {});
    if (say) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('« ${_name.text.trim()} » enregistre dans Ma bibliotheque.'),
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
              onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('OK')),
        ],
      ),
    );
    if (v == null || v.isEmpty || !mounted) return;
    setState(() => _name.text = v);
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
        final a = q.kind == 'choice' ? _picked[q.id] : _answers[q.id]?.text.trim();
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

  Future<void> _send() async {
    if (_busy) return;
    final text = _compose();
    if (text.isEmpty && _photos.isEmpty) return;
    var key = await ApiKeyStore.read();
    if (key == null) {
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (_) => const KeyDialog());
      key = await ApiKeyStore.read();
      if (key == null) return;
    }
    if (_listening) await _stopListening();
    final photos = List<Uint8List>.of(_photos);
    setState(() {
      _busy = true;
      _error = null;
      _log.add(_Bubble(true, text.isEmpty ? '(photos)' : text, photos: photos.length));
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
        userText: text,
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
    } on PlateVisionException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Builds the 3D parts of [spec] (or lists why not) and keeps them for the screen.
  void _setSpec(BoxSpec spec) {
    var problems = spec.problems();
    BoxParts? parts;
    GearMesh? preview;
    if (problems.isEmpty) {
      try {
        parts = buildBox(spec);
        preview = boxPreview(parts, spec);
      } catch (e) {
        problems = ['$e'];
      }
    }
    _spec = spec;
    _parts = parts;
    _preview = preview;
    _problems = problems;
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
      final spec = reply.spec ?? _spec; // keep the last good plan if this answer has none
      if (spec != null) _setSpec(spec);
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

  Future<void> _toggleListening() async {
    if (_listening) return _stopListening();
    try {
      final ok = await _speech.initialize(
        onStatus: (s) {
          if ((s == 'done' || s == 'notListening') && _wantListening) _restartListening();
        },
        onError: (e) {
          if (!_wantListening) return;
          if (e.permanent && !_retryable(e.errorMsg)) {
            _wantListening = false;
            if (mounted) setState(() => _listening = false);
          } else {
            _restartListening();
          }
        },
      );
      if (!ok) {
        if (mounted) {
          setState(() => _error = 'Reconnaissance vocale indisponible sur ce telephone.');
        }
        return;
      }
      _wantListening = true;
      _micBase = _input.text.trim();
      setState(() => _listening = true);
      await _startRecognizer();
    } catch (_) {
      _wantListening = false;
      if (mounted) {
        setState(() {
          _listening = false;
          _error = 'Le micro n\'a pas pu demarrer.';
        });
      }
    }
  }

  // silence and "nothing understood" are not reasons to close the microphone
  bool _retryable(String m) => m.contains('no_match') || m.contains('timeout');

  bool _restarting = false;

  Future<void> _restartListening() async {
    if (_restarting || !_wantListening || !mounted) return;
    _restarting = true;
    try {
      _micBase = _input.text.trim();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (_wantListening && mounted) await _startRecognizer();
    } finally {
      _restarting = false;
    }
  }

  Future<void> _startRecognizer() => _speech.listen(
        listenFor: const Duration(minutes: 30),
        pauseFor: const Duration(minutes: 30),
        listenOptions: SpeechListenOptions(partialResults: true, localeId: 'fr_FR'),
        onResult: (r) {
          if (!mounted || !_wantListening) return;
          setState(() {
            _input.text = _micBase.isEmpty ? r.recognizedWords : '$_micBase ${r.recognizedWords}';
            _input.selection = TextSelection.collapsed(offset: _input.text.length);
          });
        },
      );

  Future<void> _stopListening() async {
    _wantListening = false;
    try {
      await _speech.stop();
    } catch (_) {}
    if (mounted) setState(() => _listening = false);
  }

  Future<void> _addPhoto(ImageSource source) async {
    final f = await ImagePicker()
        .pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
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

  List<BoxQuestion> get _measureQuestions =>
      [for (final q in _reply?.questions ?? const <BoxQuestion>[]) if (q.isMeasure) q];

  List<MeasureArrow?> get _arrows => [for (final q in _measureQuestions) q.arrow];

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
                      ? BoardSchematic(
                          layout: layout, arrows: arrows, current: i, height: 230)
                      : FigureDiagram(figure: qs[i].figure, letter: String.fromCharCode(65 + i)),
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
          (_answers[qs[i].id] ??= TextEditingController()).text = v.toStringAsFixed(2);
        }
      }
    });
  }

  // ---- screen ----

  Future<void> _resetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remise a zero'),
        content: const Text('Effacer cette conversation et repartir de zero ? Ce qui est dans Ma bibliotheque reste.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remettre a zero')),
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
      _problems = const [];
      _error = null;
      _spent = 0;
      _projectId = DateTime.now().microsecondsSinceEpoch.toString();
    });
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
          Center(child: ToolIcon(ToolKind.box, size: 64, color: scheme.primary)),
          const SizedBox(height: 8),
          Text('Quelle boite voulez-vous ?',
              style: text.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          const Text('Dites-le, ecrivez-le ou envoyez une photo.',
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Nom du projet',
              hintText: 'Ex. Boitier switch RJ45',
              border: OutlineInputBorder(),
              suffixIcon: Icon(Icons.edit_outlined),
            ),
            onSubmitted: (_) => _save(say: true),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in _examples)
                ActionChip(
                    label: Text(e),
                    onPressed: () => setState(() => _input.text = e)),
            ],
          ),
          const SizedBox(height: 16),
          AiModelPicker(
            model: _model,
            onChanged: (m) => setState(() => _model = m),
            estimate: 'environ ${usd(_model.cost(4000, 3000))} par message',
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
            child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        if (!_busy && r != null) ..._questions(context, r),
        if (_spec != null) _boxCard(context),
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
          color: b.fromUser ? scheme.primaryContainer : scheme.surfaceContainerHigh,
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
            else if (_preview != null) ...[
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
                                  radius: 9, child: Icon(Icons.close, size: 12)),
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
                        minLines: 1,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        decoration: InputDecoration(
                          hintText: _listening ? 'Je vous ecoute...' : 'Votre message',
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