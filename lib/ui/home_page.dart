import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../ble/caliper_client.dart';
import '../printer/printer_client.dart';
import 'account_page.dart';
import 'bearing_finder_page.dart';
import 'cad_page.dart';
import 'catalog_page.dart';
import 'tool_icons.dart';
import 'connection_chip.dart';
import 'library_page.dart';
import 'linea_brand.dart';
import 'gear_page.dart';
import 'plate_page.dart';
import 'premium.dart';
import 'products_page.dart';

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
                const SizedBox(height: 12),
                _ProductsBanner(
                    onTap: () => _open(context, const ProductsPage())),
                const SizedBox(height: 20),
                Text('Outils', style: text.titleMedium),
                const SizedBox(height: 4),
                _ToolGroup(
                  icon: Icons.manage_search,
                  title: 'Trouver une piece',
                  subtitle: 'Roulements, ressorts, joints, courroies.',
                  items: [
                    _GroupItem(
                        ToolKind.bearing,
                        'Roulements',
                        'Mesurez, trouvez la reference normalisee.',
                        () =>
                            _open(context, BearingFinderPage(client: client))),
                    _GroupItem(
                        ToolKind.spring,
                        'Ressorts',
                        'Raideur, course, fil.',
                        () => _open(
                            context,
                            CatalogPage(
                                client: client, kind: CatKind.springs))),
                    _GroupItem(
                        ToolKind.seal,
                        'Joints',
                        'Toriques et joints a levre.',
                        () => _open(context,
                            CatalogPage(client: client, kind: CatKind.seals))),
                    _GroupItem(
                        ToolKind.belt,
                        'Courroies',
                        'Crantees, trapezoidales, Poly-V.',
                        () => _open(context,
                            CatalogPage(client: client, kind: CatKind.belts))),
                  ],
                ),
                _Tool(
                  tool: ToolKind.gear,
                  title: 'Pignons',
                  subtitle: 'Droit ou helicoidal : module, vue 3D, export.',
                  premium: 'VIP',
                  onTap: () => _open(context, GearPage(client: client)),
                ),
                _Tool(
                  tool: ToolKind.plate,
                  title: 'Plaques',
                  subtitle:
                      'Photo, plan DXF, piece 3D : une plaque devient un plan.',
                  premium: 'VIP',
                  onTap: () => _open(context, PlatePage(client: client)),
                ),
                _Tool(
                  icon: Icons.architecture,
                  title: 'CAO par IA',
                  subtitle: 'Decrivez la piece, recevez un fichier STEP.',
                  premium: 'VIP',
                  tag: 'BETA',
                  onTap: () =>
                      _open(context, CadPage(client: client, printer: printer)),
                ),
                _Tool(
                  icon: Icons.bookmarks,
                  title: 'Ma bibliotheque',
                  subtitle: 'Vos pignons et vos plaques enregistres.',
                  onTap: () => _open(
                      context, LibraryPage(client: client, printer: printer)),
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
      this.premium,
      this.tag});

  final IconData? icon;
  final ToolKind? tool;
  final String title, subtitle;
  final VoidCallback onTap;
  final String? premium;

  /// A small outlined tag after the title (BETA).
  final String? tag;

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
                          if (tag != null) ...[
                            const SizedBox(width: 6),
                            _Tag(tag!)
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

/// A small outlined tag (BETA) next to a title.
class _Tag extends StatelessWidget {
  const _Tag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
          border: Border.all(color: c),
          borderRadius: BorderRadius.circular(20)),
      child: Text(label,
          style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: c)),
    );
  }
}

/// One tool inside a group.
class _GroupItem {
  const _GroupItem(this.tool, this.title, this.subtitle, this.onTap);
  final ToolKind tool;
  final String title, subtitle;
  final VoidCallback onTap;
}

/// A single card for several related tools: it opens in place and shows them one under the other.
class _ToolGroup extends StatefulWidget {
  const _ToolGroup(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.items});

  final IconData icon;
  final String title, subtitle;
  final List<_GroupItem> items;

  @override
  State<_ToolGroup> createState() => _ToolGroupState();
}

class _ToolGroupState extends State<_ToolGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: scheme.surfaceContainerHigh,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        gradient: LinearGradient(colors: [
                          scheme.primary.withValues(alpha: 0.9),
                          scheme.primary.withValues(alpha: 0.55)
                        ]),
                      ),
                      child:
                          Icon(widget.icon, size: 28, color: scheme.onPrimary),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.title, style: text.titleMedium),
                          const SizedBox(height: 2),
                          Text(widget.subtitle, style: text.bodySmall),
                        ],
                      ),
                    ),
                    AnimatedRotation(
                        turns: _open ? 0.25 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: const Icon(Icons.chevron_right)),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: _open
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                      child: Column(
                        children: [
                          Divider(
                              color:
                                  scheme.outlineVariant.withValues(alpha: 0.5),
                              height: 1),
                          for (final it in widget.items)
                            InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: it.onTap,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 8, horizontal: 4),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(12),
                                        color: scheme.primary
                                            .withValues(alpha: 0.25),
                                      ),
                                      child: Center(
                                          child: ToolIcon(it.tool,
                                              size: 24, color: scheme.primary)),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(it.title,
                                              style: text.titleSmall),
                                          Text(it.subtitle,
                                              style: text.bodySmall),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right, size: 20),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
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
                      child: Icon(Icons.circle,
                          size: 10, color: Color(0xFF3DDC84)),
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

/// The banner that opens the products: the photo of the caliper behind, the title and an arrow, with a blue glow.
class _ProductsBanner extends StatelessWidget {
  const _ProductsBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 96,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(color: kLineaBlue.withValues(alpha: 0.45), blurRadius: 18)
        ],
      ),
      // the border is drawn over the photo (a border in `decoration` would be hidden behind it, and the corners would look square)
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
            color: kLineaLightBlue.withValues(alpha: 0.6), width: 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        Image.asset('assets/products/linea150.jpg',
            fit: BoxFit.cover, alignment: const Alignment(0, 0.1)),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
              Colors.black.withValues(alpha: 0.78),
              Colors.black.withValues(alpha: 0.15),
            ]),
          ),
        ),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Nos produits',
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: Colors.white)),
                      Text('Toute la gamme Linea',
                          style: TextStyle(
                              fontSize: 13,
                              color: Colors.white.withValues(alpha: 0.85))),
                    ],
                  ),
                ),
                Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                      color: kLineaBlue, shape: BoxShape.circle),
                  child: const Icon(Icons.arrow_forward, color: Colors.white),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
