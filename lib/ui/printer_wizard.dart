import 'package:flutter/material.dart';

import '../printer/bambu.dart';
import '../printer/printer_client.dart';
import 'printer_art.dart';
import 'tool_icons.dart';

/// Connecting a Bambu Lab printer, step by step: model, same Wi-Fi, LAN mode, developer mode, the three details to copy from
/// the printer's screen, then the test. Nothing goes through a Bambu account: the phone talks to the printer directly.
class PrinterWizard extends StatefulWidget {
  const PrinterWizard({super.key, required this.printer, this.initial});

  final PrinterClient printer;

  /// A printer already set up, to correct its details.
  final BambuPrinter? initial;

  @override
  State<PrinterWizard> createState() => _PrinterWizardState();
}

class _PrinterWizardState extends State<PrinterWizard> {
  static const _steps = 6;
  int _step = 0;
  late BambuModel _model = widget.initial?.model ?? bambuModels.first;
  late final _ip = TextEditingController(text: widget.initial?.ip ?? '');
  final _code = TextEditingController();
  late final _serial =
      TextEditingController(text: widget.initial?.serial ?? '');
  bool _showCode = false;
  bool _testing = false;

  PrinterClient get _client => widget.printer;

  @override
  void dispose() {
    _ip.dispose();
    _code.dispose();
    _serial.dispose();
    super.dispose();
  }

  bool get _detailsOk =>
      validIp(_ip.text) &&
      validAccessCode(_code.text) &&
      validSerial(_serial.text);

  Future<void> _test() async {
    final p = BambuPrinter(
        modelId: _model.id,
        ip: _ip.text.trim(),
        serial: _serial.text.trim().toUpperCase());
    setState(() {
      _step = 5;
      _testing = true;
    });
    await _client.connect(p, _code.text.trim());
    if (_client.connected) await PrinterStore.save(p, _code.text.trim());
    if (mounted) setState(() => _testing = false);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final last = _step == _steps - 1;
    return PopScope(
      canPop: !_testing,
      child: Scaffold(
        appBar: AppBar(title: const Text('Connecter mon imprimante')),
        body: SafeArea(
          child: Column(
            children: [
              LinearProgressIndicator(value: (_step + 1) / _steps),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Etape ${_step + 1} sur $_steps',
                      style: text.labelMedium),
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: _client,
                  builder: (context, _) => ListView(
                    padding: const EdgeInsets.all(16),
                    children: switch (_step) {
                      0 => _modelStep(context),
                      1 => _wifiStep(context),
                      2 => _lanStep(context),
                      3 => _devStep(context),
                      4 => _detailsStep(context),
                      _ => _testStep(context),
                    },
                  ),
                ),
              ),
              if (!last)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(children: [
                    if (_step > 0)
                      OutlinedButton(
                          onPressed: () => setState(() => _step--),
                          child: const Text('Retour')),
                    const Spacer(),
                    FilledButton(
                      onPressed: _step == 4
                          ? (_detailsOk ? _test : null)
                          : () => setState(() => _step++),
                      child: Text(_step == 4 ? 'Connecter' : 'Suivant'),
                    ),
                  ]),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- 1: model ----

  List<Widget> _modelStep(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    return [
      Text('Quelle imprimante ?', style: text.titleLarge),
      const SizedBox(height: 4),
      const Text('Le nom est ecrit sur l\'imprimante et sur son ecran.'),
      const SizedBox(height: 16),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final m in bambuModels)
            ChoiceChip(
              avatar: ToolIcon(ToolKind.printer,
                  size: 18,
                  color:
                      m.id == _model.id ? c.onSecondaryContainer : c.primary),
              label: Text(m.label),
              selected: m.id == _model.id,
              onSelected: (_) => setState(() => _model = m),
            ),
        ],
      ),
    ];
  }

  // ---- 2: same Wi-Fi ----

  List<Widget> _wifiStep(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return [
      Text('Meme Wi-Fi', style: text.titleLarge),
      const SizedBox(height: 12),
      const NetworkArt(),
      const SizedBox(height: 12),
      const Text(
          'Le telephone et l\'imprimante doivent etre connectes au meme reseau Wi-Fi (la meme box). '
          'Aucun compte Bambu Lab n\'est necessaire : le telephone parle directement a l\'imprimante.'),
    ];
  }

  // ---- 3: LAN mode ----

  /// The way to the network settings, as the printer's screen shows it.
  String get _settingsPath => _model.touch
      ? 'Ecran de l\'imprimante : Reglages (roue) > Reseau'
      : 'Ecran de l\'imprimante : Menu > Reglages > WLAN (fleches puis OK)';

  List<Widget> _lanStep(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return [
      Text('Activer le mode LAN', style: text.titleLarge),
      const SizedBox(height: 12),
      ScreenMock(
        title: 'Reseau',
        path: _settingsPath,
        touch: _model.touch,
        highlight: 2,
        rows: const [
          ScreenRow('Wi-Fi', value: 'Connecte'),
          ScreenRow('Adresse IP', value: '192.168.1.42'),
          ScreenRow('Mode LAN uniquement', toggle: true),
          ScreenRow('Mode developpeur', toggle: false),
        ],
      ),
      const SizedBox(height: 12),
      const Text('Touchez « Mode LAN uniquement » pour l\'activer.'),
      const SizedBox(height: 12),
      _note(
          context,
          Icons.info_outline,
          'Tant que ce mode est actif, l\'imprimante n\'est plus reliee au cloud Bambu Lab (pas de Bambu Handy a distance). '
          'Vous pouvez le desactiver quand vous voulez. Les noms peuvent varier un peu selon la version du firmware.'),
    ];
  }

