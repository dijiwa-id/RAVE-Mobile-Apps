import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Tekstur aus tipis bergaya tape deck vintage — padanan Dart dari `apps/web/src/assets/grunge/*.svg`.
///
/// Tiap tekstur dibangkitkan SEKALI dari `Random` berbenih tetap (hasil selalu sama), direkam ke [ui.Picture], lalu
/// diulang seperti `background-repeat` CSS. Pemakai melukisnya di lapis statis ([Wear] = [RepaintBoundary]) sehingga
/// animasi di sekitarnya (spektrum, piringan, tuts) tidak memicu cat ulang tekstur.
enum Grunge {
  /// Bintik mikro terang/gelap (alfa .025–.08) — `grain-fine.svg`.
  grain(160, 11),

  /// Baret putih tipis & pendek yang jarang (alfa .05–.12) — `scratch-fine.svg`.
  scratch(180, 23),

  /// Retak rambut runcing untuk tuts: inti gelap + tepi terang bergeser — `key-cracks.svg`.
  keyCracks(240, 37),

  /// Retak rambut lebih panjang dengan pendar putih samar (plastik "stress-whitening") — `cracks.svg`.
  cracks(600, 41);

  const Grunge(this.tile, this._seed);

  /// Ukuran ubin (dp) — sama dengan ukuran latar CSS di web.
  final double tile;
  final int _seed;

  static final _pictures = <Grunge, ui.Picture>{};

  /// Rekaman ubin, dibuat saat pertama dipakai lalu disimpan selama aplikasi hidup.
  ui.Picture get picture => _pictures[this] ??= _record();

