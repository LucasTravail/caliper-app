import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_common.dart';
import 'ai_model_picker.dart';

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
      padding: const EdgeInsets.only(right: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const PremiumPage())),
        child: const Padding(
            padding: EdgeInsets.all(6), child: PremiumBadge(label: 'VIP')),
      ),
    );
  }
}

/// Shows what the premium side of the app is: the features, what the AI costs, the AI intelligence setting.
class PremiumPage extends StatefulWidget {
  const PremiumPage({super.key});

  @override
  State<PremiumPage> createState() => _PremiumPageState();
}

class _PremiumPageState extends State<PremiumPage> {
  AiModel _model = AiModel.maximum;
  late Future<({int count, double usd, int tokensIn, int tokensOut})> _usage =
      AiUsage.load();

  @override
  void initState() {
    super.initState();
    AiSettings.load().then((m) {
      if (mounted) setState(() => _model = m);
    });
  }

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

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget feature(IconData icon, String title, String sub,
            {String tag = 'Inclus', bool ai = false}) =>
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
                gradient: kGoldGradient,
                borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: const Color(0xFF3B2A00)),
          ),
          title:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(sub),
          trailing: Text(tag,
              style: TextStyle(
                  color: ai ? kGold : Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                  fontSize: 12)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Caliper Premium')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            PremiumCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PremiumBadge(label: 'VIP'),
                  const SizedBox(height: 10),
                  Text('Le Caliper devient un atelier complet',
                      style: text.headlineSmall?.copyWith(
                          color: kGold, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  const Text(
                    'Photographiez une plaque ou un pignon : l\'IA le reconnait, vous le mesurez avec le Caliper, '
                    'l\'application dessine la piece (DXF, 3D) et la garde dans votre atelier.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text('Ce que contient le premium', style: text.titleMedium),
            feature(Icons.photo_camera, 'Plaques : photo, DXF et 3D',
                'Une plaque devient un plan aux vraies dimensions, et une piece 3D a la bonne epaisseur.',
                tag: 'IA', ai: true),
            feature(Icons.auto_awesome, 'Pignons par photo',
                'Type, nombre de dents, helicoidal, moyeu, clavette.',
                tag: 'IA', ai: true),
            feature(Icons.view_in_ar, 'Vue 3D et export STL',
                'Pignons et plaques en 3D, prets a imprimer ou a ouvrir en CAO.'),
            feature(Icons.bookmarks, 'Ma bibliotheque',
                'Vos pignons et vos plaques enregistres (avec la photo), et leurs fichiers.'),
            feature(Icons.straighten, 'Capture au bouton du Caliper',
                'Zero puis cote par cote, sans toucher l\'ecran.'),
            const Divider(height: 32),
            Text('Intelligence de l\'IA', style: text.titleMedium),
            const SizedBox(height: 8),
            AiModelPicker(
              model: _model,
              onChanged: (m) async {
                setState(() => _model = m);
                await AiSettings.save(m);
              },
              estimate:
                  '${usd(_model.cost(6000, 1500))} a ${usd(_model.cost(6000, 4500))} pour un pignon (3 photos)',
            ),
            const Divider(height: 32),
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
                        const SizedBox(height: 8),
                        Text(
                          'C\'est ce que l\'IA a coute sur ce telephone : a couvrir par un abonnement. Les mesures, les dessins et les exports sont gratuits.',
                          style: text.bodySmall,
                        ),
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
            const SizedBox(height: 8),
            Card(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Version de demonstration'),
                subtitle: Text(
                    'Toutes les fonctions sont debloquees. L\'abonnement n\'existe pas encore : aucun paiement n\'est demande.'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
