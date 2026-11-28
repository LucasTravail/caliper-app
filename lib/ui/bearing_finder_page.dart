import 'dart:async';

import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import '../ble/caliper_protocol.dart';
import '../models/bearing.dart';
import 'connection_chip.dart';
import '../models/measurement.dart';
import 'bearing_diagram.dart';

/// Catalogue of bearing types, then guided measurement of d, D and B with the Caliper, then the reference.
class BearingFinderPage extends StatefulWidget {
  const BearingFinderPage({super.key, required this.client});

  final CaliperClient client;

  @override
  State<BearingFinderPage> createState() => _BearingFinderPageState();
}

// ---- catalogue ----

enum _Family { all, balls, rollers, thrust }

class _Type {
  const _Type(this.name, this.sub, this.family, {this.available = false});

  final String name;
  final String sub;
  final _Family family;
  final bool available;
}

const _types = [
  _Type('Rigide a billes',
      'Une rangee, le plus courant. Series 60, 62, 63 (ISO).', _Family.balls,
      available: true),
  _Type('Contact oblique', 'Charges radiales et axiales combinees.',
      _Family.balls),
  _Type('Double rangee a billes', 'Deux rangees de billes, plus large.',
      _Family.balls),
  _Type('A rouleaux cylindriques', 'Fortes charges radiales.', _Family.rollers),
  _Type('Butee a billes', 'Charges axiales uniquement.', _Family.thrust),
];

const _familyNames = {
  _Family.all: 'Tous',
  _Family.balls: 'A billes',
  _Family.rollers: 'A rouleaux',
  _Family.thrust: 'Butees',
};

// ---- the three measures ----

class _Step {
  const _Step(this.dim, this.title, this.how, this.symbol);

  final BearingDim dim;
  final String title;
  final String how;
  final String symbol;
}

const _steps = [
  _Step(
    BearingDim.bore,
    'Alesage (diametre interieur)',
    'Passez les becs de mesure interieure (les petits becs du haut) dans le trou du roulement. '
        'Ecartez-les jusqu\'a toucher la bague interieure, sans forcer.',
    'A',
  ),
  _Step(
    BearingDim.outer,
    'Diametre exterieur',
    'Posez le roulement entre les grands becs, a plat. Serrez doucement sur la bague exterieure '
        '(pas sur le flasque) et cherchez la valeur la plus grande.',
    'B',
  ),
  _Step(
    BearingDim.width,
    'Largeur (epaisseur)',
    'Posez le roulement sur la tranche entre les grands becs, un bec sur chaque face. Serrez doucement. '
        'Flasques ou joints ne changent presque pas la largeur.',
    'C',
  ),
];

enum _Phase { waitZero, measuring, cancelled }

class _BearingFinderPageState extends State<BearingFinderPage> {
  /// 0 = catalogue, 1..3 = the three measures, 4 = result.
  int _page = 0;
  _Family _family = _Family.all;
  _Phase _phase = _Phase.measuring;
  final List<double?> _values = [null, null, null];
  final TextEditingController _manual = TextEditingController();
  late final Future<List<Bearing>> _bearings = Bearing.loadDeepGroove();
  StreamSubscription<CaptureEvent>? _sub;
  bool _sawMove =
      false; // zero step without the guided firmware: the jaws were opened at least once

  CaliperClient get _client => widget.client;

  @override
  void initState() {
    super.initState();
    _sub = _client.captures.listen(_onCaliperEvent);
    _client.addListener(_watchZero);
  }

  /// Older firmware sends no "zero done" event: detect it when the reading goes back to 0.00 after the jaws were opened.
  void _watchZero() {
    if (_page != 1 ||
        _phase != _Phase.waitZero ||
        _client.guided ||
        !_client.isLive) return;
    final m = _client.last;
    if (m == null) return;
    if (m.mm.abs() >= 0.05) {
      _sawMove = true;
    } else if (_sawMove && m.mm.abs() < 0.02 && mounted) {
      setState(() => _phase = _Phase.measuring);
    }
  }

  @override
  void dispose() {
    _client.removeListener(_watchZero);
    _sub?.cancel();
    _client.cancelRequest();
    _manual.dispose();
    super.dispose();
  }

  // ---- talking to the caliper ----

  void _onCaliperEvent(CaptureEvent e) {
    if (_page < 1 || _page > 3 || !mounted) return;
    final i = _page - 1;
    switch (e.kind) {
      case CaptureKind.zeroDone:
        setState(() => _phase = _Phase.measuring);
      case CaptureKind.captured:
        if (e.label.isNotEmpty && e.label != _steps[i].symbol)
          return; // late answer of another step
        _values[i] = e.mm;
        _goto(_page + 1);
      case CaptureKind.cancelled:
        setState(() => _phase = _Phase.cancelled);
    }
  }

