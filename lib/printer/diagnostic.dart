import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import 'bambu.dart';
import 'bambu_print.dart';
import 'printer_client.dart';

/// One check of the diagnostic: what was tried, whether it worked (null = just information), and what was seen.
class DiagStep {
  const DiagStep(this.title, this.ok, this.detail);
  final String title;
  final bool? ok;
  final String detail;
}

/// Tries the whole chain to the printer without printing anything: the connection, what the printer reports, the AMS, the
/// transfer of a small file, the content of the SD card, and whether the printer answers a command.
class PrinterDiagnostic {
  PrinterDiagnostic({required this.client, FtpsUploader? uploader}) : _uploader = uploader ?? FtpsUploader();

  final PrinterClient client;
  final FtpsUploader _uploader;

  static const _testFile = 'linea_test.txt';

  /// Runs every check, calling [onUpdate] with the steps done so far (the last one running has `ok == null` and "..." as detail).
  Future<List<DiagStep>> run(BambuPrinter p, String code, void Function(List<DiagStep>) onUpdate) async {
    final steps = <DiagStep>[];
    void add(DiagStep s) {
      steps.add(s);
      if (kDebugMode) debugPrint('[diag] ${s.ok == null ? 'INFO' : (s.ok! ? 'OK  ' : 'FAIL')} ${s.title}: ${s.detail.replaceAll('\n', ' | ')}');
      onUpdate(List.of(steps));
    }

    void running(String title) => onUpdate([...steps, DiagStep(title, null, '...')]);

    // 1. the link
    running('Connexion a l\'imprimante');
    final t0 = DateTime.now();
    if (!client.connected) await client.connect(p, code);
    if (!client.connected) {
      add(DiagStep('Connexion a l\'imprimante', false, client.error ?? 'Echec.'));
      return steps;
    }
    add(DiagStep('Connexion a l\'imprimante', true,
        '${p.model.label} sur ${p.ip}, ${DateTime.now().difference(t0).inMilliseconds} ms'));

    // 2. what it says
    final s = client.status;
    final keys = client.reportKeys.toList()..sort();
    add(DiagStep(
        'Rapport de l\'imprimante',
        s.state != null,
        'Etat : ${s.stateText}${s.state != null ? ' (${s.state})' : ''}\n'
        'Buse ${s.nozzle?.toStringAsFixed(0) ?? '?'} °C, plateau ${s.bed?.toStringAsFixed(0) ?? '?'} °C, Wi-Fi ${s.wifi ?? '?'}\n'
        '${s.printError != null && s.printError != 0 ? 'Erreur imprimante : 0x${s.printError!.toRadixString(16)}\n' : ''}'
        '${keys.length} champs recus : ${keys.take(40).join(', ')}${keys.length > 40 ? '...' : ''}'));

    // 3. the AMS
    final loaded = s.loaded;
    add(DiagStep(
        'AMS',
        loaded.isNotEmpty ? true : null,
        loaded.isEmpty
            ? 'Aucun filament lu (pas d\'AMS, ou format du rapport inconnu). Emplacements vus : ${s.trays.length}.'
            : [
                for (final t in loaded)
                  '${t.where} : ${t.type}${t.brand.isNotEmpty ? ' ${t.brand}' : ''}'
                      '${t.colorHex.isNotEmpty ? ' #${t.colorHex}' : ''}'
                      '${t.remain != null ? ', reste ${t.remain} %' : ''}'
              ].join('\n') +
                '\nEmplacement en cours : ${s.trayNow ?? '?'}'));

    // 4. the transfer
    running('Transfert d\'un petit fichier (FTPS)');
    final payload = Uint8List.fromList(utf8.encode('Linea Measure - test de transfert\n' * 40));
    var uploaded = false;
    final t1 = DateTime.now();
    try {
      await _uploader.upload(host: p.ip.trim(), password: code, remoteName: _testFile, bytes: payload);
      uploaded = true;
      add(DiagStep('Transfert d\'un petit fichier (FTPS)', true,
          '${payload.length} octets envoyes en ${DateTime.now().difference(t1).inMilliseconds} ms'));
    } on PrinterException catch (e) {
      add(DiagStep('Transfert d\'un petit fichier (FTPS)', false, e.message));
    } catch (e) {
      add(DiagStep('Transfert d\'un petit fichier (FTPS)', false, '$e'));
    }

    // 5. the SD card
    running('Carte SD');
    try {
      final lines = await _uploader.list(host: p.ip.trim(), password: code);
      final names = [for (final l in lines) l.trim()];
      final ours = names.where((l) => l.contains('linea_')).toList();
      add(DiagStep(
          'Carte SD',
          uploaded ? names.any((l) => l.contains(_testFile)) : null,
          '${lines.length} elements a la racine'
          '${uploaded ? (names.any((l) => l.contains(_testFile)) ? ' - le fichier de test y est' : ' - le fichier de test n\'y est PAS') : ''}\n'
          '${ours.isEmpty ? 'Aucun fichier Linea.' : 'Fichiers Linea :\n${ours.take(10).join('\n')}'}\n'
          'Contenu : ${names.take(25).map((l) => l.split(RegExp(r'\s+')).last).join(', ')}'));
    } on PrinterException catch (e) {
      add(DiagStep('Carte SD', false, e.message));
    } catch (e) {
      add(DiagStep('Carte SD', false, '$e'));
    }

    // 6. clean up
    if (uploaded) {
      try {
        final gone = await _uploader.delete(host: p.ip.trim(), password: code, remoteName: _testFile);
        add(DiagStep('Nettoyage', gone, gone ? 'Fichier de test supprime.' : 'Le fichier de test n\'a pas pu etre supprime.'));
      } catch (e) {
        add(DiagStep('Nettoyage', false, '$e'));
      }
    }

    // 7. does it answer a command: a start request for a file that does not exist, which cannot print anything
    if (client.status.printing) {
      add(const DiagStep('Reponse a une commande', null, 'Impression en cours : ce test est saute.'));
    } else {
      running('Reponse a une commande');
      final cmd = projectFileCommand(
          fileName: 'linea_inexistant.gcode.3mf', title: 'diagnostic', model: p.model);
      final outcome = await client.sendStart(cmd, wait: const Duration(seconds: 8));
      switch (outcome) {
        case StartOutcome.refused:
          add(DiagStep('Reponse a une commande', true,
              'L\'imprimante repond aux commandes (refus normal, le fichier n\'existe pas) : « ${client.lastRefusal ?? ''} ».'));
        case StartOutcome.started:
          add(const DiagStep('Reponse a une commande', true, 'L\'imprimante a reagi a la commande.'));
        case StartOutcome.silent:
          add(const DiagStep('Reponse a une commande', false,
              'Aucune reponse : l\'imprimante ignore les commandes. Le mode developpeur est-il bien active (en plus du mode LAN) ?'));
      }
      if (client.exchanges.isNotEmpty) {
        add(DiagStep('Echanges', null, client.exchanges.join('\n')));
      }
    }
    return steps;
  }

  /// The steps as one text, to copy and send.
  static String asText(List<DiagStep> steps) => [
        for (final s in steps) '${s.ok == null ? '[i]' : (s.ok! ? '[OK]' : '[ECHEC]')} ${s.title}\n${s.detail}',
      ].join('\n\n');
}
