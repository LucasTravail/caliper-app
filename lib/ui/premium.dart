import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_model_picker.dart' show usd;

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

/// One offer of the premium page.
class _Plan {
  const _Plan(this.name, this.price, this.per, this.pitch, this.perks,
      {this.best = false});
  final String name, price, per, pitch;
  final List<String> perks;
  final bool best;
}

const _plans = [
  _Plan('Decouverte', '0 EUR', 'pour toujours',
      'Mesurer et retrouver une piece.', [
    'Mesure en direct',
    'Roulements, ressorts, joints, courroies',
    'Pignons et plaques : apercu'
  ]),
  _Plan('Atelier', '5 EUR', 'par mois', 'Tout dessiner et exporter.', [
    'Pignons et plaques par photo',
    'DXF aux vraies dimensions, export STL',
    '30 analyses IA par mois',
    'Bibliotheque illimitee',
  ]),
  _Plan(
      'Pro',
      '9 EUR',
      'par mois',
      'Concevoir sans limite.',
      [
        'Tout Atelier',
        'CAO par IA : fichiers STEP et STL',
        'Analyses IA illimitees',
        'Les nouveautes en avant-premiere',
      ],
      best: true),
];

/// The premium page: three offers, then what the AI has cost on this phone.
class PremiumPage extends StatefulWidget {
  const PremiumPage({super.key});

  @override
  State<PremiumPage> createState() => _PremiumPageState();
}

class _PremiumPageState extends State<PremiumPage> {
  late Future<({int count, double usd, int tokensIn, int tokensOut})> _usage =
      AiUsage.load();

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remettre le compteur a zero ?'),
        content: const Text(
            'Le total des depenses d\'IA affiche ici repart de 0. Cela ne change rien a votre facture reelle.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remettre a zero')),
        ],
      ),
    );
    if (ok != true) return;
    await AiUsage.reset();
    if (mounted) setState(() => _usage = AiUsage.load());
  }

  Widget _plan(BuildContext context, _Plan p) {
    final text = Theme.of(context).textTheme;
    final border = p.best
        ? kGold
        : (p.price.startsWith('0')
            ? Colors.white24
            : Colors.lightBlueAccent.withValues(alpha: 0.7));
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
        border: Border.all(color: border, width: p.best ? 1.6 : 1),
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
            if (p.best) const PremiumBadge(label: 'LE MEILLEUR'),
          ]),
          const SizedBox(height: 2),
          Text(p.pitch,
              style: text.bodyMedium?.copyWith(color: Colors.white70)),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(p.price,
                style:
                    text.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(width: 6),
            Flexible(
                child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(p.per, style: text.bodySmall))),
          ]),
          const SizedBox(height: 10),
          for (final f in p.perks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.check_circle,
                    size: 18,
                    color: p.best
                        ? kGold
                        : (p.price.startsWith('0')
                            ? Colors.white54
                            : Colors.lightBlueAccent)),
                const SizedBox(width: 8),
                Expanded(child: Text(f)),
              ]),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: p.price.startsWith('0')
                ? OutlinedButton(
                    onPressed: null, child: const Text('Votre forfait actuel'))
                : p.best
                    ? GoldButton(
                        icon: Icons.star_rounded,
                        label: 'Choisir ${p.name}',
                        onPressed: () => _soon(context))
                    : FilledButton.tonal(
                        onPressed: () => _soon(context),
                        child: Text('Choisir ${p.name}')),
          ),
        ],
      ),
    );
  }

  void _soon(BuildContext context) =>
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Les abonnements arrivent bientot.')));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Caliper Premium')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Column(children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                      gradient: kGoldGradient, shape: BoxShape.circle),
                  child: const Icon(Icons.workspace_premium,
                      size: 36, color: Color(0xFF3B2A00)),
                ),
                const SizedBox(height: 14),
                Text('Du pied a coulisse a la piece finie',
                    textAlign: TextAlign.center,
                    style: text.headlineSmall
                        ?.copyWith(color: kGold, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const Text(
                  'Photographiez, mesurez, imprimez. L\'IA fait le reste.',
                  textAlign: TextAlign.center,
                ),
              ]),
            ),
            for (final p in _plans) _plan(context, p),
            const SizedBox(height: 6),
            Text('Votre consommation d\'IA', style: text.titleMedium),
            const SizedBox(height: 8),
            FutureBuilder(
              future: _usage,
              builder: (context, snap) {
                final u = snap.data;
                if (u == null) return const SizedBox.shrink();
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(usd(u.usd),
                            style: text.headlineMedium?.copyWith(
                                color: kGold, fontWeight: FontWeight.bold)),
                        Text('${u.count} analyse${u.count > 1 ? 's' : ''}'
                            '${u.count > 0 ? '  -  en moyenne ${usd(u.usd / u.count)} chacune' : ''}'),
                        const SizedBox(height: 4),
                        Text(
                            '${u.tokensIn} tokens envoyes (photos comprises), ${u.tokensOut} recus.',
                            style: text.bodySmall),
                        Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                                onPressed: u.count == 0 ? null : _reset,
                                child: const Text('Remettre a zero'))),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
