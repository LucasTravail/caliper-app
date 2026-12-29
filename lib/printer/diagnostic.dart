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
  PrinterDiagnostic({required this.client, FtpsUploader? uploader})
      : _uploader = uploader ?? FtpsUploader();

  final PrinterClient client;
  final FtpsUploader _uploader;

  /// The names tried for the test file: at the top of the card, in the "cache" folder, and as a text file.
  static const _testNames = [
    'linea_test.3mf',
    'cache/linea_test.3mf',
    'linea_test.txt'
  ];

  /// Runs every check, calling [onUpdate] with the steps done so far (the last one running has `ok == null` and "..." as detail).
  Future<List<DiagStep>> run(BambuPrinter p, String code,
      void Function(List<DiagStep>) onUpdate) async {
    final steps = <DiagStep>[];
    void add(DiagStep s) {
      steps.add(s);
      if (kDebugMode)
        debugPrint(
            '[diag] ${s.ok == null ? 'INFO' : (s.ok! ? 'OK  ' : 'FAIL')} ${s.title}: ${s.detail.replaceAll('\n', ' | ')}');
      onUpdate(List.of(steps));
    }

    void running(String title) =>
        onUpdate([...steps, DiagStep(title, null, '...')]);

    // 1. the link
    running('Connexion a l\'imprimante');
    final t0 = DateTime.now();
    if (!client.connected) await client.connect(p, code);
    if (!client.connected) {
      add(DiagStep(
          'Connexion a l\'imprimante', false, client.error ?? 'Echec.'));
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
            'Carte SD / cle USB : ${s.sdCard == null ? 'non indiquee' : (s.sdCard! ? 'presente' : 'ABSENTE')}\n'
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

    // no card: no file can be sent, so the transfer and the listing are not even tried
    final noCard = client.status.sdCard == false;
    if (noCard) {
      add(const DiagStep('Stockage (SD ou USB)', false,
          'L\'imprimante annonce n\'avoir ni carte SD ni cle USB : elle refuse les fichiers envoyes par le reseau. Inserez une carte microSD ou une cle USB, puis relancez.'));
    }

    // 4. the transfer: where can a file be written? (the printer may only take some names, or only some folders)
    if (!noCard) running('Transfert d\'un petit fichier (FTPS)');
    final payload = Uint8List.fromList(
        utf8.encode('Linea Measure - test de transfert\n' * 40));
    final landed = <String>[];
    final tries = <String>[];
    final t1 = DateTime.now();
    for (final name in noCard ? const <String>[] : _testNames) {
      try {
        await _uploader.upload(
            host: p.ip.trim(),
            password: code,
            remoteName: name,
            bytes: payload);
        landed.add(name);
        tries.add('OK     $name');
      } on PrinterException catch (e) {
        tries.add('REFUSE $name : ${e.message}');
      } catch (e) {
        tries.add('ERREUR $name : $e');
      }
    }
    if (!noCard) {
      add(DiagStep('Transfert d\'un petit fichier (FTPS)', landed.isNotEmpty,
          '${tries.join('\n')}\n${DateTime.now().difference(t1).inMilliseconds} ms'));
    }

    // 5. the SD card
    if (!noCard) {
      running('Stockage (SD ou USB)');
      try {
        final root = await _uploader.list(host: p.ip.trim(), password: code);
        var cache = <String>[];
        try {
          cache = await _uploader.list(
              host: p.ip.trim(), password: code, path: 'cache');
        } catch (_) {}
        String name(String l) => l.trim().split(RegExp(r'\s+')).last;
        final seen = [
          ...root.map(name),
          ...cache.map((l) => 'cache/${name(l)}')
        ];
        final ours = [...root, ...cache]
            .where((l) => l.contains('linea_'))
            .map((l) => l.trim())
            .toList();
        add(DiagStep(
            'Stockage (SD ou USB)',
            landed.isEmpty ? null : landed.any((n) => seen.contains(n)),
            'Racine : ${root.length} elements, dossier cache : ${cache.length}\n'
                '${landed.isEmpty ? '' : (landed.any((n) => seen.contains(n)) ? 'Le fichier de test y est.\n' : 'Le fichier de test n\'est PAS dans la liste.\n')}'
                '${ours.isEmpty ? 'Aucun fichier Linea.' : 'Fichiers Linea :\n${ours.take(10).join('\n')}'}\n'
                'Contenu : ${seen.take(30).join(', ')}'));
      } on PrinterException catch (e) {
        add(DiagStep('Stockage (SD ou USB)', false, e.message));
      } catch (e) {
        add(DiagStep('Stockage (SD ou USB)', false, '$e'));
      }
    }

    // 6. clean up
    if (landed.isNotEmpty) {
      var gone = 0;
      for (final n in landed) {
        try {
          if (await _uploader.delete(
              host: p.ip.trim(), password: code, remoteName: n)) gone++;
        } catch (_) {}
      }
      add(DiagStep(
          'Nettoyage',
          gone == landed.length,
          gone == landed.length
              ? 'Fichiers de test supprimes.'
              : '$gone fichier(s) sur ${landed.length} supprime(s).'));
    }
    // 7. does it answer a command? Asking for its versions changes nothing on the printer (a start request for a file that does not
    // exist, tried before, left the printer in an error state)
    running('Reponse a une commande');
    final info = await client.queryVersion(wait: const Duration(seconds: 6));
    if (info == null) {
      add(const DiagStep('Reponse a une commande', false,
          'Aucune reponse : l\'imprimante ignore les commandes. Le mode developpeur est-il bien active (en plus du mode LAN) ?'));
    } else {
      final hint = developerModeHint('${info['reason']}');
      if (hint != null ||
          '${info['result']}'.toLowerCase().startsWith('fail')) {
        add(DiagStep(
            'Reponse a une commande',
            false,
            hint ??
                'L\'imprimante refuse la commande : ${info['reason'] ?? info['result']}.'));
      } else {
        final mods = client.moduleVersions;
        add(DiagStep('Reponse a une commande', true,
            'L\'imprimante accepte les commandes.${mods.isEmpty ? '' : '\nVersions : ${mods.take(6).join(', ')}'}'));
      }
    }
    final err = client.status.printError;
    if (err != null && err != 0) {
      add(DiagStep('Erreur de l\'imprimante', false,
          'Code 0x${err.toRadixString(16).toUpperCase()}. Elle refuse de demarrer tant que l\'erreur n\'est pas validee sur son ecran (ou effacee depuis la page Imprimer).'));
    }
    if (client.exchanges.isNotEmpty) {
      add(DiagStep('Echanges', null, client.exchanges.join('\n')));
    }
    return steps;
  }

  /// The steps as one text, to copy and send.
  static String asText(List<DiagStep> steps) => [
        for (final s in steps)
          '${s.ok == null ? '[i]' : (s.ok! ? '[OK]' : '[ECHEC]')} ${s.title}\n${s.detail}',
      ].join('\n\n');
}
