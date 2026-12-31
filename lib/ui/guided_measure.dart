import 'dart:async';

import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import 'connection_chip.dart' show showCaliperSheet;
import '../ble/caliper_protocol.dart';
import '../models/measurement.dart';

/// One dimension to measure, named by a letter, with the picture that points it out.
class GuidedItem {
  const GuidedItem(
      {required this.letter,
      required this.title,
      required this.how,
      required this.diagram,
      this.input,
      this.fill = false,
      this.initial,
      this.other,
      this.otherShown});

  /// "Autre reponse": I do not know, I did not understand, my own words. True when one was given (the flow goes on).
  final Future<bool> Function(BuildContext context)? other;

  /// The other answer given, to show it (null: none).
  final String? Function()? otherShown;

  /// A value already known, filled in before the measure.
  final double? initial;

  /// A question whose answer takes the whole screen (a picture with it): not in a list that scrolls.
  final bool fill;

  final String letter;
  final String title;
  final String how;
  final Widget Function(BuildContext context) diagram;

  /// A question that is not measured (a choice, a number, text): the widget that answers it, shown in place of the Caliper. Its
  /// value stays with the caller; the flow gives null for it.
  final Widget Function(BuildContext context)? input;

  bool get isMeasure => input == null;
}

/// Guided measurement with the Caliper: first the zero (always), then each [items] entry in turn.
/// The Caliper shows the letter and captures with its main button; without the newer firmware the user taps on the phone.
class GuidedMeasureFlow extends StatefulWidget {
  const GuidedMeasureFlow({
    super.key,
    required this.client,
    required this.contextTitle,
    required this.items,
    required this.onDone,
  });

  final CaliperClient client;

  /// Title shown on the Caliper screen (ASCII, 16 characters max).
  final String contextTitle;
  final List<GuidedItem> items;

  /// Called with one value (mm, or null if skipped) per item, in order.
  final void Function(List<double?> values) onDone;

  @override
  State<GuidedMeasureFlow> createState() => _GuidedMeasureFlowState();
}

class _GuidedMeasureFlowState extends State<GuidedMeasureFlow> {
  /// -1 = the zero step, then 0.. = the items.
  int _i = 0;

  /// The measure that follows the zero step.
  int _zeroFor = 0;
  late final List<double?> _values = [for (final i in widget.items) i.initial];
  final TextEditingController _manual = TextEditingController();
  StreamSubscription<CaptureEvent>? _sub;
  bool _sawMove =
      false; // older firmware: the jaws were opened at least once during the zero step
  bool _cancelled = false;

  CaliperClient get _client => widget.client;
  int get _n => widget.items.length;

  @override
  void initState() {
    super.initState();
    _sub = _client.captures.listen(_onEvent);
    _client.addListener(_watchZero);
    _client.addListener(_watchLink);
    _wasLive = _client.isLive;
    if (_n > 0 && widget.items[0].isMeasure) {
      _zeroed = _client.isLive;
      _i = _client.isLive ? -1 : 0;
      _request(zeroFirst: true);
    } else {
      _i = 0;
    }
    final first = _n > 0 ? _values[0] : null;
    if (first != null) _manual.text = first.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _client.removeListener(_watchZero);
    _client.removeListener(_watchLink);
    _sub?.cancel();
    _client.cancelRequest();
    _manual.dispose();
    super.dispose();
  }

  Future<void> _request({required bool zeroFirst}) async {
    if (!_client.guided || _n == 0) return;
    await _client.setContext(widget.contextTitle);
    // the caliper's radio link is slow: leave it time to deal with the title before the request
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;
    final i = _i < 0 ? _zeroFor : _i;
    await _client.requestMeasure(
        label: widget.items[i].letter,
        step: i + 1,
        total: _n,
        zeroFirst: zeroFirst);
  }

  void _onEvent(CaptureEvent e) {
    if (!mounted) return;
    switch (e.kind) {
      case CaptureKind.zeroDone:
        if (_i == -1) _show(_zeroFor);
      case CaptureKind.captured:
        if (_i < 0 || !widget.items[_i].isMeasure) return;
        if (e.label.isNotEmpty && e.label != widget.items[_i].letter)
          return; // late answer of another step
        _values[_i] = e.mm;
        _next();
      case CaptureKind.cancelled:
        setState(() => _cancelled = true);
    }
  }

  /// Older firmware sends no "zero done" event: the reading going back to 0.00 after the jaws were opened means it is done.
  void _watchZero() {
    if (_i != -1 || _client.guided || !_client.isLive || !mounted) return;
    final m = _client.last;
    if (m == null) return;
    if (m.mm.abs() >= 0.05) {
      _sawMove = true;
    } else if (_sawMove && m.mm.abs() < 0.02) {
      _show(_zeroFor);
    }
  }

