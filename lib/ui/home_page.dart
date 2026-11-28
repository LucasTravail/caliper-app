import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';

/// First screen: connect to the Caliper, show the live measurement, zero / unit / beep.
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.client});

  final CaliperClient client;

  String _status(CaliperClient c) {
    switch (c.state) {
      case LinkState.idle:
        return c.error ?? 'Non connecte';
      case LinkState.scanning:
        return 'Recherche du Caliper...';
      case LinkState.connecting:
        return 'Connexion...';
      case LinkState.connected:
        return 'Connecte';
      case LinkState.demo:
        return 'Mode demo (faux Caliper)';
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) {
        final m = client.last;
        final busy = client.state == LinkState.scanning || client.state == LinkState.connecting;
        return Scaffold(
          appBar: AppBar(title: const Text('Caliper')),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_status(client), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
                  const Spacer(),
                  Text(
                    m == null ? '--.--' : m.text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 88, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  Text(
                    m == null ? '' : m.unit,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    m == null ? '' : 'Batterie ${m.battery} %${m.charging ? '  (en charge)' : ''}',
                    textAlign: TextAlign.center,
                  ),
                  const Spacer(),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      FilledButton.tonal(onPressed: client.isLive ? client.zero : null, child: const Text('Zero')),
                      FilledButton.tonal(onPressed: client.isLive ? client.toggleUnit : null, child: const Text('mm / pouces')),
                      FilledButton.tonal(onPressed: client.state == LinkState.connected ? client.beep : null, child: const Text('Bip')),
                    ],
                  ),
                  const SizedBox(height: 24),
                  if (client.isLive)
                    OutlinedButton(onPressed: client.disconnect, child: const Text('Deconnecter'))
                  else ...[
                    FilledButton(
                      onPressed: busy ? null : client.connect,
                      child: Text(busy ? 'Patientez...' : 'Connecter le Caliper'),
                    ),
                    TextButton(onPressed: busy ? null : client.startDemo, child: const Text('Essayer sans Caliper (demo)')),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
