import 'package:flutter/material.dart';

import '../models/gear_library.dart';
import '../models/plate_library.dart';
import 'gear_details.dart';
import 'gear_widgets.dart';
import 'plate_details.dart';
import 'plate_painter.dart' show DxfPreview;

enum LibraryFilter { all, gears, plates }

/// The library: every gear and plate the user kept, newest first, with a filter. A tap opens the sheet of the item.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, this.filter = LibraryFilter.all});

  final LibraryFilter filter;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

/// A line of the list, whatever it is.
class _Entry {
  _Entry.gear(SavedGear g)
      : at = g.savedAt,
        gear = g,
        plate = null;

  _Entry.plate(SavedPlate p)
      : at = p.savedAt,
        gear = null,
        plate = p;

  final DateTime at;
  final SavedGear? gear;
  final SavedPlate? plate;
}

class _LibraryPageState extends State<LibraryPage> {
  late LibraryFilter _filter = widget.filter;
  late Future<List<_Entry>> _all = _load();

  Future<List<_Entry>> _load() async {
    final g = await GearStore.load();
    final p = await PlateStore.load();
    return [
      for (final x in g) _Entry.gear(x),
      for (final x in p) _Entry.plate(x)
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  void _reload() => setState(() => _all = _load());

  Future<void> _open(_Entry e) async {
    final page = e.gear != null
        ? GearDetailPage(gear: e.gear!)
        : PlateDetailPage(plate: e.plate!);
    await Navigator.of(context)
        .push(MaterialPageRoute<bool>(builder: (_) => page));
    if (mounted) _reload();
  }

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Ma bibliotheque')),
      body: SafeArea(
        child: FutureBuilder<List<_Entry>>(
          future: _all,
          builder: (context, snap) {
            if (!snap.hasData)
              return const Center(child: CircularProgressIndicator());
            final all = snap.data!;
            final shown = [
              for (final e in all)
                if (_filter == LibraryFilter.all ||
                    (_filter == LibraryFilter.gears && e.gear != null) ||
                    (_filter == LibraryFilter.plates && e.plate != null))
                  e,
            ];
            final nGears = all.where((e) => e.gear != null).length,
                nPlates = all.length - nGears;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                        label: Text('Tout (${all.length})'),
                        selected: _filter == LibraryFilter.all,
                        onSelected: (_) =>
                            setState(() => _filter = LibraryFilter.all)),
                    ChoiceChip(
                        label: Text('Pignons ($nGears)'),
                        selected: _filter == LibraryFilter.gears,
                        onSelected: (_) =>
                            setState(() => _filter = LibraryFilter.gears)),
                    ChoiceChip(
                        label: Text('Plaques ($nPlates)'),
                        selected: _filter == LibraryFilter.plates,
                        onSelected: (_) =>
                            setState(() => _filter = LibraryFilter.plates)),
                  ],
                ),
                const SizedBox(height: 8),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      children: [
                        Icon(Icons.bookmarks_outlined,
                            size: 64,
                            color: Theme.of(context).colorScheme.outline),
                        const SizedBox(height: 12),
                        Text('Rien d\'enregistre ici', style: text.titleMedium),
                        const SizedBox(height: 8),
                        const Text(
                          'Apres avoir mesure un pignon ou une plaque, touchez « Enregistrer » : vous le retrouverez ici, avec ses fichiers.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                for (final e in shown)
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _open(e),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            if (e.gear != null)
                              GearThumb(spec: e.gear!.spec, size: 72)
                            else
                              SizedBox(
                                  width: 72,
                                  child: DxfPreview(
                                      entities: e.plate!.entities, height: 72)),
                            const SizedBox(width: 14),
                            Expanded(
                                child: e.gear != null
                                    ? _gearText(e.gear!, text)
                                    : _plateText(e.plate!, text)),
                            const Icon(Icons.chevron_right),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _gearText(SavedGear g, TextTheme text) {
    String c(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(g.name,
            style: text.titleMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(
            'Pignon  -  ${g.spec.z} dents, module ${g.spec.mn.toString().replaceAll('.', ',')}'
            '${g.spec.beta != 0 ? ', helice ${g.spec.beta.toStringAsFixed(g.spec.beta == g.spec.beta.roundToDouble() ? 0 : 1)}°' : ''}'),
        Text(
            'Alesage ${c(g.spec.bore)}  -  largeur ${c(g.spec.faceWidth)} mm${g.spec.hasHub ? '  -  moyeu' : ''}${g.spec.hasKey ? '  -  clavette' : ''}',
            style: text.bodySmall),
        Text(
            '${_date(g.savedAt)}${g.source == 'photo' ? '  -  reconnu par IA' : ''}',
            style: text.bodySmall),
      ],
    );
  }

  Widget _plateText(SavedPlate p, TextTheme text) {
    String c(double v) =>
        v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1).replaceAll('.', ',');
    final holes = p.plate.holes.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(p.name,
            style: text.titleMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(
            'Plaque  -  ${p.width == null ? '' : '${c(p.width!)} x ${c(p.height!)} mm'}'),
        Text(
            '$holes trou${holes > 1 ? 's' : ''}${p.thickness != null ? '  -  epaisseur ${c(p.thickness!)} mm (3D)' : ''}${p.photoName != null ? '  -  photo' : ''}',
            style: text.bodySmall),
        Text(_date(p.savedAt), style: text.bodySmall),
      ],
    );
  }
}
