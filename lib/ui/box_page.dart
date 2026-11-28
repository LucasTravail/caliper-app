import 'dart:convert';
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
import '../models/gear.dart' show GearMesh, writeBinaryStl;
import 'ai_model_picker.dart';
import 'connection_chip.dart';
import 'gear_details.dart' show shareBytes;
import 'gear_widgets.dart' show GearViewer;
import 'guided_measure.dart';
import 'plate_page.dart' show KeyDialog;
import 'premium.dart';
import 'tool_icons.dart';

/// "Faire une boite": the user says (typing, voice, photos) what the box is for, the assistant asks what it needs, has the
/// dimensions measured with the Caliper, and the box appears in 3D with its two STL files.
class BoxPage extends StatefulWidget {
  const BoxPage({super.key, required this.client, this.network});

  final CaliperClient client;

  /// For the tests: a fake network.
  final http.Client? network;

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
  final ScrollController _scroll = ScrollController();
  final List<Uint8List> _photos = [];
  final Map<String, TextEditingController> _answers = {};
  final Map<String, String> _picked = {};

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
    'Une boite pour mon propre circuit imprime',
    'Un boitier pour une batterie 18650',
  ];

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    for (final c in _answers.values) {
      c.dispose();
    }
    _speech.stop();
    super.dispose();
  }

  String _n(double v) => v.toStringAsFixed(2).replaceAll('.', ',');

  // ---- sending ----

  /// What the user answered to the current questions, as lines of text, then what they typed.
  String _compose() {
    final lines = <String>[];
    final r = _reply;
    if (r != null) {
      for (final q in r.questions) {
        final a = q.kind == 'choice'
            ? _picked[q.id]
            : _answers[q.id]?.text.trim();
        if (a != null && a.isNotEmpty) {
          lines.add('${q.text} : $a${q.kind == 'choice' || q.unit.isEmpty ? '' : ' ${q.unit}'}'
              '${q.isMeasure ? ' mm' : ''}');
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
      _log.add(_Bubble(true, text, photos: photos.length));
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
      );
      _history
        ..add({
          'role': 'user',
          'content': photos.isEmpty ? text : '$text\n[${photos.length} photo(s) envoyee(s)]'
        })
        ..add({'role': 'assistant', 'content': reply.raw});
      await AiUsage.add(reply.costUsd, reply.inputTokens, reply.outputTokens);
      if (!mounted) return;
      _apply(reply);
    } on PlateVisionException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _apply(BoxReply reply) {
    for (final c in _answers.values) {
      c.dispose();
    }
    _answers.clear();
    _picked.clear();
    _photos.clear();
    _input.clear();
    BoxParts? parts;
    GearMesh? preview;
    var problems = const <String>[];
    final spec = reply.spec ?? _spec; // keep the last good plan if this answer has none
    if (spec != null) {
      problems = spec.problems();
      if (problems.isEmpty) {
        try {
          parts = buildBox(spec);
          preview = boxPreview(parts, spec);
        } catch (e) {
          problems = ['$e'];
        }
      }
    }
    setState(() {
      _reply = reply;
      _spec = spec;
      _parts = parts;
      _preview = preview;
      _problems = problems;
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

  Future<void> _toggleListening() async {
    if (_listening) return _stopListening();
    try {
      final ok = await _speech.initialize(
        onStatus: (s) {
          if ((s == 'done' || s == 'notListening') && mounted) {
            setState(() => _listening = false);
          }
        },
        onError: (_) {
          if (mounted) setState(() => _listening = false);
        },
      );
      if (!ok) {
        if (mounted) {
          setState(() => _error = 'Reconnaissance vocale indisponible sur ce telephone.');
        }
        return;
      }
      final before = _input.text.trim();
      setState(() => _listening = true);
      await _speech.listen(
        listenOptions:
            SpeechListenOptions(partialResults: true, localeId: 'fr_FR'),
        onResult: (r) {
          if (!mounted) return;
          setState(() {
            _input.text =
                before.isEmpty ? r.recognizedWords : '$before ${r.recognizedWords}';
            _input.selection =
                TextSelection.collapsed(offset: _input.text.length);
          });
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _listening = false;
          _error = 'Le micro n\'a pas pu demarrer.';
        });
      }
    }
  }

  Future<void> _stopListening() async {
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

  /// Measures the questions of kind `measure` that are still empty, one after the other with the Caliper.
  Future<void> _measure() async {
    final r = _reply;
    if (r == null) return;
    final qs = [for (final q in r.questions) if (q.isMeasure) q];
    if (qs.isEmpty) return;
    final values = await Navigator.of(context).push<List<double?>>(
      MaterialPageRoute(
        builder: (c) => Scaffold(
          appBar: AppBar(title: const Text('Mesures')),
          body: GuidedMeasureFlow(
            client: widget.client,
            contextTitle: 'Boite',
            items: [
              for (var i = 0; i < qs.length; i++)
                GuidedItem(
                  letter: String.fromCharCode(65 + i),
                  title: qs[i].text,
                  how: 'Mesurez avec le pied a coulisse.',
                  diagram: (ctx) => SizedBox(
                    height: 110,
                    child: Center(
                        child: ToolIcon(ToolKind.box,
                            size: 64, color: Theme.of(ctx).colorScheme.primary)),
                  ),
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
  }

  // ---- screen ----

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Faire une boite'),
        actions: [ConnectionChip(client: widget.client)],
      ),
      body: Column(
        children: [
          Expanded(child: _content(context)),
          _inputBar(context),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    if (_log.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(child: ToolIcon(ToolKind.box, size: 72, color: scheme.primary)),
          const SizedBox(height: 12),
          Text('Quelle boite voulez-vous ?',
              style: text.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          const Text('Dites-le, ecrivez-le ou envoyez une photo.',
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final e in _examples)
                ActionChip(
                    label: Text(e),
                    onPressed: () => setState(() => _input.text = e)),
            ],
          ),
          const SizedBox(height: 20),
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
            child: Padding(
                padding: const EdgeInsets.all(12), child: Text(_error!)),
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
    final hasMeasure = r.questions.any((q) => q.isMeasure);
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final q in r.questions) ...[
                Text(q.text, style: text.titleSmall),
                const SizedBox(height: 6),
                if (q.kind == 'choice')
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
                      suffixText: q.isMeasure ? 'mm' : (q.unit.isEmpty ? null : q.unit),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              if (hasMeasure)
                OutlinedButton.icon(
                  onPressed: _measure,
                  icon: const Icon(Icons.straighten),
                  label: const Text('Mesurer avec le Caliper'),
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
              Text(_problems.join('\n'),
                  style: TextStyle(color: scheme.error))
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
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _share(String which) async {
    final p = _parts;
    if (p == null) return;
    final lid = which == 'lid';
    await shareBytes(
      lid ? 'boite_couvercle.stl' : 'boite_socle.stl',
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
                children: [
                  IconButton(
                    tooltip: 'Photo',
                    onPressed: _busy ? null : _photoMenu,
                    icon: const Icon(Icons.add_a_photo_outlined),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: _listening ? 'Je vous ecoute...' : 'Votre message',
                        isDense: true,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22)),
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

/// For the tests: the JSON a canned assistant would answer.
String boxReplyJson(Map<String, dynamic> m) => jsonEncode(m);