  ui.Picture _record() {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, Offset.zero & Size.square(tile));
    final r = Random(_seed);
    switch (this) {
      case Grunge.grain:
        final p = Paint();
        for (var i = 0; i < 900; i++) {
          final at = Offset(r.nextDouble() * tile, r.nextDouble() * tile), radius = 0.25 + r.nextDouble() * 0.4;
          final v = r.nextBool() ? 255 : 0;
          c.drawCircle(at, radius, p..color = Color.fromRGBO(v, v, v, 0.025 + r.nextDouble() * 0.055));
        }
      case Grunge.scratch:
        for (var i = 0; i < 20; i++) {
          final a = Offset(r.nextDouble() * tile, r.nextDouble() * tile);
          final len = 4 + r.nextDouble() * 10, ang = -0.4 + r.nextDouble() * 0.65;
          final b = a + Offset.fromDirection(ang, len);
          final p = Paint()
            ..strokeWidth = 0.3 + r.nextDouble() * 0.2
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.05 + r.nextDouble() * 0.07);
          _wrap(c, Rect.fromPoints(a, b), (s) => c.drawLine(a + s, b + s, p));
        }
      case Grunge.keyCracks:
        _cracks(c, r, roots: 16, steps: (3, 9), step: 2.2, width: 0.5, edge: 0.10, edgeShift: 0.5, core: 0.17, halo: false);
      case Grunge.cracks:
        _cracks(c, r, roots: 7, steps: (10, 34), step: 4.4, width: 0.6, edge: 0.09, edgeShift: 0.7, core: 0.26, halo: true);
    }
    return rec.endRecording();
  }

  /// Gambar ulang bentuk yang melewati tepi ubin di sisi seberang → ubin menyambung tanpa jahitan.
  void _wrap(Canvas c, Rect bounds, void Function(Offset shift) draw) {
    final xs = [0.0, if (bounds.left < 0) tile, if (bounds.right > tile) -tile];
    final ys = [0.0, if (bounds.top < 0) tile, if (bounds.bottom > tile) -tile];
    for (final x in xs) {
      for (final y in ys) {
        draw(Offset(x, y));
      }
    }
  }

  /// Retak rambut: jalan acak bercabang, tiap ruas makin tipis ke ujung. Urutan lapis sama dengan SVG web:
  /// pendar kabur (opsional) → tepi terang bergeser → inti gelap.
  void _cracks(
    Canvas c,
    Random r, {
    required int roots,
    required (int, int) steps,
    required double step,
    required double width,
    required double edge,
    required double edgeShift,
    required double core,
    required bool halo,
  }) {
    final segs = <(List<Offset>, double)>[];
    void walk(Offset p, double ang, int n, double w0, int depth) {
      final pts = [p];
      for (var i = 0; i < n; i++) {
        ang += (r.nextDouble() - 0.5) * 0.7;
        pts.add(pts.last + Offset.fromDirection(ang, step * (0.6 + r.nextDouble() * 0.8)));
        if (depth > 0 && i > 1 && r.nextDouble() < 0.12) {
          walk(pts.last, ang + (r.nextBool() ? 1 : -1) * (0.5 + r.nextDouble() * 0.6), max(2, (n - i) ~/ 2), w0 * 0.65, depth - 1);
        }
      }
      // Ruas 3 titik dengan lebar menurun linear (ujung retak meruncing).
      for (var k = 0; k + 1 < pts.length; k += 3) {
        segs.add((pts.sublist(k, min(k + 4, pts.length)), max(0.15, w0 * (1 - k / pts.length))));
      }
    }

    for (var i = 0; i < roots; i++) {
      walk(Offset(r.nextDouble() * tile, r.nextDouble() * tile), r.nextDouble() * 2 * pi, steps.$1 + r.nextInt(steps.$2 - steps.$1), width, 2);
    }
    Paint stroke(Color color, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = w
      ..color = color;
    void each(void Function(Path path, double w) draw) {
      for (final (pts, w) in segs) {
        final path = Path()..addPolygon(pts, false);
        final b = path.getBounds();
        _wrap(c, b, (s) => draw(path.shift(s), w));
      }
    }

    if (halo) {
      final blur = MaskFilter.blur(BlurStyle.normal, 1.1);
      each((p, w) => c.drawPath(p, stroke(const Color(0x12FFFFFF), w * 4.3)..maskFilter = blur));
    }
    final light = Color.fromRGBO(255, 255, 255, edge), dark = Color.fromRGBO(0, 0, 0, core);
    each((p, w) => c.drawPath(p.shift(Offset(edgeShift, edgeShift)), stroke(light, w * 0.6)));
    each((p, w) => c.drawPath(p, stroke(dark, w)));
  }

  /// Lukis ubin berulang menutupi [rect] (terpotong ke [rect]); [shift] = `background-position` (pola tiap aset beda),
  /// [opacity] < 1 meredam seluruh lapis.
  void paint(Canvas canvas, Rect rect, {Offset shift = Offset.zero, double opacity = 1}) {
    final pic = picture;
    final x0 = rect.left + (shift.dx % tile) - tile, y0 = rect.top + (shift.dy % tile) - tile;
    canvas.save();
    canvas.clipRect(rect);
    if (opacity < 1) canvas.saveLayer(rect, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    for (var y = y0; y < rect.bottom; y += tile) {
      for (var x = x0; x < rect.right; x += tile) {
        canvas.save();
        canvas.translate(x, y);
        canvas.drawPicture(pic);
        canvas.restore();
      }
    }
    if (opacity < 1) canvas.restore();
    canvas.restore();
  }
}

/// Bayangan dalam (CSS `box-shadow: inset`): warna merembes dari tepi [shape] ke dalam, digeser [offset].
/// [blur] 0 → garis tajam (mis. kilau tepi atas 1 dp).
void paintInsetShadow(Canvas canvas, RRect shape, {required Color color, required double blur, Offset offset = Offset.zero}) {
  canvas.save();
  canvas.clipRRect(shape);
  final ring = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(shape.outerRect.inflate(blur * 2 + offset.distance))
    ..addRRect(shape.shift(offset));
  canvas.drawPath(ring, Paint()..color = color..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur / 2) : null);
  canvas.restore();
}

/// Lapis aus statis di atas permukaan plastik: tekstur [layers] (bawah → atas), bergeser [shift], plus endapan
/// kotoran di tepi ([soot] = warna bayangan dalam). Tidak menangkap sentuhan dan punya lapisan cat sendiri.
class Wear extends StatelessWidget {
  const Wear({super.key, this.layers = const [Grunge.grain, Grunge.scratch], this.shift = Offset.zero, this.soot = const Color(0x00000000)});
  final List<Grunge> layers;
  final Offset shift;
  final Color soot;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: WearPainter(layers: layers, shift: shift, soot: soot))),
      );
}

