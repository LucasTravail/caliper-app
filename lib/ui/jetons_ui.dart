import 'package:flutter/material.dart';

import '../models/jetons.dart';
import 'energy_capsule.dart';
import 'premium.dart' show kGold, kGoldGradient;

String _day(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

/// The jetons left: a gauge of the month (full when nothing was used), the recharges beside it, and when it is renewed.
class JetonGauge extends StatelessWidget {
  const JetonGauge({super.key, this.compact = false, this.onRecharge});

  /// One line, for the top of a screen.
  final bool compact;
  final VoidCallback? onRecharge;

  @override
  Widget build(BuildContext context) {
    final j = Jetons.instance;
    return ListenableBuilder(
      listenable: j,
      builder: (context, _) {
        final text = Theme.of(context).textTheme;
        final color = j.left == 0
            ? Colors.redAccent
            : j.low
                ? Colors.orangeAccent
                : kGold;
        final bar = ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: j.gauge,
            minHeight: compact ? 6 : 12,
            color: color,
            backgroundColor: Colors.white12,
          ),
        );
        if (compact) {
          return Row(children: [
            EnergyCapsule(height: 18, fill: j.gauge, color: color, glow: false),
            const SizedBox(width: 6),
            Expanded(child: bar),
            const SizedBox(width: 8),
            Text(
                '${jetonsText(j.left)}${j.extra > 0 ? ' (dont ${j.extra} de recharge)' : ''}',
                style: text.bodySmall),
            if (onRecharge != null && (j.low || j.left == 0))
              TextButton(onPressed: onRecharge, child: const Text('Recharger')),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            EnergyCapsule(height: 46, fill: j.gauge, color: color),
            const SizedBox(width: 12),
            Text('${j.monthlyLeft}',
                style: text.headlineMedium
                    ?.copyWith(color: color, fontWeight: FontWeight.w800)),
            const SizedBox(width: 6),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('/ ${j.plan.monthly} jetons ce mois-ci',
                    style: text.bodyMedium),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          bar,
          const SizedBox(height: 8),
          if (j.extra > 0)
            Text('+ ${jetonsText(j.extra)} de recharge (gardes jusqu\'a leur utilisation)',
                style: text.bodyMedium),
          Text('Formule ${j.plan.name}  -  ${j.plan.monthly} jetons a nouveau le ${_day(j.renews)}',
              style: text.bodySmall),
          if (j.left == 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Plus de jetons : l\'IA ne peut plus repondre avant le renouvellement ou une recharge.',
                  style: text.bodyMedium?.copyWith(color: Colors.redAccent)),
            )
          else if (j.low)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Bientot plus de jetons.',
                  style: text.bodyMedium?.copyWith(color: Colors.orangeAccent)),
            ),
          if (onRecharge != null) ...[
            const SizedBox(height: 14),
            RechargeButton(onPressed: onRecharge!),
          ],
        ]);
      },
    );
  }
}

/// The big button that opens the recharges: gold, with a glow, the lowest price on it.
class RechargeButton extends StatelessWidget {
  const RechargeButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final plan = Jetons.instance.plan;
    final from = rechargePrice(recharges.first, plan);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: kGoldGradient,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(color: kGold.withValues(alpha: 0.45), blurRadius: 18, spreadRadius: 1)],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(children: [
              Container(
                width: 46,
                height: 50,
                decoration: BoxDecoration(
                    color: const Color(0xFF3B2A00), borderRadius: BorderRadius.circular(14)),
                alignment: Alignment.center,
                child: const EnergyCapsule(height: 40),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Recharger des jetons',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Color(0xFF3B2A00))),
                  Text(
                      'Des ${eur(from)}${plan.rechargeOff > 0 ? '  -  ${plan.rechargeOff} % offerts par ${plan.name}' : ''}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF5A4300))),
                ]),
              ),
              const Icon(Icons.chevron_right, color: Color(0xFF3B2A00), size: 28),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The recharges offered: when the limit is reached ([limit]) or from the subscription page, with the discount of the
/// plan (Maker -10 %, Pro -20 %): without a plan they are dear, so that the plan looks better. Nothing is paid for now:
/// the recharge is validated as it is. True when one was taken.
Future<bool> showRechargeSheet(BuildContext context, {bool limit = false}) async {
  final plan = Jetons.instance.plan;
  final r = await showModalBottomSheet<Recharge>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final text = Theme.of(ctx).textTheme;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(limit ? 'Vous n\'avez plus de jetons' : 'Recharger des jetons', style: text.titleLarge),
              const SizedBox(height: 4),
              Text(
                  limit
                      ? 'Ajoutez-en pour continuer tout de suite, ou attendez le ${_day(Jetons.instance.renews)} : vos ${plan.monthly} jetons du mois reviennent.'
                      : 'Les jetons d\'une recharge restent jusqu\'a ce que vous les utilisiez.',
                  style: text.bodyMedium),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.78,
                children: [
                  for (var i = 0; i < recharges.length; i++) _offer(ctx, recharges[i], i, plan),
                ],
              ),
              const SizedBox(height: 8),
              // what a subscription saves on the recharges
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: kGold.withValues(alpha: 0.5)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Moins cher avec un abonnement', style: text.titleSmall?.copyWith(color: kGold)),
                  const SizedBox(height: 4),
                  for (final p in plans.where((p) => p.rechargeOff > 0))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                          '${p.name} (${eur(p.priceEur)} / mois, ${p.monthly} jetons) : -${p.rechargeOff} % sur les recharges${p.id == plan.id ? '  -  votre formule' : ''}',
                          style: text.bodySmall),
                    ),
                ]),
              ),
              const SizedBox(height: 8),
              Text('Essai : aucun paiement, la recharge est ajoutee directement.',
                  textAlign: TextAlign.center, style: text.bodySmall),
            ],
          ),
        ),
      );
    },
  );
  if (r == null) return false;
  await Jetons.instance.recharge(r);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${jetonsText(r.jetons)} ajoutes.')));
  }
  return true;
}

/// One offer of the shop: its picture (bigger with the size), the jetons, the price (struck out and lowered with a plan).
Widget _offer(BuildContext context, Recharge x, int level, Plan plan) {
  final text = Theme.of(context).textTheme;
  final price = rechargePrice(x, plan);
  final best = x.tag != null;
  return Material(
    color: const Color(0xFF1E2326),
    shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: best ? kGold : Colors.white12, width: best ? 1.6 : 1)),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => Navigator.pop(context, x),
      child: Stack(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
          child: Column(children: [
            Expanded(child: FittedBox(child: RechargeArt(level: level, size: 96))),
            Text(jetonsText(x.jetons),
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w900, color: kGold)),
            SizedBox(
              height: 16,
              child: plan.rechargeOff > 0
                  ? Text(eur(x.priceEur),
                      style: text.bodySmall
                          ?.copyWith(decoration: TextDecoration.lineThrough, color: Colors.white54))
                  : null,
            ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: kGold,
                    foregroundColor: const Color(0xFF3B2A00),
                    visualDensity: VisualDensity.compact),
                onPressed: () => Navigator.pop(context, x),
                child: Text(eur(price), style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
        if (best)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 2),
              color: kGold,
              child: Text(x.tag!.toUpperCase(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 0.8, color: Color(0xFF3B2A00))),
            ),
          ),
      ]),
    ),
  );
}
