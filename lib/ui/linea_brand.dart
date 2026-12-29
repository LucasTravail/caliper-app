import 'package:flutter/material.dart';

/// Colours of the Linea label (taken from the SVG of the caliper's front label).
const Color kLineaBlue = Color(0xFF2F8CFF);
const Color kLineaLightBlue = Color(0xFF74B8FF);
const Color kLineaBlack = Color(0xFF101114);
const Color kLineaWhite = Color(0xFFF4F7FB);

/// The three bars of the Linea logo, drawn from the label's own paths (viewBox 5.7 x 4).
class LineaMark extends StatelessWidget {
  const LineaMark({super.key, this.height = 24});

  final double height;

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size(height * 5.7 / 4, height), painter: const LineaMarkPainter());
}

class LineaMarkPainter extends CustomPainter {
  const LineaMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 5.7;
    canvas.save();
    canvas.scale(s);
    final blue = Paint()..color = kLineaBlue;
    final light = Paint()..color = kLineaLightBlue;
    canvas.drawPath(
        Path()
          ..moveTo(0, 0)
          ..lineTo(5.7, 0)
          ..lineTo(4.8, 0.8)
          ..lineTo(0.9, 0.8)
          ..close(),
        blue);
    canvas.drawPath(
        Path()
          ..moveTo(0.9, 1.6)
          ..lineTo(4.9, 1.6)
          ..lineTo(4.1, 2.4)
          ..lineTo(0.1, 2.4)
          ..close(),
        light);
    canvas.drawPath(
        Path()
          ..moveTo(0, 3.2)
          ..lineTo(5.7, 3.2)
          ..lineTo(4.8, 4)
          ..lineTo(0.9, 4)
          ..close(),
        blue);
    canvas.restore();
  }

  @override
  bool shouldRepaint(LineaMarkPainter old) => false;
}

/// The logo: the bars, "LINEA" in wide white capitals and, small and blue, the model.
class LineaLogo extends StatelessWidget {
  const LineaLogo({super.key, this.height = 30, this.model = 'MEASURE 150'});

  final double height;

  /// The small line under the name; null or empty for the name alone.
  final String? model;

  @override
  Widget build(BuildContext context) {
    final withModel = model != null && model!.isNotEmpty;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LineaMark(height: height * 0.78),
        SizedBox(width: height * 0.32),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('LINEA',
                style: TextStyle(
                    color: kLineaWhite,
                    fontSize: height * 0.56,
                    fontWeight: FontWeight.w800,
                    letterSpacing: height * 0.1,
                    height: 1.05)),
            if (withModel)
              Text(model!,
                  style: TextStyle(
                      color: kLineaBlue,
                      fontSize: height * 0.19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: height * 0.11,
                      height: 1.2)),
          ],
        ),
      ],
    );
  }
}

/// The colours of the pieces of a part shown together (the first one is the Linea blue). Orange is kept for what is selected.
const List<Color> kPartColors = [
  kLineaBlue,
  Color(0xFF2EC4A6), // teal
  Color(0xFFA78BFA), // violet
  Color(0xFFF472B6), // pink
  Color(0xFF7DD3FC), // sky
  Color(0xFF94A3B8), // slate
];
