import 'package:flutter/material.dart';

import 'linea_brand.dart';

/// The products of the brand, one big square card each, like a small advert: a deep blue "space" background, the title on
/// top, the product (a real photo) zoomed at the bottom.
class ProductsPage extends StatelessWidget {
  const ProductsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nos produits')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: const [
            _ProductCard(
              name: 'Linea Measure 150',
              kind: 'Pied a coulisse',
              photo: 'assets/products/linea150.jpg',
              reach: '150 mm',
            ),
            SizedBox(height: 16),
            _ProductCard(
              name: 'Linea Measure 200',
              kind: 'Pied a coulisse',
              photo: 'assets/products/linea200.jpg',
              reach: '200 mm',
            ),
            // the rest of the range, for the preview: not on sale yet
            SizedBox(height: 16),
            _ProductCard(
              name: 'Linea T5',
              kind: 'Ruban',
              photo: 'assets/products/t5.jpg',
              reach: 'Bientot',
            ),
            SizedBox(height: 16),
            _ProductCard(
              name: 'Linea D10',
              kind: 'Comparateur',
              photo: 'assets/products/d10.jpg',
              reach: 'Bientot',
            ),
            SizedBox(height: 16),
            _ProductCard(
              name: 'Linea M25',
              kind: 'Micrometre',
              photo: 'assets/products/m25.jpg',
              reach: 'Bientot',
            ),
            SizedBox(height: 16),
            _ProductCard(
              name: 'Linea A360',
              kind: 'Inclinometre',
              photo: 'assets/products/a360.jpg',
              reach: 'Bientot',
            ),
            SizedBox(height: 16),
            _ProductCard(
              name: 'Linea H300',
              kind: 'Trusquin',
              photo: 'assets/products/h300.jpg',
              reach: 'Bientot',
              ratio: 2 / 3,
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard(
      {required this.name,
      required this.kind,
      required this.photo,
      required this.reach,
      this.ratio = 1.5});

  final String name, kind, photo, reach;
  final double ratio;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AspectRatio(
      aspectRatio: ratio,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          color: const Color(0xFF081022),
          boxShadow: [
            BoxShadow(color: kLineaBlue.withValues(alpha: 0.22), blurRadius: 26)
          ],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: kLineaLightBlue.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          // the scene: the caliper floating over a rocky, Mars-like ground under a starry sky
          Positioned.fill(child: Image.asset(photo, fit: BoxFit.cover)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: name,
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w800)),
                    TextSpan(
                        text: '  $kind',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w500)),
                  ]),
                  style: const TextStyle(
                      color: Colors.white,
                      shadows: [Shadow(blurRadius: 8, color: Colors.black87)]),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      border: Border.all(
                          color: kLineaLightBlue.withValues(alpha: 0.5)),
                      borderRadius: BorderRadius.circular(20)),
                  child: Text(reach,
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
