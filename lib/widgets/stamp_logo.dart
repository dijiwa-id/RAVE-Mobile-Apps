import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Logo resmi RAVE (`assets/brand/rave-logo*.webp`) dengan aus cap stempel: tinta tidak rata, lubang bintik,
/// dan goresan tipis — seperti dicap di atas pelat logam berkarat. Varian mengikuti tema APLIKASI
/// ([DarkZone.appColors]): huruf putih untuk latar gelap, huruf gelap untuk latar krem. [light] memaksa varian.
class StampLogo extends StatelessWidget {
  const StampLogo({super.key, required this.width, this.light, this.worn});
  final double width;
  final bool? light;

  /// false → logo bersih tanpa topeng aus. Bawaan: aus hanya bila lebar ≥ 200 dp (di ukuran kecil bintik & bercak
  /// tinta membuat huruf tampak abu-abu/kotor).
  final bool? worn;

  /// Rasio aset logo (420 × 246).
  static const aspect = 420 / 246;

  static const dark = 'assets/brand/rave-logo.webp', onLight = 'assets/brand/rave-logo-dark.webp';

  @override
  Widget build(BuildContext context) {
    final isLight = light ?? DarkZone.appColors(context).isLight;
    final img = Image.asset(isLight ? onLight : dark, width: width, height: width / aspect, fit: BoxFit.contain, excludeFromSemantics: true, gaplessPlayback: true);
    return Semantics(
      image: true,
      label: 'RAVE',
      child: (worn ?? width >= 200) ? ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: StampMask.shader, child: img) : img,
    );
  }
}

/// Topeng aus cap: putih penuh dengan lubang bintik (alfa 0), bercak tinta tipis (alfa sebagian), dan goresan.
/// Dibangkitkan sekali dari benih tetap lalu disimpan sebagai gambar.
abstract final class StampMask {
  static const _w = 420, _h = 246;
  static ui.Image? _image;

  static ui.Image get image => _image ??= _build();

  static ui.Image _build() {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, Rect.fromLTWH(0, 0, _w.toDouble(), _h.toDouble()));
    final r = Random(97);
    c.drawRect(Rect.fromLTWH(0, 0, _w.toDouble(), _h.toDouble()), Paint()..color = const Color(0xFFFFFFFF));
    final clear = Paint()..blendMode = BlendMode.dstOut;
    // Bercak tinta tipis: daerah lebar yang tintanya kurang (alfa sebagian, tepi kabur).
    for (var i = 0; i < 7; i++) {
      final at = Offset(r.nextDouble() * _w, r.nextDouble() * _h);
      c.drawOval(
        Rect.fromCenter(center: at, width: 30 + r.nextDouble() * 70, height: 14 + r.nextDouble() * 30),
        Paint()
          ..blendMode = BlendMode.dstOut
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9)
          ..color = Color.fromRGBO(0, 0, 0, 0.18 + r.nextDouble() * 0.2),
      );
    }
    // Lubang bintik: titik kecil tanpa tinta, mengumpul seperti pori logam.
    for (var i = 0; i < 520; i++) {
      final at = Offset(r.nextDouble() * _w, r.nextDouble() * _h);
      c.drawCircle(at, 0.4 + pow(r.nextDouble(), 3) * 2.6, clear..color = Color.fromRGBO(0, 0, 0, 0.55 + r.nextDouble() * 0.45));
    }
    // Goresan: garis tipis miring yang mengikis tinta.
    for (var i = 0; i < 16; i++) {
      final a = Offset(r.nextDouble() * _w, r.nextDouble() * _h);
      final b = a + Offset.fromDirection(-0.5 + r.nextDouble() * 0.5, 14 + r.nextDouble() * 60);
      c.drawLine(
        a,
        b,
        Paint()
          ..blendMode = BlendMode.dstOut
          ..strokeWidth = 0.6 + r.nextDouble() * 1.1
          ..strokeCap = StrokeCap.round
          ..color = Color.fromRGBO(0, 0, 0, 0.5 + r.nextDouble() * 0.4),
      );
    }
    return rec.endRecording().toImageSync(_w, _h);
  }

  /// Shader topeng direntang ke [bounds] (untuk [ShaderMask]).
  static Shader shader(Rect bounds) {
    final m = Float64List(16)
      ..[0] = bounds.width / _w
      ..[5] = bounds.height / _h
      ..[10] = 1
      ..[15] = 1;
    return ImageShader(image, TileMode.clamp, TileMode.clamp, m);
  }
}
