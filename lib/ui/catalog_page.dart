import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import '../models/catalog.dart';
import 'catalog_diagram.dart';
import 'connection_chip.dart';
import 'guided_measure.dart';

/// The families of parts handled by [CatalogPage].
enum CatKind { seals, belts, springs }

/// Measure with the Caliper, find the reference: seals, belts and springs (same steps as the bearings).
class CatalogPage extends StatefulWidget {
  const CatalogPage({super.key, required this.client, required this.kind});

  final CaliperClient client;
  final CatKind kind;

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

enum _Stage { variant, setup, measure, result }

/// The measures of a spring (not looked up in a catalogue, worked out).
const List<CatField> _springFields = [
  CatField('wire', 'Diametre du fil',
      'Grands becs sur le fil, entre deux spires, sans le serrer.'),
  CatField('outer', 'Diametre exterieur',
      'Grands becs autour du ressort, a l\'endroit le plus large.'),
  CatField('length', 'Longueur libre',
      'Ressort au repos, non comprime, d\'une extremite a l\'autre.'),
];

class _CatalogPageState extends State<CatalogPage> {
  _Stage _stage = _Stage.variant;
  CatVariant? _variant;
  Map<String, double> _values = {}; // measured, before the divisor
  final _coils = TextEditingController(text: '8');
  final _teeth = TextEditingController();
  bool _closedEnds = true;

  bool get _springs => widget.kind == CatKind.springs;

  List<CatVariant> get _variants => switch (widget.kind) {
        CatKind.seals => sealVariants,
        CatKind.belts => beltVariants,
        CatKind.springs => const [],
      };

  List<CatField> get _fields => _springs ? _springFields : _variant!.fields;

  String get _title => switch (widget.kind) {
        CatKind.seals => 'Joints',
        CatKind.belts => 'Courroies',
        CatKind.springs => 'Ressorts',
      };

  @override
  void initState() {
    super.initState();
    if (_springs) _stage = _Stage.setup;
  }

  @override
  void dispose() {
    _coils.dispose();
    _teeth.dispose();
    super.dispose();
  }

  void _back() {
    setState(() {
      switch (_stage) {
        case _Stage.variant:
          Navigator.of(context).pop();
        case _Stage.setup:
          if (_springs) {
            Navigator.of(context).pop();
          } else {
            _stage = _Stage.variant;
          }
        case _Stage.measure:
        case _Stage.result:
          _stage = _Stage.setup;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _stage == _Stage.variant || (_springs && _stage == _Stage.setup),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_title),
          actions: [ConnectionChip(client: widget.client)],
        ),
        body: switch (_stage) {
          _Stage.variant => _variantList(context),
          _Stage.setup => _setup(context),
          _Stage.measure => GuidedMeasureFlow(
              client: widget.client,
              contextTitle: _title,
              items: [
                for (var i = 0; i < _fields.length; i++)
                  GuidedItem(
                    letter: String.fromCharCode(65 + i),
                    title: _fields[i].title,
                    how: _fields[i].how,
                    diagram: (_) => CatDiagram(
                        variant: _springs ? 'spring' : _variant!.id,
                        field: _fields[i].key,
                        letter: String.fromCharCode(65 + i)),
                  ),
              ],
              onDone: (v) => setState(() {
                _values = {
                  for (var i = 0; i < _fields.length; i++)
                    if (v[i] != null) _fields[i].key: v[i]!
                };
                _stage = _Stage.result;
              }),
            ),
          _Stage.result => _result(context),
        },
      ),
    );
  }

