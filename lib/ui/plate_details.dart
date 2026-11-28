import 'dart:io';

import 'package:flutter/material.dart';

import '../dxf/dxf.dart';
import '../models/gear.dart' show GearMesh, writeBinaryStl;
import '../models/plate.dart';
import '../models/plate_library.dart';
import '../models/plate_mesh.dart';
import 'gear_details.dart' show safeFileName, shareBytes;
import 'gear_widgets.dart' show GearViewer;
import 'plate_painter.dart' show DxfPreview;

/// The solid plate (outline + holes, extruded by the thickness), or null if the plate cannot be drawn or has no thickness.
GearMesh? plateMeshOf(SavedPlate p) {
  final t = p.thickness, w = p.width, h = p.height;
  if (t == null || t <= 0 || w == null || h == null || p.problems.isNotEmpty)
    return null;
  return buildPlateMesh(w, h, t, p.plan.holePolygons(p.effective),
      outline: p.plan.outlinePolygon(p.effective));
}

/// One saved plate: the plan, the 3D part if the thickness was measured, the photo, rename, send, delete.
class PlateDetailPage extends StatefulWidget {
  const PlateDetailPage({super.key, required this.plate});

  final SavedPlate plate;

  @override
  State<PlateDetailPage> createState() => _PlateDetailPageState();
}

class _PlateDetailPageState extends State<PlateDetailPage> {
  late final TextEditingController _name =
      TextEditingController(text: widget.plate.name);
  late final GearMesh? _mesh = plateMeshOf(widget.plate);
  late final Future<File?> _photo = PlatePhotos.file(widget.plate.photoName);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    FocusScope.of(context).unfocus();
    await PlateStore.rename(widget.plate.id, _name.text);
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Nom enregistre.')));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer cette plaque ?'),
        content: Text(
            '« ${widget.plate.name} » et sa photo seront retirees de la bibliotheque.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok != true) return;
    await PlateStore.delete(widget.plate.id);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plate;
    final text = Theme.of(context).textTheme;
    final base = safeFileName(_name.text, fallback: 'plaque');
    String n(double v) => v.toStringAsFixed(2).replaceAll('.', ',');
    final problems = p.problems;
    final items = p.plan.items;
    return Scaffold(
      appBar: AppBar(
        title: Text(p.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              tooltip: 'Supprimer',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline))
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (problems.isNotEmpty)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(problems.join('\n'))),
              )
            else
              DxfPreview(entities: p.entities),
            const SizedBox(height: 12),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                for (final it in items)
                  if (p.values[it.letter] != null)
                    Text('${it.letter} = ${n(p.effective[it.letter]!)}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
            Text(
                '(mm${p.roundStep == 0 ? '' : ', arrondi a ${p.roundStep.toString().replaceAll('.', ',')}'})',
                style: text.bodySmall),
            if (_mesh != null) ...[
              const SizedBox(height: 16),
              Text('En 3D, epaisseur ${n(p.thickness!)} mm',
                  style: text.titleSmall),
              const SizedBox(height: 8),
              GearViewer(mesh: _mesh!, height: 260, yaw: 0.5, pitch: 0.9),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Glissez pour tourner, pincez pour zoomer.',
                    style: text.bodySmall),
              ),
            ],
            FutureBuilder<File?>(
              future: _photo,
              builder: (context, snap) {
                final f = snap.data;
                if (f == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Photo', style: text.titleSmall),
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: () =>
                            Navigator.of(context).push(MaterialPageRoute<void>(
                          fullscreenDialog: true,
                          builder: (_) => Scaffold(
                            appBar:
                                AppBar(title: const Text('Photo de la plaque')),
                            body: InteractiveViewer(
                                maxScale: 8,
                                child: Center(child: Image.file(f))),
                          ),
                        )),
                        child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.file(f,
                                height: 180,
                                fit: BoxFit.cover,
                                width: double.infinity)),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: 'Nom de la plaque',
                helperText:
                    'Fichiers envoyes : $base.dxf${_mesh != null ? '  /  $base.stl' : ''}',
                suffixIcon: IconButton(
                    tooltip: 'Enregistrer le nom',
                    icon: const Icon(Icons.check),
                    onPressed: _saveName),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _saveName(),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: problems.isNotEmpty
                  ? null
                  : () => shareBytes('$base.dxf',
                      writeDxf(p.entities).codeUnits, 'application/dxf',
                      text:
                          'Plan DXF genere avec l\'application Linea Measure.'),
              icon: const Icon(Icons.email),
              label: const Text('Envoyer le DXF (mail, partage...)'),
            ),
            if (_mesh != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => shareBytes('$base.stl',
                    writeBinaryStl(_mesh!, header: base), 'model/stl',
                    text:
                        'Plaque en 3D generee avec l\'application Linea Measure.'),
                icon: const Icon(Icons.view_in_ar),
                label: const Text('Envoyer le 3D (STL)'),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    'STL en millimetres : choisissez Millimetres a l\'import dans votre logiciel.',
                    style: text.bodySmall),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