class WearPainter extends CustomPainter {
  const WearPainter({required this.layers, this.shift = Offset.zero, this.soot = const Color(0x00000000)});
  final List<Grunge> layers;
  final Offset shift;
  final Color soot;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    for (final g in layers) {
      g.paint(canvas, rect, shift: shift);
    }
    if (soot.a > 0) paintInsetShadow(canvas, RRect.fromRectXY(rect, 0, 0), color: soot, blur: 4);
  }

  @override
  bool shouldRepaint(WearPainter old) => old.shift != shift || old.soot != soot || !listEquals(old.layers, layers);
}

/// Aus tipis untuk ilustrasi (padanan `components/fan/Wear.tsx` web): butir mikro, debu mengendap di tepi, baret halus,
/// retak rambut samar, dan tepi plastik yang terkikis di beberapa bagian. Dilukis di atas permukaan [shape]
/// (koordinat ilustrasi); [shift] menggeser pola agar tiap aset tidak kembar. Di area [pale] (mis. label kertas) retak
/// diredam setengah — garis gelap jauh lebih kontras di atas kertas pucat daripada di plastik gelap.
void paintWear(Canvas canvas, RRect shape, {Offset shift = Offset.zero, RRect? pale}) {
  final rect = shape.outerRect;
  canvas.save();
  canvas.clipRRect(shape);
  Grunge.grain.paint(canvas, rect, shift: shift);
  canvas.drawRRect(
    shape,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..color = const Color(0x2E0D0A07)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
  );
  Grunge.scratch.paint(canvas, rect, shift: shift);
  void cracks(double opacity, [Path? clip]) {
    canvas.save();
    if (clip != null) canvas.clipPath(clip);
    Grunge.cracks.paint(canvas, rect, shift: shift * 0.6, opacity: opacity);
    canvas.restore();
  }

  if (pale == null) {
    cracks(0.55);
  } else {
    cracks(0.55, Path.combine(PathOperation.difference, Path()..addRect(rect), Path()..addRRect(pale)));
    cracks(0.27, Path()..addRRect(pale));
  }
  canvas.restore();
  // Tepi terkikis: garis putus-putus tidak beraturan di sisi dalam bingkai.
  const dash = [16.0, 11.0, 4.0, 27.0, 9.0, 18.0, 2.0, 31.0];
  final chip = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..strokeCap = StrokeCap.round
    ..color = const Color(0x2ED9D2C4);
  final period = dash.fold(0.0, (a, b) => a + b);
  for (final m in (Path()..addRRect(shape.deflate(1))).computeMetrics()) {
    var d = shift.distance % period, i = 0;
    while (d < m.length) {
      final len = dash[i % dash.length];
      if (i.isEven) canvas.drawPath(m.extractPath(d, min(d + len, m.length)), chip);
      d += len;
      i++;
    }
  }
}

/// Sekrup Phillips logam (cangkang kaset, pelat deck): lubang gelap, kepala berkilau kiri-atas, alur silang.
/// [r] = jari-jari kepala.
void paintScrew(Canvas canvas, Offset c, double r) {
  canvas.drawCircle(c, r * 1.23, Paint()..color = const Color(0xFF0B0A0D));
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = const RadialGradient(center: Alignment(-0.3, -0.4), radius: 0.75, colors: [Color(0xFFF4F4F4), Color(0xFFA9A9AD), Color(0xFF4C4C52)], stops: [0, 0.45, 1])
          .createShader(Rect.fromCircle(center: c, radius: r)),
  );
  final cross = Paint()
    ..strokeWidth = r * 0.25
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xFF2A2A2E);
  final a = r * 0.58;
  canvas.drawLine(c - Offset(a, 0), c + Offset(a, 0), cross);
  canvas.drawLine(c - Offset(0, a), c + Offset(0, a), cross);
}
