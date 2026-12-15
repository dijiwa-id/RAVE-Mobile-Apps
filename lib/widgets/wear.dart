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
  cracks(600, 41),

  /// Karat: gumpalan oksida tembaga/cokelat yang kabur, bintik karat jingga, lubang korosi gelap, dan sedikit
  /// patina hijau-tembaga. Alfa rendah (≤ .24) → teks/kontrol di atasnya tetap kontras.
  rust(360, 53),

  /// Bintik karat halus saja (tanpa gumpalan) untuk permukaan kecil seperti tuts.
  rustFine(200, 61);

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
        _cracks(c, r, roots: 16, steps: (3, 9), step: 2.2, width: 0.5, edge: 0.3, edgeShift: 0.5, core: 0.62, halo: false);
      case Grunge.cracks:
        _cracks(c, r, roots: 7, steps: (10, 34), step: 4.4, width: 0.6, edge: 0.22, edgeShift: 0.7, core: 0.78, halo: true);
      case Grunge.rust:
        _rust(c, r, blotches: 6, specks: 260, pits: 160, verdigris: 22);
      case Grunge.rustFine:
        _rust(c, r, blotches: 0, specks: 90, pits: 40, verdigris: 0);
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

  /// Palet oksida besi (gelap → jingga) dan patina tembaga.
  static const _oxide = rustOxide;
  static const _verdigris = Color(0xFF4F8A78);

  /// Karat: [blotches] bercak tak beraturan ([paintRustPatch]) yang dijaga di dalam ubin, [specks] bintik jingga,
  /// [pits] lubang korosi gelap yang mengumpul dekat bercak, [verdigris] bintik patina. Bintik dibungkus (tanpa jahitan).
  void _rust(Canvas c, Random r, {required int blotches, required int specks, required int pits, required int verdigris}) {
    final centers = <Offset>[];
    for (var i = 0; i < blotches; i++) {
      final spread = 9 + r.nextDouble() * 14;
      final m = spread * 2.6;
      final o = Offset(m + r.nextDouble() * (tile - 2 * m), m + r.nextDouble() * (tile - 2 * m));
      centers.add(o);
      paintRustPatch(c, r, o, spread, alpha: 0.85);
    }
    double gauss() => (r.nextDouble() + r.nextDouble() + r.nextDouble() - 1.5) / 1.5;
    Offset near() => centers.isNotEmpty && r.nextDouble() < 0.55
        ? centers[r.nextInt(centers.length)] + Offset(gauss() * 30, gauss() * 22)
        : Offset(r.nextDouble() * tile, r.nextDouble() * tile);
    final sp = Paint();
    void dots(int n, double r0, double r1, Color Function() color) {
      for (var i = 0; i < n; i++) {
        final at = near(), rad = r0 + r.nextDouble() * (r1 - r0);
        sp.color = color();
        _wrap(c, Rect.fromCircle(center: at, radius: rad), (s) => c.drawCircle(at + s, rad, sp));
      }
    }

    dots(specks, 0.3, 1.1, () => _oxide[1 + r.nextInt(3)].withValues(alpha: 0.10 + r.nextDouble() * 0.16));
    dots(pits, 0.25, 0.8, () => Color.fromRGBO(20, 8, 2, 0.2 + r.nextDouble() * 0.18));
    dots(verdigris, 0.4, 1.5, () => _verdigris.withValues(alpha: 0.08 + r.nextDouble() * 0.1));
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
  // Oksidasi: kepala kusam kecokelatan di sisi kanan-bawah + cincin karat di celah lubang.
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = const RadialGradient(center: Alignment(0.45, 0.5), radius: 0.9, colors: [Color(0x559C4A1A), Color(0x1F7A2E0E), Color(0x00000000)])
          .createShader(Rect.fromCircle(center: c, radius: r)),
  );
  canvas.drawCircle(c, r * 1.1, Paint()..style = PaintingStyle.stroke..strokeWidth = r * 0.22..color = const Color(0x407A2E0E));
  final cross = Paint()
    ..strokeWidth = r * 0.25
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xFF2A2A2E);
  final a = r * 0.58;
  canvas.drawLine(c - Offset(a, 0), c + Offset(a, 0), cross);
  canvas.drawLine(c - Offset(0, a), c + Offset(0, a), cross);
}

