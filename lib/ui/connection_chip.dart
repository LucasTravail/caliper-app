import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import 'firmware_page.dart';

Color _stateColor(LinkState s) {
  switch (s) {
    case LinkState.connected:
      return const Color(0xFF4CAF50);
    case LinkState.demo:
      return const Color(0xFF64B5F6);
    case LinkState.scanning:
    case LinkState.connecting:
    case LinkState.choosing:
      return const Color(0xFFFFB74D);
    case LinkState.idle:
      return const Color(0xFFE57373);
  }
}

String _stateText(CaliperClient c) {
  switch (c.state) {
    case LinkState.connected:
      return 'Connecte';
    case LinkState.demo:
      return 'Mode demo (faux Caliper)';
    case LinkState.scanning:
      return 'Recherche du Caliper...';
    case LinkState.connecting:
      return 'Connexion...';
    case LinkState.choosing:
      return 'Plusieurs Caliper trouves : choisissez';
    case LinkState.idle:
      return c.error ?? 'Non connecte';
  }
}

/// A short form of the caliper's name for the top bar: "Linea Mesure 150" -> "LM 150" (initials of the words, numbers kept).
/// A single word stays as it is.
String shortName(String name) {
  final words =
      name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.length < 2) return name.trim().isEmpty ? 'Caliper' : name.trim();
  final initials = StringBuffer();
  final numbers = <String>[];
  for (final w in words) {
    if (RegExp(r'^\d').hasMatch(w)) {
      numbers.add(w);
    } else {
      initials.write(w[0].toUpperCase());
    }
  }
  final i = initials.toString();
  if (i.isEmpty) return words.join(' ');
  return numbers.isEmpty ? i : '$i ${numbers.join(' ')}';
}

/// Small pill for the top-right corner of every screen: a coloured dot (green connected, orange searching, red not
/// connected, blue demo), the caliper's name and its battery. A tap opens the details sheet.
class ConnectionChip extends StatelessWidget {
  const ConnectionChip({super.key, required this.client});

  final CaliperClient client;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) {
        final s = client.state;
        final busy = s == LinkState.scanning || s == LinkState.connecting;
        final label = switch (s) {
          LinkState.connected => shortName(client.info?.name ?? 'Caliper'),
          LinkState.demo => 'Demo',
          LinkState.scanning => 'Recherche...',
          LinkState.connecting => 'Connexion...',
          LinkState.choosing => 'Choisir',
          LinkState.idle => 'Non connecte',
        };
        if (s == LinkState.idle) {
          // not connected: a real button, to be pressed to connect (a long press opens the details, with the firmware update)
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onLongPress: () => showCaliperSheet(context, client),
              child: FilledButton.icon(
                onPressed: client.connect,
                style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12)),
                icon: const Icon(Icons.bluetooth, size: 18),
                label: const Text('Connecter',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: GestureDetector(
            onLongPress: () => showCaliperSheet(context, client),
            child: ActionChip(
              visualDensity: VisualDensity.compact,
              // not connected: a tap connects at once; otherwise (connected, several found, demo) it opens the details, with the
              // firmware update. A long press always opens the details.
              onPressed: s == LinkState.idle
                  ? client.connect
                  : () => showCaliperSheet(context, client),
              avatar: busy
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.circle, size: 12, color: _stateColor(s)),
              label: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  // the battery and the rest are in the sheet that opens on a tap
                  label,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Bottom sheet with what the caliper says about itself, and the connect / disconnect buttons.
Future<void> showCaliperSheet(BuildContext context, CaliperClient client) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _CaliperSheet(client: client),
  );
}

class _CaliperSheet extends StatelessWidget {
  const _CaliperSheet({required this.client});

  final CaliperClient client;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) {
        final s = client.state;
        final info = client.info;
        final m = client.last;
        final busy = s == LinkState.scanning || s == LinkState.connecting;
        final text = Theme.of(context).textTheme;
        Widget row(String k, String? v, {String missing = 'non communique'}) =>
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                      width: 150,
                      child: Text(k,
                          style: text.bodyMedium?.copyWith(
                              color: Theme.of(context).colorScheme.outline))),
                  Expanded(
                    child: Text(v ?? missing,
                        style: v == null
                            ? text.bodyMedium?.copyWith(
                                color: Theme.of(context).colorScheme.outline)
                            : text.bodyMedium),
                  ),
                ],
              ),
            );

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(Icons.circle, size: 16, color: _stateColor(s)),
                    const SizedBox(width: 8),
                    Expanded(
                        child:
                            Text(_stateText(client), style: text.titleMedium)),
                  ],
                ),
                const SizedBox(height: 12),
                if (s == LinkState.choosing)
                  for (final c in client.candidates)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.straighten),
                      title: Text(c.name),
                      subtitle: Text(
                          'Signal ${c.rssi} dBm (plus proche = plus grand)'),
                      onTap: () => client.connectTo(c),
                    ),
                if (s == LinkState.connected) ...[
                  row('Nom Bluetooth', info?.name),
                  row('Fabricant', info?.manufacturer),
                  row('Modele', info?.model),
                  row('Version firmware', info?.firmware),
                  row('Revision materiel', info?.hardware),
                  row(
                      'Batterie',
                      m == null
                          ? null
                          : '${m.battery} %${m.charging ? '  (en charge)' : ''}'),
                  row('Affichage',
                      m == null ? null : (m.inch ? 'pouces' : 'millimetres')),
                  row('Capture au bouton',
                      client.guided ? 'oui' : 'non (firmware a mettre a jour)'),
                  if (info?.firmware == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Le nom, le modele et la version viennent du firmware (service Bluetooth standard Device Information). '
                        'Ils ne sont pas encore envoyes : voir docs/MESSAGE_POUR_FIRMWARE.md.',
                        style: text.bodySmall,
                      ),
                    ),
                ],
                if (s == LinkState.demo) ...[
                  row('Nom', 'Caliper de demonstration'),
                  row('Batterie', m == null ? null : '${m.battery} %'),
                ],
                if (s == LinkState.idle && client.error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(client.error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ),
                const SizedBox(height: 12),
                if (client.isLive)
                  OutlinedButton(
                    onPressed: () async {
                      await client.disconnect();
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Deconnecter'),
                  )
                else ...[
                  FilledButton.icon(
                    onPressed: busy ? null : client.connect,
                    icon: const Icon(Icons.bluetooth_searching),
                    label: Text(busy ? 'Patientez...' : 'Connecter le Caliper'),
                  ),
                ],
                const SizedBox(height: 4),
                OutlinedButton.icon(
                  onPressed: client.state == LinkState.connected
                      ? () {
                          Navigator.pop(context);
                          Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) => FirmwarePage(client: client)));
                        }
                      : null,
                  icon: const Icon(Icons.system_update),
                  label: const Text('Mettre a jour le firmware'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
