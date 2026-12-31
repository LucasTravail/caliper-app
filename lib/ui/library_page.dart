import 'dart:convert';

import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import '../printer/printer_client.dart';
import '../models/box_project.dart';
import '../models/jetons.dart' show jetonsText;
import '../models/gear_library.dart';
import '../models/plate_library.dart';
import '../models/cad_files.dart';
import 'model_details.dart';
import 'cad_page.dart';
import 'gear_details.dart';
import 'gear_widgets.dart';
import 'plate_details.dart';
import 'plate_painter.dart' show DxfPreview;
import 'tool_icons.dart';
import 'ai_model_picker.dart' show usd;

/// Asks « Supprimer ... ? » and, if yes, deletes the 3D project (and its files). True when deleted.
Future<bool> deleteProjectAsk(BuildContext context,
    {required String id, required String name, bool files = true}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Supprimer « ${name.isEmpty ? 'cette piece' : name} » ?'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annuler')),
        FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Supprimer')),
      ],
    ),
  );
  if (ok != true) return false;
  await BoxProjectStore.delete(id);
  if (files) await CadFiles.delete(id); // only CAO pieces have files
  return true;
}

enum LibraryFilter { all, gears, plates, boxes }

/// The library: every gear, plate and box project the user kept, newest first, with a filter. A tap opens the sheet of the item.
class LibraryPage extends StatefulWidget {
  const LibraryPage(
      {super.key, this.filter = LibraryFilter.all, this.client, this.printer});

  final LibraryFilter filter;

  /// The caliper, handed on when a box project is opened to carry on measuring.
  final CaliperClient? client;

  /// The 3D printer link, handed on to a box project so that it can be printed.
  final PrinterClient? printer;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

/// A line of the list, whatever it is.
class _Entry {
  _Entry.gear(SavedGear g)
      : at = g.savedAt,
        gear = g,
        plate = null,
        box = null;

  _Entry.plate(SavedPlate p)
      : at = p.savedAt,
        gear = null,
        plate = p,
        box = null;

  _Entry.box(BoxProject b)
      : at = b.updatedAt,
        gear = null,
        plate = null,
        box = b;

  final DateTime at;
  final SavedGear? gear;
  final SavedPlate? plate;
  final BoxProject? box;
}

class _LibraryPageState extends State<LibraryPage> {
  late LibraryFilter _filter = widget.filter;
  late Future<List<_Entry>> _all = _load();

  Future<List<_Entry>> _load() async {
    final g = await GearStore.load();
    final p = await PlateStore.load();
    final b = await BoxProjectStore.load();
    return [
      for (final x in g) _Entry.gear(x),
      for (final x in p) _Entry.plate(x),
      for (final x in b) _Entry.box(x)
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  void _reload() => setState(() {
        _all = _load();
      });

  Future<void> _deleteBox(BoxProject b) async {
    if (await deleteProjectAsk(context,
            id: b.id, name: b.name, files: b.cadCode != null) &&
        mounted) {
      _reload();
    }
  }

  Future<void> _open(_Entry e) async {
    final Widget page = e.gear != null
        ? GearDetailPage(gear: e.gear!)
        : e.plate != null
            ? PlateDetailPage(plate: e.plate!)
            : e.box!.cadCode != null
                ? CadPage(
                    project: e.box,
                    client: widget.client,
                    printer: widget.printer)
                : ModelDetailPage(project: e.box!);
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
                    (_filter == LibraryFilter.plates && e.plate != null) ||
                    (_filter == LibraryFilter.boxes && e.box != null))
                  e,
            ];
            final nGears = all.where((e) => e.gear != null).length,
                nPlates = all.where((e) => e.plate != null).length,
                nBoxes = all.where((e) => e.box != null).length;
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
                    ChoiceChip(
                        label: Text('3D ($nBoxes)'),
                        selected: _filter == LibraryFilter.boxes,
                        onSelected: (_) =>
                            setState(() => _filter = LibraryFilter.boxes)),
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
                          'Tout ce que vous enregistrez (pignons, plaques, boites) est ici, avec ses fichiers.',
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
                      onLongPress:
                          e.box == null ? null : () => _deleteBox(e.box!),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            if (e.gear != null)
                              GearThumb(spec: e.gear!.spec, size: 72)
                            else if (e.plate != null)
                              SizedBox(
                                  width: 72,
                                  child: DxfPreview(
                                      entities: e.plate!.entities, height: 72))
                            else if (e.box!.thumb != null)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: ColoredBox(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .surfaceContainerHighest,
                                    child: Image.memory(
                                        base64Decode(e.box!.thumb!),
                                        width: 72,
                                        height: 72,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true)),
                              )
                            else
                              SizedBox(
                                  width: 72,
                                  height: 72,
                                  child: Center(
                                      child: ToolIcon(ToolKind.box,
                                          size: 44,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary))),
                            const SizedBox(width: 14),
                            Expanded(
                                child: e.gear != null
                                    ? _gearText(e.gear!, text)
                                    : e.plate != null
                                        ? _plateText(e.plate!, text)
                                        : _boxText(e.box!, text)),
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

  Widget _boxText(BoxProject b, TextTheme text) {
    final s = b.spec;
    String n(String k) => (((s?[k]) as num?) ?? 0).round().toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(b.name,
            style: text.titleMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(b.cadCode != null
            ? (b.aiLabel.isEmpty ? 'CAO par IA' : 'CAO par IA  -  ${b.aiLabel}')
            : s == null
                ? 'Modelisation 3D'
                : 'Boite  -  interieur ${n('width')} x ${n('depth')} x ${n('height')} mm'),
        Text.rich(
            TextSpan(children: [
              TextSpan(
                  text:
                      '${_date(b.updatedAt)}${b.spent > 0 ? '  -  IA : ${jetonsText(b.jetons)}' : ''}'),
              // the price, faintly, for the developer
              if (b.spent > 0)
                TextSpan(
                    text: '  ${usd(b.spent)}',
                    style: const TextStyle(fontSize: 10, color: Colors.white30)),
            ]),
            style: text.bodySmall),
      ],
    );
  }
}