/// Palet oksida besi (gelap → jingga).
const rustOxide = [Color(0xFF5A2410), Color(0xFF7A2E0E), Color(0xFF9C4A1A), Color(0xFFB5651D)];

/// Satu bercak karat tak beraturan di [o]: jalan acak bergumpal (inti gelap, tepi jingga), serpih kecil, lubang
/// korosi. [spread] ≈ jari-jari bercak (dp); [alpha] meredam seluruh bercak.
void paintRustPatch(Canvas c, Random r, Offset o, double spread, {double alpha = 1}) {
  final blur = const MaskFilter.blur(BlurStyle.normal, 1.1);
  final p = Paint()..maskFilter = blur;
  var at = o;
  var ang = r.nextDouble() * 2 * pi;
  final n = 16 + r.nextInt(18);
  final trail = <Offset>[];
  for (var k = 0; k < n; k++) {
    ang += (r.nextDouble() - 0.5) * 1.6;
    at += Offset.fromDirection(ang, spread * (0.12 + r.nextDouble() * 0.22));
    if ((at - o).distance > spread * 1.8) at = o + (at - o) * 0.5;
    trail.add(at);
    for (var j = 0; j < 3; j++) {
      final d = Offset((r.nextDouble() - 0.5) * spread * 0.5, (r.nextDouble() - 0.5) * spread * 0.4);
      final rad = 0.8 + r.nextDouble() * spread * 0.2;
      final core = (at + d - o).distance < spread * 0.6;
      p.color = rustOxide[core ? r.nextInt(2) : 1 + r.nextInt(3)].withValues(alpha: (0.07 + r.nextDouble() * 0.13) * alpha);
      c.drawCircle(at + d, rad, p);
    }
  }
  // Serpih: poligon kecil bersudut tajam (cat/oksida mengelupas) di sekitar bercak.
  final flake = Paint();
  for (var k = 0; k < 5 + r.nextInt(6); k++) {
    final ctr = trail[r.nextInt(trail.length)] + Offset((r.nextDouble() - 0.5) * spread, (r.nextDouble() - 0.5) * spread);
    final pts = [for (var v = 0; v < 4 + r.nextInt(3); v++) ctr + Offset.fromDirection(v * 1.3 + r.nextDouble(), 0.6 + r.nextDouble() * 2.2)];
    flake.color = rustOxide[2 + r.nextInt(2)].withValues(alpha: (0.14 + r.nextDouble() * 0.16) * alpha);
    c.drawPath(Path()..addPolygon(pts, true), flake);
  }
  final pit = Paint();
  for (var k = 0; k < 10 + r.nextInt(10); k++) {
    final ctr = trail[r.nextInt(trail.length)];
    pit.color = Color.fromRGBO(18, 7, 2, (0.22 + r.nextDouble() * 0.2) * alpha);
    c.drawCircle(ctr + Offset((r.nextDouble() - 0.5) * 4, (r.nextDouble() - 0.5) * 4), 0.3 + r.nextDouble() * 0.7, pit);
  }
}