  // ---- 4: developer mode ----

  List<Widget> _devStep(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return [
      Text('Activer le mode developpeur', style: text.titleLarge),
      const SizedBox(height: 12),
      ScreenMock(
        title: 'Reseau',
        path: _settingsPath,
        touch: _model.touch,
        highlight: 3,
        rows: const [
          ScreenRow('Wi-Fi', value: 'Connecte'),
          ScreenRow('Adresse IP', value: '192.168.1.42'),
          ScreenRow('Mode LAN uniquement', toggle: true),
          ScreenRow('Mode developpeur', toggle: true),
        ],
      ),
      const SizedBox(height: 12),
      const Text(
          'Juste en dessous, activez « Mode developpeur » : sans lui, l\'imprimante ignore les ordres venant d\'une application.'),
      const SizedBox(height: 12),
      _note(context, Icons.system_update,
          'Vous ne voyez pas cette ligne ? Mettez d\'abord a jour le firmware de l\'imprimante (Reglages > Mise a jour).'),
    ];
  }

  // ---- 5: the three details ----

  List<Widget> _detailsStep(BuildContext context) {
    final text = Theme.of(context).textTheme;
    InputDecoration deco(String label, String hint, bool ok, bool typed,
            {Widget? suffix}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          suffixIcon: suffix ??
              (typed
                  ? Icon(ok ? Icons.check_circle : Icons.error_outline,
                      color: ok
                          ? const Color(0xFF3DDC84)
                          : Theme.of(context).colorScheme.error)
                  : null),
        );
    return [
      Text('Trois informations a recopier', style: text.titleLarge),
      const SizedBox(height: 4),
      const Text('Elles sont affichees sur l\'ecran de l\'imprimante.'),
      const SizedBox(height: 16),
      TextField(
        controller: _ip,
        keyboardType: TextInputType.number,
        decoration: deco('Adresse IP', '192.168.1.42', validIp(_ip.text),
            _ip.text.isNotEmpty),
        onChanged: (_) => setState(() {}),
      ),
      const _Where('Reglages > Reseau > Adresse IP'),
      const SizedBox(height: 14),
      TextField(
        controller: _code,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: !_showCode,
        decoration: deco('Code d\'acces', '8 caracteres',
            validAccessCode(_code.text), _code.text.isNotEmpty,
            suffix: IconButton(
              tooltip: _showCode ? 'Masquer' : 'Afficher',
              icon: Icon(_showCode ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showCode = !_showCode),
            )),
        onChanged: (_) => setState(() {}),
      ),
      const _Where('Meme ecran que le mode LAN : « Code d\'acces »'),
      const SizedBox(height: 14),
      TextField(
        controller: _serial,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        decoration: deco('Numero de serie', '15 caracteres',
            validSerial(_serial.text), _serial.text.isNotEmpty),
        onChanged: (_) => setState(() {}),
      ),
      const _Where(
          'Reglages > Appareil > Numero de serie, ou etiquette sur l\'imprimante'),
      const SizedBox(height: 12),
      _note(context, Icons.lock_outline,
          'Le code d\'acces est garde dans le stockage securise du telephone et ne quitte jamais votre reseau.'),
    ];
  }

  // ---- 6: the test ----

  List<Widget> _testStep(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    if (_testing || _client.link == PrinterLink.connecting) {
      return [
        const SizedBox(height: 40),
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 20),
        Text('Connexion a l\'imprimante...',
            style: text.titleMedium, textAlign: TextAlign.center),
      ];
    }
    if (_client.connected) {
      final s = _client.status;
      return [
        const SizedBox(height: 12),
        const Icon(Icons.check_circle, size: 72, color: Color(0xFF3DDC84)),
        const SizedBox(height: 12),
        Text('Imprimante connectee',
            style: text.titleLarge, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text('Bambu Lab ${_model.label}', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              _kv('Etat', s.stateText),
              if (s.nozzle != null)
                _kv('Buse', '${s.nozzle!.toStringAsFixed(0)} °C'),
              if (s.bed != null)
                _kv('Plateau', '${s.bed!.toStringAsFixed(0)} °C'),
              if (s.wifi != null) _kv('Signal Wi-Fi', s.wifi!),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Termine')),
      ];
    }
    return [
      const SizedBox(height: 12),
      Icon(Icons.error_outline, size: 72, color: c.error),
      const SizedBox(height: 12),
      Text('Connexion impossible',
          style: text.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(_client.error ?? 'Erreur inconnue.', textAlign: TextAlign.center),
      const SizedBox(height: 20),
      FilledButton(
          onPressed: () => setState(() => _step = 4),
          child: const Text('Corriger les informations')),
      TextButton(onPressed: _test, child: const Text('Reessayer')),
    ];
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(k)),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _note(BuildContext context, IconData icon, String t) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
              child: Text(t, style: Theme.of(context).textTheme.bodySmall)),
        ]),
      );
}

/// The small "where to find it" line under a field.
class _Where extends StatelessWidget {
  const _Where(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4, left: 4),
        child: Row(children: [
          Icon(Icons.route,
              size: 14, color: Theme.of(context).colorScheme.outline),
          const SizedBox(width: 6),
          Expanded(
              child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
        ]),
      );
}
