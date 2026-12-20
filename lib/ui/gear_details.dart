import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../dxf/dxf.dart';
import '../models/gear.dart';
import '../models/gear_library.dart';
import 'gear_widgets.dart';

/// Writes [bytes] to a temporary file called [fileName] and opens the phone's share sheet (mail, messages...).
Future<void> shareBytes(String fileName, List<int> bytes, String mime,
    {String text = ''}) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}${Platform.pathSeparator}$fileName');
  await file.writeAsBytes(bytes);
  await SharePlus.instance.share(
    ShareParams(
        files: [XFile(file.path, mimeType: mime, name: fileName)],
        subject: fileName,
        text: text.isEmpty ? null : text), // share_plus refuses an empty text
  );
}

/// The name made safe for a file name (no / \ : * ? " < > |), never empty.
String safeFileName(String name, {String fallback = 'pignon'}) {
  final t = name
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'\.(stl|dxf)$', caseSensitive: false), '')
      .trim();
  return t.isEmpty ? fallback : t;
}

/// The characteristics of a gear, one per line.
class GearSpecTable extends StatelessWidget {
  const GearSpecTable({super.key, required this.spec});

  final GearSpec spec;

  @override
  Widget build(BuildContext context) {
    final s = spec;
    String n(double v, [int d = 2]) =>
        v.toStringAsFixed(d).replaceAll('.', ',');
    final rows = <(String, String)>[
      ('Module normal', '${n(s.mn)} mm'),
      if (s.beta != 0) ('Module apparent', '${n(s.mt, 3)} mm'),
      if (s.beta != 0) ('Sens de l\'helice', s.leftHand ? 'gauche' : 'droite'),
      if (s.beta != 0) ('Angle d\'helice', '${n(s.beta, 1)}°'),
      ('Angle de pression', '${n(s.alpha, 0)}°'),
      ('Dents', '${s.z}'),
      ('Diametre primitif', '${n(s.pitchDia)} mm'),
      ('Diametre exterieur', '${n(s.tipDia)} mm'),
      ('Diametre de pied', '${n(s.rootDia)} mm'),
      ('Alesage', '${n(s.bore)} mm'),
      ('Largeur de denture', '${n(s.faceWidth)} mm'),
      if (s.hasHub)
        ('Moyeu', 'diametre ${n(s.hubDia!)} mm, longueur ${n(s.hubLen!)} mm'),
      if (s.wantsScrews)
        (
          'Vis de blocage',
          '${s.screwCount} x trou de ${n(s.screwDia!)} mm${s.hasScrews ? '' : ' (pas dessine en 3D)'}'
        ),
      if (s.hasKey)
        (
          'Rainure de clavette',
          'largeur ${n(s.keyWidth!)} mm, profondeur ${n(s.keyTotal! - s.bore)} mm au-dela de l\'alesage'
        ),
    ];
    return Column(
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                    width: 160,
                    child: Text(r.$1,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.outline))),
                Expanded(child: Text(r.$2)),
              ],
            ),
          ),
      ],
    );
  }
}

/// The two export buttons of a gear: 3D (STL) and flat profile (DXF), named after [name].
class GearExportButtons extends StatelessWidget {
  const GearExportButtons({super.key, required this.spec, required this.name});

  final GearSpec spec;
  final String name;

  @override
  Widget build(BuildContext context) {
    final base = safeFileName(name);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: () => shareBytes(
              '$base.stl',
              writeBinaryStl(buildGearMesh(spec, steps: 12), header: base),
              'model/stl',
              text: 'Pignon genere avec l\'application Caliper.'),
          icon: const Icon(Icons.view_in_ar),
          label: const Text('Envoyer le 3D (STL)'),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text(
            'STL = maillage 3D en millimetres. Dans SolidWorks : Ouvrir, type STL, option « Solide » dans les options d\'import. '
            'C\'est un maillage, pas un modele parametrique.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => shareBytes('$base.dxf',
              writeDxf(gearProfileDxf(spec)).codeUnits, 'application/dxf',
              text: 'Profil 2D genere avec l\'application Caliper.'),
          icon: const Icon(Icons.email),
          label: const Text('Envoyer le profil 2D (DXF)'),
        ),
      ],
    );
  }
}

/// One saved gear: 3D view, characteristics, rename, export, delete.
class GearDetailPage extends StatefulWidget {
  const GearDetailPage({super.key, required this.gear});

  final SavedGear gear;

  @override
  State<GearDetailPage> createState() => _GearDetailPageState();
}

class _GearDetailPageState extends State<GearDetailPage> {
  late final TextEditingController _name =
      TextEditingController(text: widget.gear.name);
  late final GearMesh _mesh = buildGearMesh(widget.gear.spec, steps: 5);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    FocusScope.of(context).unfocus();
    await GearStore.rename(widget.gear.id, _name.text);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Nom enregistre.')));
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer ce pignon ?'),
        content: Text('« ${widget.gear.name} » sera retire de Mes pignons.'),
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
    await GearStore.delete(widget.gear.id);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.gear;
    return Scaffold(
      appBar: AppBar(
        title: Text(g.name, overflow: TextOverflow.ellipsis),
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
            GearViewer(mesh: _mesh),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 12),
              child: Text('Glissez pour tourner, pincez pour zoomer.',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
            GearSpecTable(spec: g.spec),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: 'Nom du pignon',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                    tooltip: 'Enregistrer le nom',
                    icon: const Icon(Icons.check),
                    onPressed: _saveName),
              ),
              onSubmitted: (_) => _saveName(),
            ),
            const SizedBox(height: 16),
            GearExportButtons(spec: g.spec, name: _name.text),
          ],
        ),
      ),
    );
  }
}