  bool _wasLive = false;

  /// The caliper connected (or came back after being switched off): its zero is not sure any more.
  /// On a measure (or the zero step), the zero is asked again right away; on a question, before the next measure.
  void _watchLink() {
    final live = _client.isLive;
    if (live == _wasLive || !mounted) return;
    _wasLive = live;
    _zeroed = false;
    if (!live) return;
    final atMeasure =
        _i == -1 || (_i >= 0 && _i < _n && widget.items[_i].isMeasure);
    if (atMeasure) _goTo(_i == -1 ? _zeroFor : _i);
  }

  void _show(int i) {
    setState(() {
      _i = i;
      _cancelled = false;
      _sawMove = false;
      final v = (i >= 0 && i < _n) ? _values[i] : null;
      _manual.text = v == null ? '' : v.toStringAsFixed(2);
    });
  }

  /// The caliper was zeroed in this flow (it is zeroed once, before the first measure, or when the user asks for it).
  bool _zeroed = false;

  /// Next step. A question: the caliper waits for nothing. A measure: the zero first if it was not done yet.
  void _goTo(int i) {
    if (!widget.items[i].isMeasure) {
      _show(i);
      _client.cancelRequest();
      return;
    }
    if (!_zeroed && _client.isLive) {
      _zeroed = true;
      setState(() {
        _zeroFor = i;
        _i = -1;
        _cancelled = false;
        _sawMove = false;
      });
      _request(zeroFirst: true);
      return;
    }
    _show(i);
    _request(zeroFirst: false);
  }

  void _next() {
    if (_i + 1 >= _n) {
      _client.cancelRequest();
      widget.onDone(List.of(_values));
      return;
    }
    _goTo(_i + 1);
  }

