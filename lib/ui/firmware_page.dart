import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import '../ble/firmware_source.dart';
import '../ble/ota.dart';
import 'connection_chip.dart';

/// Updating the caliper's firmware from the phone, over Bluetooth: pick the .bin file of the application, check it, send it.
/// The caliper checks it again and restarts on it; if anything goes wrong it keeps its current firmware.
class FirmwarePage extends StatefulWidget {
  const FirmwarePage({super.key, required this.client});

  final CaliperClient client;

  @override
  State<FirmwarePage> createState() => _FirmwarePageState();
}

enum _Phase { choose, sending, done, failed }

class _FirmwarePageState extends State<FirmwarePage> {
  _Phase _phase = _Phase.choose;
  String? _fileName;
  Uint8List? _image;
  String? _problem; // why the chosen file cannot be used
  OtaProgress? _progress;
  String? _error;
  FirmwareUpdater? _updater;
  final Stopwatch _clock = Stopwatch();

  CaliperClient get _client => widget.client;

  bool _fetching = false;
  String? _fetchError;
  String?
      _origin; // where the chosen image comes from ("release v1.2.0"), null for a file picked by hand

  /// The latest firmware from GitHub, whatever the version now installed (the same one can be installed again).
  Future<void> _fetchLatest() async {
    setState(() {
      _fetching = true;
      _fetchError = null;
    });
    try {
      final f = await FirmwareSource().fetchLatest();
      if (!mounted) return;
      setState(() {
        _fileName = f.name;
        _image = f.bytes;
        _origin = f.label;
        _problem = checkImage(f.bytes);
      });
    } on FirmwareDownloadException catch (e) {
      if (mounted) setState(() => _fetchError = e.message);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _pick() async {
    final f =
        await FilePicker.pickFile(dialogTitle: 'Firmware du Caliper (.bin)');
    if (f == null || !mounted) return;
    Uint8List? bytes;
    try {
      bytes = await f.xFile.readAsBytes();
    } catch (_) {
      bytes = null;
    }
    if (!mounted) return;
    setState(() {
      _fileName = f.name;
      _image = bytes;
      _origin = null;
      _problem = bytes == null ? 'Fichier illisible.' : checkImage(bytes);
    });
  }

  /// Why an update should not start now, or null.
  String? get _blocker {
    final m = _client.last;
    if (!_client.isLive) return 'Connectez d\'abord le Caliper.';
    if (!_client.canUpdateFirmware) {
      return 'Le firmware actuel du Caliper ne sait pas encore se mettre a jour par Bluetooth. '
          'Installez-le une fois par cable USB : voir docs/MESSAGE_POUR_FIRMWARE_OTA.md.';
    }
    if (m != null && !m.charging && m.battery < 30) {
      return 'Batterie a ${m.battery} % : branchez le Caliper ou chargez-le (30 % minimum).';
    }
    return null;
  }

  Future<void> _start() async {
    final image = _image;
    if (image == null || _problem != null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Mettre a jour le Caliper ?'),
        content: const Text(
            'Ne coupez pas le Caliper et gardez le telephone a cote, ecran allume, pendant toute la mise a jour. '
            'Le Caliper redemarrera seul a la fin.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Mettre a jour')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _phase = _Phase.sending;
      _error = null;
      _progress = OtaProgress(0, image.length, 'Preparation');
    });
    _clock
      ..reset()
      ..start();
    try {
      final link = await _client.openUpdateLink();
      if (link == null) throw OtaException('Pas de canal de mise a jour.');
      final up = _updater = FirmwareUpdater(link);
      await up.run(image, (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (!mounted) return;
      setState(() => _phase = _Phase.done);
      // the caliper restarts: the link drops by itself, forget it cleanly
      await Future<void>.delayed(const Duration(seconds: 2));
      await _client.disconnect();
    } on OtaException catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = 'Echec de la mise a jour : $e';
        });
      }
    } finally {
      _clock.stop();
      _updater = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: _phase != _Phase.sending,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Mise a jour'),
          actions: [ConnectionChip(client: _client)],
        ),
        body: ListenableBuilder(
          listenable: _client,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: switch (_phase) {
              _Phase.choose => _choose(context, text),
              _Phase.sending => _sending(context, text),
              _Phase.done => [
                  const Icon(Icons.check_circle,
                      size: 72, color: Color(0xFF4CAF50)),
                  const SizedBox(height: 12),
                  Text('Mise a jour envoyee',
                      style: text.titleLarge, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  const Text(
                      'Le Caliper redemarre. Reconnectez-le dans quelques secondes pour verifier la version.',
                      textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Termine')),
                ],
              _Phase.failed => [
                  Icon(Icons.error_outline,
                      size: 72, color: Theme.of(context).colorScheme.error),
                  const SizedBox(height: 12),
                  Text('Mise a jour echouee',
                      style: text.titleLarge, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text(_error ?? '', textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  const Text(
                      'Le Caliper garde son firmware actuel. Vous pouvez reessayer.',
                      textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  FilledButton(
                      onPressed: () => setState(() => _phase = _Phase.choose),
                      child: const Text('Reessayer')),
                ],
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _choose(BuildContext context, TextTheme text) {
    final info = _client.info;
    final blocker = _blocker;
    final image = _image;
    return [
      Card(
        child: ListTile(
          leading: const Icon(Icons.memory),
          title: Text(info?.name ?? 'Caliper non connecte'),
          subtitle: Text('Version actuelle : ${info?.firmware ?? 'inconnue'}'),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton.tonalIcon(
        onPressed: _fetching ? null : _fetchLatest,
        icon: _fetching
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.cloud_download_outlined),
        label: Text(_fetching
            ? 'Telechargement...'
            : 'Telecharger la derniere version (GitHub)'),
      ),
      if (_fetchError != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_fetchError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: _pick,
        icon: const Icon(Icons.folder_open),
        label: Text(_fileName == null
            ? 'Choisir le fichier firmware (.bin)'
            : 'Changer de fichier'),
      ),
      if (_fileName != null) ...[
        const SizedBox(height: 8),
        Text(_origin == null ? _fileName! : '${_fileName!}  ($_origin)',
            style: text.titleSmall),
        if (_origin != null)
          Text('On peut l\'installer meme si le Caliper a deja cette version.',
              style: text.bodySmall),
        if (image != null)
          Text(
              '${(image.length / 1024).toStringAsFixed(0)} Ko   -   controle ${crc32(image).toRadixString(16).padLeft(8, '0').toUpperCase()}',
              style: text.bodySmall),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(_problem!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
      ],
      if (blocker != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(blocker, style: text.bodyMedium),
        ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: (image != null && _problem == null && blocker == null)
            ? _start
            : null,
        child: const Text('Mettre a jour le Caliper'),
      ),
    ];
  }

  List<Widget> _sending(BuildContext context, TextTheme text) {
    final p = _progress;
    final s = _clock.elapsed.inSeconds;
    final speed = (p != null && s > 0) ? p.sent / 1024 / s : 0.0;
    return [
      const SizedBox(height: 24),
      Text(p?.phase ?? '', style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 16),
      LinearProgressIndicator(value: p?.fraction, minHeight: 10),
      const SizedBox(height: 8),
      Text(
        p == null
            ? ''
            : '${(p.fraction * 100).toStringAsFixed(0)} %   -   ${speed.toStringAsFixed(1)} Ko/s',
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 16),
      const Text('Ne fermez pas l\'application et ne coupez pas le Caliper.',
          textAlign: TextAlign.center),
      const SizedBox(height: 24),
      OutlinedButton(
        onPressed: () => _updater?.cancel(),
        child: const Text('Annuler'),
      ),
    ];
  }
}
