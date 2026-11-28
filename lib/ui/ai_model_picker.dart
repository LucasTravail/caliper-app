import 'package:flutter/material.dart';

import '../ai/ai_common.dart';

/// "US dollars" price text, 4 decimals under 1 dollar: "0,0412 $ US".
String usd(double v) =>
    '${v.toStringAsFixed(v < 1 ? 4 : 2).replaceAll('.', ',')} \$ US';

/// Choice of the AI model (Rapide / Standard / Maximum) with the price of each and the estimated price of the next call.
class AiModelPicker extends StatelessWidget {
  const AiModelPicker(
      {super.key,
      required this.model,
      required this.onChanged,
      required this.estimate});

  final AiModel model;
  final ValueChanged<AiModel> onChanged;

  /// Estimated price of the next analysis, e.g. "0,05 $ US a 0,12 $ US".
  final String estimate;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    String rate(double v) => usd(v).replaceAll(' US', '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Intelligence de l\'IA', style: text.titleSmall),
        const SizedBox(height: 4),
        SegmentedButton<AiModel>(
          showSelectedIcon: false,
          segments: [
            for (final m in AiModel.all)
              ButtonSegment(value: m, label: Text(m.label))
          ],
          selected: {model},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${model.name} : ${model.hint}.\n'
            'Tarif ${rate(model.usdInput)} / ${rate(model.usdOutput)} par million de tokens. '
            'Cette analyse coutera environ $estimate.',
            style: text.bodySmall,
          ),
        ),
      ],
    );
  }
}
