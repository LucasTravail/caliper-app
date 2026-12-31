import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_versions.dart' show DevMode;
import '../models/jetons.dart';
import 'ai_model_picker.dart' show usd;
import 'jetons_ui.dart';

/// The gold of the premium parts of the app.
const Color kGold = Color(0xFFE8BC4B);
const Color kGoldDeep = Color(0xFFB98A1E);
const LinearGradient kGoldGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFFF6DC8A), Color(0xFFE8BC4B), Color(0xFFC49320)],
);

/// Small gold label "PREMIUM" (or "VIP", "IA"...) with a star.
class PremiumBadge extends StatelessWidget {
  const PremiumBadge({super.key, this.label = 'PREMIUM', this.compact = false});

  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 8, vertical: compact ? 1 : 2),
      decoration: BoxDecoration(
          gradient: kGoldGradient, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded,
              size: compact ? 11 : 13, color: const Color(0xFF3B2A00)),
          const SizedBox(width: 3),
          Text(label,
              style: TextStyle(
                  fontSize: compact ? 9.5 : 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: const Color(0xFF3B2A00))),
        ],
      ),
    );
  }
}

/// A card for a premium feature: dark with a gold edge and a soft gold glow.
class PremiumCard extends StatelessWidget {
  const PremiumCard({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2210), Color(0xFF15181A)],
        ),
        border: Border.all(color: kGold.withValues(alpha: 0.65), width: 1.2),
        boxShadow: [
          BoxShadow(
              color: kGold.withValues(alpha: 0.12),
              blurRadius: 18,
              spreadRadius: 1)
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Padding(padding: const EdgeInsets.all(16), child: child)),
      ),
    );
  }
}

/// A gold filled button, for the premium actions.
class GoldButton extends StatelessWidget {
  const GoldButton(
      {super.key, required this.onPressed, required this.label, this.icon});

  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
          backgroundColor: kGold,
          foregroundColor: const Color(0xFF3B2A00),
          disabledBackgroundColor: kGold.withValues(alpha: 0.25)),
      icon: Icon(icon ?? Icons.auto_awesome),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }
}

/// What the AI has cost so far, kept on the phone: the number of analyses and the dollars spent.
class AiUsage {
  static const _n = 'ai_usage_count',
      _usd = 'ai_usage_usd',
      _in = 'ai_usage_in',
      _out = 'ai_usage_out';

  static Future<void> add(double usd, int tokensIn, int tokensOut) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_n, (p.getInt(_n) ?? 0) + 1);
    await p.setDouble(_usd, (p.getDouble(_usd) ?? 0) + usd);
    await p.setInt(_in, (p.getInt(_in) ?? 0) + tokensIn);
    await p.setInt(_out, (p.getInt(_out) ?? 0) + tokensOut);
  }

  static Future<({int count, double usd, int tokensIn, int tokensOut})>
      load() async {
    final p = await SharedPreferences.getInstance();
    return (
      count: p.getInt(_n) ?? 0,
      usd: p.getDouble(_usd) ?? 0,
      tokensIn: p.getInt(_in) ?? 0,
      tokensOut: p.getInt(_out) ?? 0
    );
  }

  static Future<void> reset() async {
    final p = await SharedPreferences.getInstance();
    for (final k in [_n, _usd, _in, _out]) {
      await p.remove(k);
    }
  }
}

