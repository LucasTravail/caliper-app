import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';

import '../models/box.dart';
import '../models/box_project.dart';
import '../models/gear.dart' show GearMesh, writeBinaryStl;
import '../models/solid.dart';
import 'linea_brand.dart' show kPartColors;
import 'gear_details.dart' show shareBytes;
import 'gear_widgets.dart' show GearViewer;
import 'library_page.dart' show deleteProjectAsk;

/// The parts of an old "Modelisation 3D" project, built again from what was kept (a box spec or a free-form text).
class OldParts {
  OldParts(this.names, this.meshes, this.problems);
  final List<String> names;
  final List<GearMesh> meshes;
  final List<String> problems;
}

OldParts buildOldParts(BoxProject p) {
  try {
    if (p.solid != null) {
      final r = buildSolid(p.solid!);
      return OldParts(r.names, r.meshes, r.problems);
    }
    if (p.spec != null) {
      final spec = BoxSpec.fromJson(p.spec!);
      final problems = spec.problems();
      if (problems.isNotEmpty) return OldParts(const [], const [], problems);
      final parts = spec.needsDesign ? buildBoxDesigned(spec) : buildBox(spec);
      return OldParts(
          const ['Socle', 'Couvercle'], [parts.base, parts.lid], const []);
    }
  } catch (e) {
    return OldParts(const [], const [], ['$e'.replaceFirst('Bad state: ', '')]);
  }
  return OldParts(const [], const [], const ['Ce projet n\'a pas de piece.']);
}

/// An old "Modelisation 3D" project of the library: its part in 3D, the STL of each piece, delete.
class ModelDetailPage extends StatefulWidget {
  const ModelDetailPage({super.key, required this.project});
  final BoxProject project;

  @override
  State<ModelDetailPage> createState() => _ModelDetailPageState();
}

class _ModelDetailPageState extends State<ModelDetailPage> {
  late final Future<OldParts> _parts = compute(buildOldParts, widget.project);
  final _hidden = <int>{};
  GearMesh? _shown;

  Future<void> _delete() async {
    final p = widget.project;
    if (await deleteProjectAsk(context, id: p.id, name: p.name, files: false) &&
        mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _share(OldParts r, int i) async {
    String slug(String s) =>
        s.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_').toLowerCase();
    await shareBytes(
      '${slug(widget.project.name)}_${slug(r.names[i])}.stl',
      writeBinaryStl(r.meshes[i], header: 'Linea piece'),
      'model/stl',
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.project.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              tooltip: 'Supprimer',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline)),
        ],
      ),
      body: FutureBuilder<OldParts>(
        future: _parts,
        builder: (context, snap) {
          final r = snap.data;
          if (r == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (r.meshes.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ColoredBox(
                    color: scheme.surfaceContainerHighest,
                    child: Builder(builder: (_) {
                      final mesh = _shown ??= previewOfSolids(r.meshes);
                      // the pieces are put one after the other in the shown mesh: the piece of each triangle follows
                      final of = Uint16List(mesh.count);
                      var t = 0;
                      for (var i = 0; i < r.meshes.length; i++) {
                        for (var k = 0; k < r.meshes[i].count; k++) {
                          of[t++] = i;
                        }
                      }
                      return GearViewer(
                          mesh: mesh,
                          height: 340,
                          yaw: 0.6,
                          pitch: 0.9,
                          partOf: r.meshes.length >= 2 ? of : null,
                          partColors: kPartColors,
                          hiddenParts: _hidden);
                    }),
                  ),
                ),
                if (r.meshes.length >= 2)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(spacing: 6, runSpacing: 4, children: [
                      for (var i = 0; i < r.meshes.length; i++)
                        FilterChip(
                          avatar: Icon(Icons.circle,
                              size: 12,
                              color: kPartColors[i % kPartColors.length]),
                          label: Text(r.names[i]),
                          selected: !_hidden.contains(i),
                          onSelected: (on) => setState(
                              () => on ? _hidden.remove(i) : _hidden.add(i)),
                        ),
                    ]),
                  ),
              ],
              if (r.problems.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(r.problems.join('\n'),
                      style: TextStyle(color: scheme.error)),
                ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < r.meshes.length; i++)
                  FilledButton.tonalIcon(
                    onPressed: () => _share(r, i),
                    icon: const Icon(Icons.ios_share, size: 18),
                    label: Text('${r.names[i]} (STL)'),
                  ),
              ]),
            ],
          );
        },
      ),
    );
  }
}
