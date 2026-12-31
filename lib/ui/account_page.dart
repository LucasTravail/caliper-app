import 'package:flutter/material.dart';

import '../ai/ai_versions.dart' show DevMode, aiName;

import '../models/plate_mesh.dart' show buildPlateMesh;
import '../printer/bambu.dart';
import '../printer/slicer.dart' show SlicePart;
import 'diagnostic_page.dart';
import 'print_page.dart';
import '../printer/printer_client.dart';
import 'linea_brand.dart';
import 'premium.dart';
import 'printer_wizard.dart';
import 'tool_icons.dart';

/// "Mon compte": opened from the Linea logo. For now the 3D printer connection and the AI spending.
class AccountPage extends StatelessWidget {
  const AccountPage({super.key, required this.printer});

  final PrinterClient printer;

  Future<void> _wizard(BuildContext context, {BambuPrinter? initial}) =>
      Navigator.of(context).push(MaterialPageRoute<bool>(
          builder: (_) => PrinterWizard(printer: printer, initial: initial)));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Mon compte')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Center(child: LineaLogo(height: 34, model: null)),
          const SizedBox(height: 20),
          Text('Imprimante 3D', style: text.titleMedium),
          const SizedBox(height: 6),
          ListenableBuilder(
            listenable: printer,
            builder: (context, _) => _printerCard(context),
          ),
          const SizedBox(height: 20),
          Text('Intelligence artificielle', style: text.titleMedium),
          const SizedBox(height: 6),
          Card(
            child: ListTile(
              leading: Icon(Icons.auto_awesome, color: c.primary),
              title: const Text('Abonnement et jetons'),
              subtitle: const Text('Votre formule, vos jetons, les recharges'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PremiumPage())),
            ),
          ),
          const SizedBox(height: 20),
          Text('Developpement', style: text.titleMedium),
          const SizedBox(height: 6),
          Card(
            child: ValueListenableBuilder<bool>(
              valueListenable: DevMode.on,
              builder: (context, on, _) => SwitchListTile(
                secondary: Icon(Icons.science_outlined, color: c.primary),
                title: const Text('Mode developpeur'),
                subtitle: const Text(
                    'Refaire un projet avec une autre version de $aiName, l\'IA de CAO, pour comparer.'),
                value: on,
                onChanged: DevMode.set,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _printerCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final p = printer.printer;
    if (p == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            ToolIcon(ToolKind.printer, size: 48, color: c.outline),
            const SizedBox(height: 8),
            Text('Aucune imprimante connectee', style: text.titleSmall),
            const SizedBox(height: 4),
            const Text('Bambu Lab, sur votre Wi-Fi, sans compte.',
                textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _wizard(context),
              icon: const Icon(Icons.add_link),
              label: const Text('Connecter une imprimante Bambu Lab'),
            ),
          ]),
        ),
      );
    }
    final s = printer.status;
    final (color, label) = switch (printer.link) {
      PrinterLink.connected => (const Color(0xFF3DDC84), 'Connectee'),
      PrinterLink.connecting => (const Color(0xFFFFB74D), 'Connexion...'),
      PrinterLink.failed => (c.error, 'Non connectee'),
      PrinterLink.none => (c.outline, 'Deconnectee'),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              ToolIcon(ToolKind.printer, size: 34, color: c.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Bambu Lab ${p.model.label}',
                          style: text.titleMedium),
                      Text(p.ip, style: text.bodySmall),
                    ]),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.circle, size: 10, color: color),
                  const SizedBox(width: 6),
                  Text(label),
                ]),
              ),
            ]),
            if (printer.connected) ...[
              const Divider(height: 24),
              _line('Etat', s.stateText),
              if (s.job != null) _line('Travail', s.job!),
              if (s.nozzle != null)
                _line('Buse',
                    '${s.nozzle!.toStringAsFixed(0)} °C${s.nozzleTarget != null && s.nozzleTarget! > 0 ? '  ->  ${s.nozzleTarget!.toStringAsFixed(0)} °C' : ''}'),
              if (s.bed != null)
                _line('Plateau',
                    '${s.bed!.toStringAsFixed(0)} °C${s.bedTarget != null && s.bedTarget! > 0 ? '  ->  ${s.bedTarget!.toStringAsFixed(0)} °C' : ''}'),
              if (s.printing && s.percent != null) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(value: s.percent! / 100, minHeight: 8),
                const SizedBox(height: 4),
                Text(
                    '${s.percent} %${s.remainingMin != null ? '   -   reste ${s.remainingMin} min' : ''}'
                    '${s.layer != null && s.totalLayers != null ? '   -   couche ${s.layer}/${s.totalLayers}' : ''}',
                    style: text.bodySmall),
              ],
            ],
            if (printer.connected && (s.printing || s.state == 'PAUSE')) ...[
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        s.state == 'PAUSE' ? printer.resume : printer.pause,
                    icon: Icon(
                        s.state == 'PAUSE' ? Icons.play_arrow : Icons.pause),
                    label: Text(s.state == 'PAUSE' ? 'Reprendre' : 'Pause'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: c.error),
                    onPressed: () => _confirmStop(context),
                    icon: const Icon(Icons.stop),
                    label: const Text('Arreter'),
                  ),
                ),
              ]),
            ],
            if (printer.connected && !s.printing && s.state != 'PAUSE') ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => PrintPage(
                    printer: printer,
                    title: 'Cube essai 20 mm',
                    parts: [
                      SlicePart('Cube 20 x 20 x 10',
                          buildPlateMesh(20, 20, 10, []).tris)
                    ],
                  ),
                )),
                icon: const Icon(Icons.view_in_ar),
                label: const Text('Imprimer un cube d\'essai'),
              ),
            ],
            if (printer.link == PrinterLink.failed && printer.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(printer.error!, style: TextStyle(color: c.error)),
              ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              if (printer.link == PrinterLink.connected)
                OutlinedButton(
                    onPressed: printer.disconnect,
                    child: const Text('Deconnecter'))
              else
                FilledButton.tonal(
                  onPressed: printer.link == PrinterLink.connecting
                      ? null
                      : () async {
                          final code = await PrinterStore.code();
                          if (code == null) {
                            if (context.mounted) _wizard(context, initial: p);
                          } else {
                            printer.connect(p, code);
                          }
                        },
                  child: const Text('Reconnecter'),
                ),
              TextButton(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              PrinterDiagnosticPage(printer: printer))),
                  child: const Text('Diagnostic')),
              TextButton(
                  onPressed: () => _wizard(context, initial: p),
                  child: const Text('Modifier')),
              TextButton(
                onPressed: () => _confirmForget(context),
                child: const Text('Oublier'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmStop(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Arreter l\'impression ?'),
        content: const Text(
            'L\'impression en cours sera annulee et ne pourra pas reprendre.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Continuer')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Arreter')),
        ],
      ),
    );
    if (ok == true) printer.stop();
  }

  Future<void> _confirmForget(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Oublier cette imprimante ?'),
        content: const Text(
            'Son adresse et son code d\'acces seront effaces du telephone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Oublier')),
        ],
      ),
    );
    if (ok == true) await printer.forget();
  }

  Widget _line(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(k)),
          Flexible(
              child: Text(v,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis)),
        ]),
      );
}