/// Karat kuat untuk muka tuts logam: korosi merembes dari tepi (bayangan dalam oksida), bercak karat di sudut/tepi,
/// bintik oksida jingga. Tengah muka (ikon) dibiarkan relatif bersih → ikon tetap kontras. [seed] = pola per tuts.
void paintKeyRust(Canvas canvas, Rect rect, int seed, {double amount = 1}) {
  if (amount <= 0) return;
  final r = Random(seed * 7919 + 13);
  canvas.save();
  canvas.clipRect(rect);
  paintInsetShadow(canvas, RRect.fromRectXY(rect, 0, 0), color: Color.fromRGBO(122, 46, 14, 0.7 * amount), blur: min(rect.shortestSide * 0.22, 9));
  paintInsetShadow(canvas, RRect.fromRectXY(rect, 0, 0), color: Color.fromRGBO(181, 101, 29, 0.35 * amount), blur: 2);
  double toEdge() {
    final t = pow(r.nextDouble(), 2.4) * 0.3;
    return r.nextBool() ? t : 1 - t;
  }

  for (var i = 0; i < 4 + r.nextInt(3); i++) {
    final horizontal = r.nextBool();
    final at = Offset(
      rect.left + (horizontal ? r.nextDouble() : toEdge()) * rect.width,
      rect.top + (horizontal ? toEdge() : r.nextDouble()) * rect.height,
    );
    paintRustPatch(canvas, r, at, rect.shortestSide * (0.14 + r.nextDouble() * 0.14), alpha: 2.6 * amount);
  }
  final sp = Paint();
  for (var i = 0; i < 26; i++) {
    final at = Offset(rect.left + toEdge() * rect.width, rect.top + r.nextDouble() * rect.height);
    sp.color = rustOxide[2 + r.nextInt(2)].withValues(alpha: (0.3 + r.nextDouble() * 0.35) * amount);
    canvas.drawCircle(at, 0.4 + r.nextDouble() * 0.9, sp);
  }
  canvas.restore();
}

/// Lapis karat tuts (statis, punya lapisan cat sendiri sehingga gerak tuts tidak menggambar ulang bercak).
class KeyRust extends StatelessWidget {
  const KeyRust({super.key, required this.seed, this.amount = 1});
  final int seed;
  final double amount;
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: _KeyRustPainter(seed, amount))),
      );
}

class _KeyRustPainter extends CustomPainter {
  const _KeyRustPainter(this.seed, this.amount);
  final int seed;
  final double amount;
  @override
  void paint(Canvas canvas, Size size) => paintKeyRust(canvas, Offset.zero & size, seed, amount: amount);
  @override
  bool shouldRepaint(_KeyRustPainter old) => old.seed != seed || old.amount != amount;
}

/// Patina vintage halus untuk latar (pemutar, onboarding, splash): butir film, baret film vertikal tipis, dan
/// vinyet — tanpa karat (karat kuat hanya di tuts pemutar). Statis & di-cache ([RepaintBoundary]).
class Patina extends StatelessWidget {
  const Patina({super.key, this.light = false, this.seed = 5});
  final bool light;
  final int seed;
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: PatinaPainter(light: light, seed: seed))),
      );
}

class PatinaPainter extends CustomPainter {
  const PatinaPainter({this.light = false, this.seed = 5});
  final bool light;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = Random(seed);
    Grunge.grain.paint(canvas, rect, shift: Offset(13.0 * seed, 7.0 * seed));
    // Baret film: garis vertikal panjang yang sangat tipis.
    for (var i = 0; i < 5; i++) {
      final x = r.nextDouble() * size.width, y0 = r.nextDouble() * size.height * 0.5, len = size.height * (0.2 + r.nextDouble() * 0.5);
      canvas.drawLine(
        Offset(x, y0),
        Offset(x + (r.nextDouble() - 0.5) * 6, y0 + len),
        Paint()
          ..strokeWidth = 0.6
          ..color = light ? const Color(0x1A3C2D14) : const Color(0x14FFFFFF),
      );
    }
    // Vinyet.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(radius: 0.95, colors: [const Color(0x00000000), light ? const Color(0x263C2D14) : const Color(0x73000000)], stops: const [0.55, 1])
            .createShader(rect),
    );
  }

  @override
  bool shouldRepaint(PatinaPainter old) => old.light != light || old.seed != seed;
}
