import 'package:flutter/material.dart';

import 'tool_icons.dart';

/// The phone and the printer on the same Wi-Fi: a picture for the "same network" step.
class NetworkArt extends StatelessWidget {
  const NetworkArt({super.key});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    Widget label(String t) =>
        Text(t, style: Theme.of(context).textTheme.bodySmall);
    return Container(
      height: 150,
      decoration: BoxDecoration(
          color: const Color(0xFF101418),
          borderRadius: BorderRadius.circular(14)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.smartphone, size: 56, color: c.primary),
            label('Telephone'),
          ]),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.wifi, size: 44, color: c.primary),
            label('Meme Wi-Fi'),
          ]),
          Column(mainAxisSize: MainAxisSize.min, children: [
            ToolIcon(ToolKind.printer, size: 56, color: c.primary),
            label('Imprimante'),
          ]),
        ],
      ),
    );
  }
}

/// A line of the printer's screen in a [ScreenMock]: its name, and a switch or a value on the right.
class ScreenRow {
  const ScreenRow(this.label, {this.toggle, this.value});

  final String label;

  /// Draws a switch (on or off) on the right.
  final bool? toggle;

  /// Draws a value (an address, a code) on the right.
  final String? value;
}

/// A picture of the printer's screen with the line to touch lit up: shows where to go without a photo of any one model.
class ScreenMock extends StatelessWidget {
  const ScreenMock({
    super.key,
    required this.title,
    required this.rows,
    required this.highlight,
    this.touch = true,
    this.path,
  });

  final String title;
  final List<ScreenRow> rows;

  /// Index of the line to touch (or to select with the arrows and press OK, on a printer without a touch screen).
  final int highlight;
  final bool touch;

  /// The way there, like "Reglages > Reseau", shown above the screen.
  final String? path;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (path != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Icon(Icons.route, size: 16, color: c.primary),
              const SizedBox(width: 6),
              Expanded(child: Text(path!, style: text.labelLarge)),
            ]),
          ),
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0B0D10),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF3A3F47), width: 4),
          ),
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title,
                  style: text.titleSmall?.copyWith(color: Colors.white70)),
              const SizedBox(height: 6),
              for (var i = 0; i < rows.length; i++) _row(context, i),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, int i) {
    final c = Theme.of(context).colorScheme;
    final r = rows[i];
    final on = i == highlight;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: on ? c.primary.withValues(alpha: 0.22) : const Color(0xFF181B20),
        borderRadius: BorderRadius.circular(8),
        border:
            Border.all(color: on ? c.primary : Colors.transparent, width: 2),
      ),
      child: Row(children: [
        Expanded(
          child: Text(r.label,
              style: TextStyle(
                  color: on ? Colors.white : Colors.white70,
                  fontWeight: on ? FontWeight.w600 : FontWeight.normal)),
        ),
        if (r.toggle != null)
          Container(
            width: 34,
            height: 18,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: r.toggle! ? const Color(0xFF3DDC84) : Colors.white24,
              borderRadius: BorderRadius.circular(9),
            ),
            alignment: r.toggle! ? Alignment.centerRight : Alignment.centerLeft,
            child: const CircleAvatar(radius: 7, backgroundColor: Colors.white),
          ),
        if (r.value != null)
          Text(r.value!,
              style: const TextStyle(
                  color: Colors.white54,
                  fontFamily: 'monospace',
                  fontSize: 13)),
        if (on)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Icon(touch ? Icons.touch_app : Icons.keyboard_return,
                size: 18, color: c.primary),
          ),
      ]),
    );
  }
}