/// The gold "VIP" button for the top right of the screens: opens the premium page.
class PremiumButton extends StatelessWidget {
  const PremiumButton({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              gradient: kGoldGradient,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(color: kGold.withValues(alpha: 0.45), blurRadius: 10)
              ],
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PremiumPage())),
              child: const Padding(
                padding: EdgeInsets.fromLTRB(10, 5, 6, 5),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.workspace_premium,
                      size: 16, color: Color(0xFF3B2A00)),
                  SizedBox(width: 4),
                  Text('VIP',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                          color: Color(0xFF3B2A00))),
                  Icon(Icons.chevron_right, size: 16, color: Color(0xFF3B2A00)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The subscription page: the jetons left (a gauge), the plans to choose, the recharges; in developer mode, the tools
/// to put the counter anywhere (near the limit) to see what the user is offered. Nothing is paid for now.
class PremiumPage extends StatefulWidget {
  const PremiumPage({super.key});

  @override
  State<PremiumPage> createState() => _PremiumPageState();
}

class _PremiumPageState extends State<PremiumPage> {
  late Future<({int count, double usd, int tokensIn, int tokensOut})> _usage =
      AiUsage.load();
  final _j = Jetons.instance;

  @override
  void initState() {
    super.initState();
    _j.load();
  }

  Future<void> _choose(Plan p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Choisir ${p.name} ?'),
        content: Text(
            '${p.free ? 'Gratuit' : '${eur(p.priceEur)} par mois'}, ${p.monthly} jetons par mois.\n\n'
            'Essai : aucun paiement. Votre mois repart d\'aujourd\'hui avec ${p.monthly} jetons ; vos recharges restent.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Valider')),
        ],
      ),
    );
    if (ok == true) await _j.choose(p);
  }

  Future<void> _resetUsage() async {
    await AiUsage.reset();
    if (mounted) setState(() => _usage = AiUsage.load());
  }

  Widget _plan(BuildContext context, Plan p) {
    final text = Theme.of(context).textTheme;
    final mine = _j.plan.id == p.id;
    final border = p.best
        ? kGold
        : (mine ? Colors.lightBlueAccent : Colors.white24);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: p.best
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF34290F), Color(0xFF16181A)])
            : null,
        color: p.best ? null : const Color(0xFF1A1D1F),
        border: Border.all(color: border, width: p.best || mine ? 1.6 : 1),
        boxShadow: p.best
            ? [BoxShadow(color: kGold.withValues(alpha: 0.18), blurRadius: 22)]
            : null,
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Flexible(
                child: Text(p.name,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: p.best ? kGold : null))),
            const Spacer(),
            if (mine)
              const PremiumBadge(label: 'VOTRE FORMULE')
            else if (p.best)
              const PremiumBadge(label: 'LE MEILLEUR'),
          ]),
          const SizedBox(height: 2),
          Text(p.pitch, style: text.bodyMedium?.copyWith(color: Colors.white70)),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(p.free ? 'Gratuit' : eur(p.priceEur),
                    style: text.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(width: 6),
            if (!p.free)
              Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('par mois', style: text.bodySmall)),
          ]),
          const SizedBox(height: 10),
          for (final f in p.perks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.check_circle,
                    size: 18, color: p.best ? kGold : Colors.lightBlueAccent),
                const SizedBox(width: 8),
                Expanded(child: Text(f)),
              ]),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: mine
                ? const OutlinedButton(onPressed: null, child: Text('Votre formule actuelle'))
                : p.best
                    ? GoldButton(
                        icon: Icons.star_rounded,
                        label: 'Choisir ${p.name}',
                        onPressed: () => _choose(p))
                    : FilledButton.tonal(
                        onPressed: () => _choose(p),
                        child: Text('Choisir ${p.name}')),
          ),
        ],
      ),
    );
  }

  /// Developer mode: put the counter where it must be tested.
  Widget _devTools(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final m = _j.plan.monthly;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.science_outlined, size: 18),
            const SizedBox(width: 6),
            Text('Test (mode developpeur)', style: text.titleSmall),
          ]),
          const SizedBox(height: 8),
          Text('Jetons du mois utilises : ${_j.used} / $m'),
          Slider(
            value: _j.used.clamp(0, m).toDouble(),
            max: m.toDouble(),
            divisions: m > 0 ? m : null,
            label: '${_j.used}',
            onChanged: (v) => _j.setForTest(used: v.round()),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton(
                onPressed: () => _j.setForTest(used: m, extra: 0),
                child: const Text('A la limite')),
            OutlinedButton(
                onPressed: () => _j.setForTest(used: m - (m / 10).floor(), extra: 0),
                child: const Text('Presque a la limite')),
            OutlinedButton(
                onPressed: () => _j.setForTest(extra: 0),
                child: const Text('Sans recharge')),
            OutlinedButton(
                onPressed: _j.newMonthForTest,
                child: const Text('Nouveau mois')),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Mon abonnement')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([_j, DevMode.on]),
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Vos jetons', style: text.titleMedium),
              const SizedBox(height: 8),
              PremiumCard(
                child: JetonGauge(onRecharge: () => showRechargeSheet(context)),
              ),
              const SizedBox(height: 6),
              Text(
                  'Chaque reponse de l\'IA coute des jetons, selon le travail fait : une piece simple en prend 10 a 40, '
                  'une piece retravaillee longtemps jusqu\'a 200. Le nombre est affiche sous chaque reponse et sur chaque projet.',
                  style: text.bodySmall),
              if (DevMode.on.value) ...[
                const SizedBox(height: 12),
                _devTools(context),
              ],
              const SizedBox(height: 20),
              Text('Formules', style: text.titleMedium),
              const SizedBox(height: 8),
              for (final p in plans) _plan(context, p),
              FutureBuilder(
                future: _usage,
                builder: (context, snap) {
                  final u = snap.data;
                  if (u == null || u.count == 0) return const SizedBox.shrink();
                  // for the developer: what the photo analyses (with the personal key) have really cost
                  return Row(children: [
                    Expanded(
                      child: Text(
                          'Analyses photo avec votre cle : ${u.count}, ${usd(u.usd)}',
                          style: text.bodySmall?.copyWith(color: Colors.white38)),
                    ),
                    TextButton(
                        onPressed: _resetUsage,
                        child: Text('Remettre a zero',
                            style: text.bodySmall?.copyWith(color: Colors.white38))),
                  ]);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
