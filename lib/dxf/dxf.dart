/// Minimal DXF (R12, ASCII) writer: LINE, CIRCLE and ARC in millimetres. Origin at the bottom-left, Y up.
sealed class DxfEntity {
  const DxfEntity();
}

class DxfLine extends DxfEntity {
  const DxfLine(this.x1, this.y1, this.x2, this.y2);

  final double x1, y1, x2, y2;
}

class DxfCircle extends DxfEntity {
  const DxfCircle(this.cx, this.cy, this.r);

  final double cx, cy, r;
}

/// Arc drawn counter-clockwise from [startDeg] to [endDeg] (degrees, DXF convention).
class DxfArc extends DxfEntity {
  const DxfArc(this.cx, this.cy, this.r, this.startDeg, this.endDeg);

  final double cx, cy, r, startDeg, endDeg;
}

String _n(double v) => v.toStringAsFixed(4);

/// The text of a DXF file holding [entities] (all on layer 0).
String writeDxf(List<DxfEntity> entities) {
  final b = StringBuffer()
    // $INSUNITS 4 = millimetres, $MEASUREMENT 1 = metric: without them SolidWorks and others may read the numbers as inches
    // (60.94 mm would then show up as 1548 mm).
    ..write(
        '0\nSECTION\n2\nHEADER\n9\n\$ACADVER\n1\nAC1009\n9\n\$INSUNITS\n70\n4\n9\n\$MEASUREMENT\n70\n1\n0\nENDSEC\n')
    ..write('0\nSECTION\n2\nENTITIES\n');
  for (final e in entities) {
    switch (e) {
      case DxfLine():
        b.write(
            '0\nLINE\n8\n0\n10\n${_n(e.x1)}\n20\n${_n(e.y1)}\n30\n0.0\n11\n${_n(e.x2)}\n21\n${_n(e.y2)}\n31\n0.0\n');
      case DxfCircle():
        b.write(
            '0\nCIRCLE\n8\n0\n10\n${_n(e.cx)}\n20\n${_n(e.cy)}\n30\n0.0\n40\n${_n(e.r)}\n');
      case DxfArc():
        b.write(
          '0\nARC\n8\n0\n10\n${_n(e.cx)}\n20\n${_n(e.cy)}\n30\n0.0\n40\n${_n(e.r)}\n50\n${_n(e.startDeg % 360)}\n51\n${_n(e.endDeg % 360)}\n',
        );
    }
  }
  b.write('0\nENDSEC\n0\nEOF\n');
  return b.toString();
}
