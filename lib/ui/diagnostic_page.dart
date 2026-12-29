import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../printer/bambu.dart';
import '../printer/bambu_print.dart';
import '../printer/diagnostic.dart';
import '../printer/printer_client.dart';

/// Tries the whole chain to the printer and shows what each step saw, without printing anything. The report can be copied.
class PrinterDiagnosticPage extends StatefulWidget {
  const PrinterDiagnosticPage(
      {super.key, required this.printer, this.uploader});

  final PrinterClient printer;

  /// For the tests: a transfer pointed at a fake server.
  final FtpsUploader? uploader;

  @override
  State<PrinterDiagnosticPage> createState() => _PrinterDiagnosticPageState();
}

class _PrinterDiagnosticPageState extends State<PrinterDiagnosticPage> {
  List<DiagStep> _steps = const [];
  bool _running = false;
  bool _done = false;
  String? _problem;

  Future<void> _run() async {
    final p = widget.printer.printer ?? await PrinterStore.load();
    final code = await PrinterStore.code();
    if (p == null || code == null) {
      setState(() => _problem =
          'Aucune imprimante enregistree : connectez-la d\'abord dans « Mon compte ».');
      return;
    }
    setState(() {
      _running = true;
      _done = false;
      _problem = null;
      _steps = const [];
    });
    try {
      final r = await PrinterDiagnostic(
              client: widget.printer, uploader: widget.uploader)
          .run(p, code, (s) {
        if (mounted) setState(() => _steps = s);
      });
      if (mounted) setState(() => _steps = r);
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _done = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Diagnostic de l\'imprimante')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
              'Teste la connexion, ce que l\'imprimante annonce, l\'AMS, un petit transfert de fichier et la carte SD. Rien n\'est imprime.'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _running ? null : _run,
            icon: _running
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.health_and_safety),
            label: Text(_running
                ? 'Diagnostic en cours...'
                : (_done ? 'Relancer' : 'Lancer le diagnostic')),
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_problem!, style: TextStyle(color: c.error)),
            ),
          const SizedBox(height: 8),
          for (final s in _steps)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        s.ok == null && s.detail == '...'
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : Icon(
                                s.ok == null
                                    ? Icons.info_outline
                                    : (s.ok!
                                        ? Icons.check_circle
                                        : Icons.error),
                                color: s.ok == null
                                    ? c.outline
                                    : (s.ok!
                                        ? const Color(0xFF3DDC84)
                                        : c.error),
                                size: 22),
                        const SizedBox(width: 10),
                        Expanded(child: Text(s.title, style: text.titleSmall)),
                      ]),
                      if (s.detail != '...')
                        Padding(
                          padding: const EdgeInsets.only(top: 6, left: 32),
                          child:
                              SelectableText(s.detail, style: text.bodySmall),
                        ),
                    ]),
              ),
            ),
          if (_done && _steps.isNotEmpty) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(
                    ClipboardData(text: PrinterDiagnostic.asText(_steps)));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Rapport copie.')));
                }
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copier le rapport'),
            ),
          ],
        ],
      ),
    );
  }
}