  /// Tells the caliper which dimension to measure (the zero is done once, on the first one).
  Future<void> _request(int i) async {
    if (!_client.guided) return;
    if (i == 0) await _client.setContext('Roulement a billes');
    await _client.requestMeasure(
        label: _steps[i].symbol, step: i + 1, total: 3, zeroFirst: i == 0);
  }

  void _goto(int page) {
    setState(() {
      _page = page;
      if (page >= 1 && page <= 3) {
        final i = page - 1;
        final v = _values[i];
        _manual.text = v == null ? '' : v.toStringAsFixed(2);
        _sawMove = false;
        _phase =
            (i == 0 && _client.isLive) ? _Phase.waitZero : _Phase.measuring;
        _request(i);
      } else {
        _client.cancelRequest();
      }
    });
  }

  // ---- layout ----

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trouver un roulement'),
        leading:
            _page == 0 ? null : BackButton(onPressed: () => _goto(_page - 1)),
        actions: [ConnectionChip(client: _client)],
      ),
      body: SafeArea(
        child: switch (_page) {
          0 => _catalogue(context),
          4 => _result(context),
          _ => _measure(context, _page - 1),
        },
      ),
    );
  }

  // ---- catalogue ----

  Widget _catalogue(BuildContext context) {
    final shown = _types
        .where((t) => _family == _Family.all || t.family == _family)
        .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Quel type de roulement ?',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final f in _Family.values)
              ChoiceChip(
                label: Text(_familyNames[f]!),
                selected: _family == f,
                onSelected: (_) => setState(() => _family = f),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (final t in shown) _typeCard(context, t),
        if (shown.every((t) => !t.available))
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Pas encore de base de donnees pour cette famille.'),
          ),
        const SizedBox(height: 16),
        Text(
          'Photo : R. Henrik Nilsson, CC BY 4.0 (Wikimedia Commons).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _typeCard(BuildContext context, _Type t) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: t.available ? () => _goto(1) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
              minHeight:
                  112), // grows with the text (big fonts) instead of overflowing
          child: Row(
            children: [
              SizedBox.square(
                dimension: 112,
                child: t.available
                    ? Image.asset(deepGroovePhoto,
                        fit: BoxFit.cover, cacheWidth: 300)
                    : ColoredBox(
                        color: scheme.surfaceContainerHighest,
                        child: Icon(Icons.image_not_supported_outlined,
                            color: scheme.outline),
                      ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(t.name,
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(t.sub,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 6),
                      Text(
                        t.available ? 'Disponible' : 'Bientot',
                        style: TextStyle(
                            color:
                                t.available ? scheme.primary : scheme.outline,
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
    );
  }

  // ---- one measure ----

  Widget _measure(BuildContext context, int i) {
    final step = _steps[i];
    return ListenableBuilder(
      listenable: _client,
      builder: (context, _) {
        final live = _client.isLive ? _client.last : null;
        final guided = _client.guided;
        if (_phase == _Phase.waitZero) return _zeroStep(context, live, guided);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Roulement a billes  -  mesure ${i + 1} sur 3',
                style: Theme.of(context).textTheme.labelLarge),
            Text('${step.title}  (${step.symbol})',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Center(child: BearingDiagram(highlight: step.dim, size: 220)),
            const SizedBox(height: 12),
            Text(step.how),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(
                      live == null
                          ? 'Caliper non connecte'
                          : '${live.mm.toStringAsFixed(2)} mm',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    if (guided) ...[
                      const SizedBox(height: 8),
                      Text(_guidedText(step.symbol),
                          textAlign: TextAlign.center),
                      if (_phase == _Phase.cancelled)
                        TextButton(
                            onPressed: () => _goto(_page),
                            child: const Text('Relancer la mesure')),
                      if (_client.state == LinkState.demo)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: FilledButton.tonalIcon(
                            onPressed: _client.demoMainButton,
                            icon: const Icon(Icons.radio_button_checked),
                            label: Text(_phase == _Phase.waitZero
                                ? 'Bouton principal (demo) : zero'
                                : 'Bouton principal (demo) : capturer'),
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
            const SizedBox(height: 8),
            ExpansionTile(
              key: ValueKey('manual$i$guided'),
              initiallyExpanded: !guided,
              title: const Text('Capturer a l\'ecran ou saisir a la main'),
              children: [
                FilledButton.icon(
                  onPressed: live == null
                      ? null
                      : () => setState(
                          () => _manual.text = live.mm.toStringAsFixed(2)),
                  icon: const Icon(Icons.straighten),
                  label: const Text('Prendre la valeur du Caliper'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _manual,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText: '${step.symbol} en mm',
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
                if (typed != null) _values[i] = typed;
                _goto(i + 2);
              },
              child: Text(i == 2 ? 'Voir la reference' : 'Suivant'),
            ),
            TextButton(
              onPressed: () {
                _values[i] = null;
                _goto(i + 2);
              },
              child: const Text('Je ne peux pas mesurer cette cote'),
            ),
          ],
        );
      },
    );
  }

  /// Step 0: zero the caliper first. Done by the main button; the app notices it and then shows the measuring instructions.
  Widget _zeroStep(BuildContext context, Measurement? live, bool guided) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Roulement a billes  -  avant de commencer',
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
          onPressed: () => setState(() => _phase = _Phase.measuring),
          child: const Text('Le zero est deja fait'),
        ),
      ],
    );
  }

  String _guidedText(String symbol) {
    switch (_phase) {
      case _Phase.waitZero:
        return 'Sur le Caliper : fermez le pied a coulisse, puis appuyez sur le bouton principal pour la remise a zero.';
      case _Phase.measuring:
        return 'Mesurez $symbol, puis appuyez sur le bouton principal du Caliper pour capturer.';
      case _Phase.cancelled:
        return 'Mesure annulee sur le Caliper.';
    }
  }

  // ---- result ----

  Widget _result(BuildContext context) {
    return FutureBuilder<List<Bearing>>(
      future: _bearings,
      builder: (context, snap) {
        if (snap.hasError)
          return Center(
              child: Text('Erreur de lecture de la base : ${snap.error}'));
        if (!snap.hasData)
          return const Center(child: CircularProgressIndicator());
        var matches = findBearings(snap.data!,
            bore: _values[0], outer: _values[1], width: _values[2]);
        final measured = _values.any((v) => v != null);
        final exact = matches.isNotEmpty;
        if (!exact && measured) {
          // nothing within 0.3 mm: still show the closest references so the user can compare with the marking on the bearing
          matches = findBearings(snap.data!,
                  bore: _values[0],
                  outer: _values[1],
                  width: _values[2],
                  tolerance: 3)
              .take(3)
              .toList();
        }
        String fmt(double? v) => v == null ? '--' : v.toStringAsFixed(2);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Vos mesures', style: Theme.of(context).textTheme.labelLarge),
            Text(
                'A = ${fmt(_values[0])}   B = ${fmt(_values[1])}   C = ${fmt(_values[2])}  (mm)',
                style: Theme.of(context).textTheme.titleMedium),
            Text('A alesage, B diametre exterieur, C largeur',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            if (!measured)
              const Text(
                  'Aucune mesure : revenez en arriere et mesurez au moins une cote.')
            else if (!exact) ...[
              const Text(
                'Aucune reference ne correspond a moins de 0,3 mm sur chaque cote. Voici les plus proches : '
                'comparez avec la reference gravee sur le roulement, et reverifiez vos mesures (surtout l\'alesage).',
              ),
              const SizedBox(height: 8),
              for (var k = 0; k < matches.length; k++)
                _matchCard(context, matches[k], best: false),
            ] else ...[
              if (matches.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '${matches.length} references possibles : mesurez une cote de plus pour trancher.',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.tertiary),
                  ),
                ),
              for (var k = 0; k < matches.length && k < 8; k++)
                _matchCard(context, matches[k], best: k == 0),
            ],
            const SizedBox(height: 16),
            OutlinedButton(
                onPressed: () => _goto(1),
                child: const Text('Corriger les mesures')),
            TextButton(
              onPressed: () {
                _values.fillRange(0, 3, null);
                _goto(0);
              },
              child: const Text('Nouvelle recherche'),
            ),
          ],
        );
      },
    );
  }

  Widget _matchCard(BuildContext context, BearingMatch m,
      {required bool best}) {
    final b = m.bearing;
    String n(double v) => v.toStringAsFixed(0);
    String gap(String l, double? v, double nominal) => v == null
        ? ''
        : '  $l ${v - nominal >= 0 ? '+' : ''}${(v - nominal).toStringAsFixed(2)}';
    return Card(
      color: best ? Theme.of(context).colorScheme.primaryContainer : null,
      child: ListTile(
        title: Text(b.ref, style: Theme.of(context).textTheme.headlineSmall),
        subtitle: Text(
          '${b.series}\nA ${n(b.bore)}  x  B ${n(b.outer)}  x  C ${n(b.width)} mm\n'
          'Ecarts de vos mesures :${gap('A', _values[0], b.bore)}${gap('B', _values[1], b.outer)}${gap('C', _values[2], b.width)}',
        ),
        isThreeLine: true,
      ),
    );
  }
}