  Widget _variantList(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final v in _variants)
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(12),
              title: Text(v.title),
              subtitle: Text(v.hint),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => setState(() {
                _variant = v;
                _values = {};
                _stage = _Stage.setup;
              }),
            ),
          ),
      ],
    );
  }

  Widget _setup(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final v = _variant;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (v != null) Text(v.title, style: text.titleLarge),
        if (v != null) Text(v.hint),
        if (v != null) CatDiagram(variant: v.id, field: _fields.first.key),
        if (_springs) ...[
          CatDiagram(variant: 'spring', field: 'outer'),
          const SizedBox(height: 8),
          TextField(
            controller: _coils,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
                labelText: 'Nombre de spires (total)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: true, label: Text('Extremites fermees')),
              ButtonSegment(value: false, label: Text('Ouvertes')),
            ],
            selected: {_closedEnds},
            onSelectionChanged: (s) => setState(() => _closedEnds = s.first),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => setState(() => _stage = _Stage.measure),
          child: Text('Commencer les mesures  (${_fields.length})'),
        ),
      ],
    );
  }

  String _n(double v, [int d = 2]) => v.toStringAsFixed(d).replaceAll('.', ',');

  Widget _result(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (_values.length < _fields.length) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('Il manque des mesures', style: text.titleLarge),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => setState(() => _stage = _Stage.measure),
            child: const Text('Reprendre les mesures')),
      ]);
    }
    return _springs ? _springResult(context) : _matchResult(context);
  }

  Widget _springResult(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final coils = double.tryParse(_coils.text.replaceAll(',', '.')) ?? 0;
    final s = SpringSpec(
        wire: _values['wire']!,
        outer: _values['outer']!,
        freeLength: _values['length']!,
        coils: coils,
        closedEnds: _closedEnds);
    final std = standardWire(s.wire);
    final problem = s.problem;
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(k)),
            Text(v, style: text.titleSmall),
          ]),
        );
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Votre ressort', style: text.titleLarge),
      const SizedBox(height: 8),
      row('Fil',
          '${_n(s.wire)} mm${std != null && (std - s.wire).abs() > 0.004 ? '   (standard ${_n(std)})' : ''}'),
      row('Diametre exterieur', '${_n(s.outer)} mm'),
      row('Diametre interieur', '${_n(s.innerDia)} mm'),
      row('Diametre moyen', '${_n(s.meanDia)} mm'),
      row('Longueur libre', '${_n(s.freeLength)} mm'),
      row('Spires',
          '${_n(s.coils, s.coils == s.coils.roundToDouble() ? 0 : 1)}'),
      if (problem != null)
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child:
              Padding(padding: const EdgeInsets.all(12), child: Text(problem)),
        )
      else ...[
        const Divider(),
        row('Raideur', '${_n(s.rate)} N/mm'),
        row('Course maxi (jusqu\'aux spires jointives)', '${_n(s.stroke)} mm'),
        row('Longueur spires jointives', '${_n(s.solidLength)} mm'),
        row('Pas', '${_n(s.pitch)} mm'),
        row('Indice D/d', _n(s.index, 1)),
        row('Longueur de fil', '${_n(s.wireLength, 0)} mm'),
        if (s.index < 4 || s.index > 12)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child:
                Text('Indice hors de 4 a 12 : ressort difficile a fabriquer.'),
          ),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Acier a ressort, compression.'),
        ),
      ],
      const SizedBox(height: 16),
      OutlinedButton(
          onPressed: () => setState(() => _stage = _Stage.setup),
          child: const Text('Modifier le nombre de spires')),
      TextButton(
          onPressed: () => setState(() => _stage = _Stage.measure),
          child: const Text('Corriger les mesures')),
    ]);
  }

  Widget _matchResult(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final v = _variant!;
    final measured = {
      for (final f in v.fields)
        if (_values[f.key] != null) f.key: _values[f.key]! / f.divisor
    };
    final found = findEntries(v, measured);
    final isToothed = v.id == 'toothed';
    final teeth = int.tryParse(_teeth.text);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Wrap(spacing: 14, children: [
        for (var i = 0; i < v.fields.length; i++)
          if (measured[v.fields[i].key] != null)
            Text(
                '${String.fromCharCode(65 + i)}  ${_n(measured[v.fields[i].key]!)}',
                style: text.bodyMedium),
      ]),
      const SizedBox(height: 8),
      if (found.isEmpty)
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
                'Aucune reference ne correspond. Verifiez les mesures, ou la piece est hors normes.'),
          ),
        )
      else
        for (var k = 0; k < found.length && k < 8; k++)
          Card(
            child: ListTile(
              leading: k == 0 ? const Icon(Icons.check_circle) : null,
              title: Text(found[k].entry.ref),
              subtitle: Text(
                  '${found[k].entry.detail}\necart ${_n(found[k].error)} mm'),
              isThreeLine: true,
            ),
          ),
      if (isToothed && found.isNotEmpty) ...[
        const SizedBox(height: 8),
        TextField(
          controller: _teeth,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
              labelText: 'Nombre de dents de la courroie (pour la longueur)',
              border: const OutlineInputBorder(),
              helperText: teeth == null || teeth <= 0
                  ? null
                  : 'Longueur : ${_n(teeth * found.first.entry.v['pitch']!, 1)} mm'),
          onChanged: (_) => setState(() {}),
        ),
      ],
      const SizedBox(height: 16),
      OutlinedButton(
          onPressed: () => setState(() => _stage = _Stage.measure),
          child: const Text('Corriger les mesures')),
      TextButton(
          onPressed: () => setState(() {
                _stage = _springs ? _Stage.setup : _Stage.variant;
              }),
          child: const Text('Nouvelle recherche')),
    ]);
  }
}
