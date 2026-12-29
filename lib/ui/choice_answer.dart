import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../ai/cad_client.dart' show parseBinaryStl;
import '../models/gear.dart';
import 'cad_page.dart' show runsToColors;
import 'gear_widgets.dart';

/// The answers of a choice question, one under the other across the whole width: a long answer goes on several lines.
class ChoiceList extends StatelessWidget {
  const ChoiceList(
      {super.key,
      required this.options,
      required this.selected,
      required this.onSelect});

  final List<String> options;
  final String? selected;

  /// The answer tapped, or null when the selected one is tapped again.
  final void Function(String? option) onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final o in options)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: o == selected
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                    color:
                        o == selected ? scheme.primary : scheme.outlineVariant,
                    width: o == selected ? 2 : 1),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onSelect(o == selected ? null : o),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  child: Row(children: [
                    Icon(
                        o == selected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: o == selected ? scheme.primary : scheme.outline),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(o, style: const TextStyle(fontSize: 15))),
                  ]),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A choice question with a small 3D scene of the principle of each answer: the scene of the answer selected (or of the first one
/// shown), above the answers. A tap on an answer selects it and shows its scene.
class ChoiceWithPictures extends StatefulWidget {
  const ChoiceWithPictures(
      {super.key,
      required this.options,
      required this.pictures,
      required this.selected,
      required this.onSelect});

  final List<String> options;
  final Map<String, ({Uint8List stl, List<int> colors})> pictures;
  final String? selected;
  final void Function(String? option) onSelect;

  @override
  State<ChoiceWithPictures> createState() => _ChoiceWithPicturesState();
}

class _ChoiceWithPicturesState extends State<ChoiceWithPictures> {
  final _meshes = <String, (GearMesh, Uint32List?)>{};
  String? _seen; // the answer whose scene is shown

  (GearMesh, Uint32List?)? _scene(String o) {
    final p = widget.pictures[o];
    if (p == null) return null;
    return _meshes[o] ??= () {
      final m = parseBinaryStl(p.stl);
      return (m, runsToColors(p.colors, m.count));
    }();
  }

  @override
  Widget build(BuildContext context) {
    final shown = [widget.selected, _seen, ...widget.options].firstWhere(
        (o) => o != null && widget.pictures.containsKey(o),
        orElse: () => null);
    final scene = shown == null ? null : _scene(shown);
    return LayoutBuilder(
      builder: (context, room) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: scene == null || scene.$1.count == 0
                ? const SizedBox()
                : Stack(children: [
                    Positioned.fill(
                      child: GearViewer(
                        key: ValueKey(shown),
                        mesh: scene.$1,
                        colors: scene.$2,
                        height: room.maxHeight,
                        smooth: true,
                        animate: true,
                        fullscreenButton: false,
                        color: const Color(0xFFB4BEC9),
                      ),
                    ),
                    Positioned(
                      left: 8,
                      top: 8,
                      right: 8,
                      child: Text(shown!,
                          style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                    ),
                  ]),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: room.maxHeight * 0.5),
            child: SingleChildScrollView(
              child: ChoiceList(
                options: widget.options,
                selected: widget.selected,
                onSelect: (o) {
                  setState(() => _seen = o ?? _seen);
                  widget.onSelect(o);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