  /// The button under each step for an answer other than the expected one, and the one already given.
  Widget _otherButton(BuildContext context) {
    final item = widget.items[_i];
    final ask = item.other;
    if (ask == null) return const SizedBox.shrink();
    final shown = item.otherShown?.call();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (shown != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Reponse : $shown',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall),
        ),
      TextButton.icon(
        onPressed: () async {
          if (await ask(context) && mounted) _next();
        },
        icon: const Icon(Icons.help_outline),
        label: const Text('Pas compris, je ne sais pas, autre reponse...'),
      ),
    ]);
  }

  void _previous() {
    if (_i <= 0) return;
    _goTo(_i - 1);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _client,
      builder: (context, _) {
        final live = _client.isLive ? _client.last : null;
        if (_i == -1) return _zeroStep(context, live);
        return widget.items[_i].isMeasure
            ? _measureStep(context, live)
            : _questionStep(context);
      },
    );
  }

  Widget _zeroStep(BuildContext context, Measurement? live) {
    final scheme = Theme.of(context).colorScheme;
    final guided = _client.guided;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
            _zeroFor == 0
                ? 'Avant de commencer'
                : 'Mesure ${_zeroFor + 1} sur $_n',
            style: Theme.of(context).textTheme.labelLarge),
        Text('Remise a zero du Caliper',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Icon(Icons.restart_alt, size: 56, color: scheme.primary),
                const SizedBox(height: 12),
                Text(
                  live == null ? '--.--' : '${live.mm.toStringAsFixed(2)} mm',
                  style: Theme.of(context).textTheme.displaySmall,
                ),
                const SizedBox(height: 12),
                const Text(
                  '1. Fermez completement le pied a coulisse.\n2. Appuyez sur le bouton principal du Caliper.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  guided
                      ? 'En attente de la remise a zero sur le Caliper...'
                      : 'En attente : l\'affichage doit revenir a 0.00 apres avoir ouvert puis ferme le pied...',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.tertiary),
                ),
                if (_client.state == LinkState.demo)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: FilledButton.tonalIcon(
                      onPressed: _client.demoMainButton,
                      icon: const Icon(Icons.radio_button_checked),
                      label: const Text('Bouton principal (demo) : zero'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        TextButton(
          onPressed: () {
            _show(_zeroFor);
            _request(
                zeroFirst:
                    false); // the zero is declared done: the next press of the main button must capture
          },
          child: const Text('Le zero est deja fait'),
        ),
      ],
    );
  }

  /// Not connected: one big button that connects (several found: the sheet to choose one).
  Widget _connectButton(BuildContext context) {
    final s = _client.state;
    final busy = s == LinkState.scanning || s == LinkState.connecting;
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton.icon(
        onPressed: busy
            ? null
            : s == LinkState.choosing
                ? () => showCaliperSheet(context, _client)
                : _client.connect,
        icon: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.bluetooth_searching),
        label: Text(
            busy
                ? 'Recherche du Caliper...'
                : s == LinkState.choosing
                    ? 'Choisir le Caliper'
                    : 'Connecter le Caliper',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _stepTitle(BuildContext context, GuidedItem item) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${item.isMeasure ? 'Mesure' : 'Question'} ${_i + 1} sur $_n',
              style: Theme.of(context).textTheme.labelLarge),
          Text('${item.letter}  -  ${item.title}',
              style: Theme.of(context).textTheme.titleLarge),
        ],
      );

  Widget _questionStep(BuildContext context) {
    final item = widget.items[_i];
    if (item.fill) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _stepTitle(context, item),
            const SizedBox(height: 8),
            Expanded(child: item.input!(context)),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _next,
              child: Text(_i == _n - 1 ? 'Terminer' : 'Suivant'),
            ),
            _otherButton(context),
            if (_i > 0)
              TextButton(onPressed: _previous, child: const Text('Precedent')),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _stepTitle(context, item),
        const SizedBox(height: 16),
        item.input!(context),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _next,
          child: Text(_i == _n - 1 ? 'Terminer' : 'Suivant'),
        ),
        _otherButton(context),
        if (_i > 0)
          TextButton(onPressed: _previous, child: const Text('Precedent')),
      ],
    );
  }

  Widget _measureStep(BuildContext context, Measurement? live) {
    final item = widget.items[_i];
    final guided = _client.guided;
    // all on one screen: the picture takes the room left, so that turning the part does not move the page; only the controls
    // below scroll, if they do not fit (keyboard open, manual entry open)
    return LayoutBuilder(
      builder: (context, room) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _stepTitle(context, item),
            const SizedBox(height: 8),
            Expanded(child: Center(child: item.diagram(context))),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: room.maxHeight * 0.55),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(item.how),
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            if (live == null)
                              _connectButton(context)
                            else
                              Text(
                                '${live.mm.toStringAsFixed(2)} mm',
                                style:
                                    Theme.of(context).textTheme.headlineMedium,
                              ),
                            if (guided) ...[
                              const SizedBox(height: 8),
                              Text(
                                _cancelled
                                    ? 'Mesure annulee sur le Caliper.'
                                    : 'Mesurez ${item.letter}, puis appuyez sur le bouton principal du Caliper pour capturer.',
                                textAlign: TextAlign.center,
                              ),
                              if (_cancelled)
                                TextButton(
                                  onPressed: () {
                                    setState(() => _cancelled = false);
                                    _request(zeroFirst: false);
                                  },
                                  child: const Text('Relancer la mesure'),
                                ),
                              if (_client.state == LinkState.demo)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: FilledButton.tonalIcon(
                                    onPressed: _client.demoMainButton,
                                    icon:
                                        const Icon(Icons.radio_button_checked),
                                    label: const Text(
                                        'Bouton principal (demo) : capturer'),
                                  ),
                                ),
                            ] else if (live != null)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  'Capture au bouton du Caliper : disponible apres la mise a jour du firmware. En attendant, utilisez le bouton ci-dessous.',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    ExpansionTile(
                      key: ValueKey('manual$_i$guided'),
                      initiallyExpanded: !guided,
                      title:
                          const Text('Capturer a l\'ecran ou saisir a la main'),
                      children: [
                        FilledButton.icon(
                          onPressed: live == null
                              ? null
                              : () => setState(() =>
                                  _manual.text = live.mm.toStringAsFixed(2)),
                          icon: const Icon(Icons.straighten),
                          label: const Text('Prendre la valeur du Caliper'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _manual,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                              labelText: '${item.letter} en mm',
                              border: const OutlineInputBorder()),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: () {
                        final typed =
                            double.tryParse(_manual.text.replaceAll(',', '.'));
                        if (typed != null) _values[_i] = typed;
                        _next();
                      },
                      child: Text(_i == _n - 1 ? 'Terminer' : 'Suivant'),
                    ),
                    _otherButton(context),
                    if (_i > 0)
                      TextButton(
                          onPressed: _previous, child: const Text('Precedent')),
                    TextButton.icon(
                      onPressed: () {
                        setState(() {
                          _zeroFor = _i;
                          _i = -1;
                          _cancelled = false;
                          _sawMove = false;
                        });
                        _request(zeroFirst: true);
                      },
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('Remise a zero du Caliper'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
