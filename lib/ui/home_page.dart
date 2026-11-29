import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import '../printer/printer_client.dart';
import 'account_page.dart';
import 'bearing_finder_page.dart';
import 'box_page.dart';
import 'catalog_page.dart';
import 'tool_icons.dart';
import 'connection_chip.dart';
import 'library_page.dart';
import 'linea_brand.dart';
import 'gear_page.dart';
import 'plate_page.dart';
import 'premium.dart';

/// First screen: the live measurement with zero / unit / beep, and the tools of the app.
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.client, this.printer});

  final CaliperClient client;

  /// The 3D printer link, shared with the account page (a private one is made if none is given).
  final PrinterClient? printer;

  String _status(CaliperClient c) {
    switch (c.state) {
      case LinkState.idle:
        return c.error ?? 'Non connecte';
      case LinkState.scanning:
        return 'Recherche du Caliper...';
      case LinkState.connecting:
        return 'Connexion...';
      case LinkState.choosing:
        return 'Plusieurs Caliper trouves : touchez le bouton en haut a droite';
      case LinkState.connected:
        return 'Connecte';
      case LinkState.demo:
        return 'Mode demo (faux Caliper)';
    }
  }

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final text = Theme.of(context).textTheme;
        final m = client.last;
        final busy = client.state == LinkState.scanning ||
            client.state == LinkState.connecting;
        return Scaffold(
          appBar: AppBar(
            // the Linea logo: the bars and the name (the model line is left out here: the room is for the buttons)
            title: _LogoButton(client: client, printer: printer),
            actions: [const PremiumButton(), ConnectionChip(client: client)],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                // ---- the live measurement ----
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        scheme.primary.withValues(alpha: 0.22),
                        const Color(0xFF12171A)
                      ],
                    ),
                    border: Border.all(
                        color: scheme.primary.withValues(alpha: 0.35)),
                  ),
                  child: Column(
                    children: [
                      Text(_status(client),
                          textAlign: TextAlign.center,
                          style: text.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          // not connected: 0.00, in the same font, dimmed (a caliper has to be connected to measure)
                          m == null || !client.isLive ? '0.00' : m.text,
                          // Orbitron SemiBold: the font of the caliper's own display
                          style: TextStyle(
                              fontFamily: 'Orbitron',
                              fontSize: 68,
                              fontWeight: FontWeight.w600,
                              color: client.isLive
                                  ? kLineaWhite
                                  : kLineaWhite.withValues(alpha: 0.35),
                              fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ),
                      Text(m == null || !client.isLive ? 'mm' : m.unit,
                          style: text.titleLarge),
                    ],
                  ),
                ),
                if (!client.isLive) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy ? null : client.connect,
                    icon: const Icon(Icons.bluetooth_searching),
                    label: Text(busy ? 'Patientez...' : 'Connecter le Caliper'),
                  ),
                ],
                const SizedBox(height: 20),
                Text('Outils', style: text.titleMedium),
                const SizedBox(height: 4),
                _Tool(
                  tool: ToolKind.bearing,
                  title: 'Roulements',
                  subtitle: 'Mesurez, trouvez la reference normalisee.',
                  onTap: () =>
                      _open(context, BearingFinderPage(client: client)),
                ),
                _Tool(
                  tool: ToolKind.gear,
                  title: 'Pignons',
                  subtitle: 'Droit ou helicoidal : module, vue 3D, export.',
                  premium: 'IA',
                  onTap: () => _open(context, GearPage(client: client)),
                ),
                _Tool(
                  tool: ToolKind.plate,
                  title: 'Plaques',
                  subtitle:
                      'Photo, plan DXF, piece 3D : une plaque devient un plan.',
                  premium: 'PREMIUM',
                  onTap: () => _open(context, PlatePage(client: client)),
                ),
                _Tool(
                  tool: ToolKind.spring,
                  title: 'Ressorts',
                  subtitle: 'Raideur, course, fil.',
                  onTap: () => _open(context,
                      CatalogPage(client: client, kind: CatKind.springs)),
                ),
                _Tool(
                  tool: ToolKind.seal,
                  title: 'Joints',
                  subtitle: 'Toriques et joints a levre.',
                  onTap: () => _open(context,
                      CatalogPage(client: client, kind: CatKind.seals)),
                ),
                _Tool(
                  tool: ToolKind.belt,
                  title: 'Courroies',
                  subtitle: 'Crantees, trapezoidales, Poly-V.',
                  onTap: () => _open(context,
                      CatalogPage(client: client, kind: CatKind.belts)),
                ),
                _Tool(
                  tool: ToolKind.box,
                  title: 'Faire une boite',
                  subtitle: 'Decrivez-la, l\'IA vous guide.',
                  premium: 'IA',
                  onTap: () => _open(context, BoxPage(client: client, printer: printer)),
                ),
                _Tool(
                  icon: Icons.bookmarks,
                  title: 'Ma bibliotheque',
                  subtitle: 'Vos pignons et vos plaques enregistres.',
                  onTap: () => _open(context, LibraryPage(client: client, printer: printer)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A tool of the home screen: a wide card with its icon, a title, a line of help and, for the premium ones, the gold badge.
class _Tool extends StatelessWidget {
  const _Tool(
      {this.icon,
      this.tool,
      required this.title,
      required this.subtitle,
      required this.onTap,
      this.premium});

  final IconData? icon;
  final ToolKind? tool;
  final String title, subtitle;
  final VoidCallback onTap;
  final String? premium;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final gold = premium != null;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: scheme.surfaceContainerHigh,
        border: Border.all(
            color: gold
                ? kGold.withValues(alpha: 0.45)
                : scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: gold
                        ? kGoldGradient
                        : LinearGradient(colors: [
                            scheme.primary.withValues(alpha: 0.9),
                            scheme.primary.withValues(alpha: 0.55)
                          ]),
                  ),
                  child: tool != null
                      ? Center(
                          child: ToolIcon(tool!,
                              size: 32,
                              color: gold
                                  ? const Color(0xFF3B2A00)
                                  : scheme.onPrimary))
                      : Icon(icon,
                          size: 28,
                          color: gold
                              ? const Color(0xFF3B2A00)
                              : scheme.onPrimary),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                              child: Text(title,
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                  overflow: TextOverflow.ellipsis)),
                          if (gold) ...[
                            const SizedBox(width: 8),
                            PremiumBadge(label: premium!, compact: true)
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(subtitle,
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The Linea logo at the top left: a tap opens "Mon compte". A small green dot says the 3D printer is connected.
class _LogoButton extends StatefulWidget {
  const _LogoButton({required this.client, this.printer});

  final CaliperClient client;
  final PrinterClient? printer;

  @override
  State<_LogoButton> createState() => _LogoButtonState();
}

class _LogoButtonState extends State<_LogoButton> {
  late final PrinterClient _printer = widget.printer ?? PrinterClient();

  @override
  void dispose() {
    if (widget.printer == null) _printer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: 'Mon compte',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => AccountPage(printer: _printer))),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: ListenableBuilder(
              listenable: _printer,
              builder: (context, _) => Stack(
                clipBehavior: Clip.none,
                children: [
                  const FittedBox(
                    // shrinks by itself when the buttons on the right need the room
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: LineaLogo(height: 28, model: null),
                  ),
                  if (_printer.connected)
                    const Positioned(
                      right: -2,
                      top: -2,
                      child: Icon(Icons.circle, size: 10, color: Color(0xFF3DDC84)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}