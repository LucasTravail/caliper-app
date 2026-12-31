import 'package:flutter/material.dart';

import '../models/jetons.dart';
import 'premium.dart' show kGold, GoldButton;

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
            Icon(Icons.toll, size: 16, color: color),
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
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: GoldButton(
                  icon: Icons.add_circle_outline,
                  label: 'Recharger des jetons',
                  onPressed: onRecharge),
            ),
          ],
        ]);
      },
    );
  }
}

/// The recharges offered: when the limit is reached ([limit]) or from the subscription page. Nothing is paid for now:
/// the recharge is validated as it is. True when one was taken.
Future<bool> showRechargeSheet(BuildContext context, {bool limit = false}) async {
  final r = await showModalBottomSheet<Recharge>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final text = Theme.of(ctx).textTheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(limit ? 'Vous n\'avez plus de jetons' : 'Recharger des jetons',
                  style: text.titleLarge),
              const SizedBox(height: 4),
              Text(
                  limit
                      ? 'Ajoutez-en pour continuer tout de suite, ou attendez le ${_day(Jetons.instance.renews)} : vos ${Jetons.instance.plan.monthly} jetons du mois reviennent.'
                      : 'Les jetons d\'une recharge restent jusqu\'a ce que vous les utilisiez.',
                  style: text.bodyMedium),
              const SizedBox(height: 12),
              for (final x in recharges)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.toll, color: kGold),
                    title: Text(jetonsText(x.jetons)),
                    subtitle: Text('environ ${(x.jetons / 30).round()} pieces simples'),
                    trailing: FilledButton.tonal(
                        onPressed: () => Navigator.pop(ctx, x),
                        child: Text(eur(x.priceEur))),
                  ),
                ),
              const SizedBox(height: 4),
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
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${jetonsText(r.jetons)} ajoutes.')));
  }
  return true;
}
