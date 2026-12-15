import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/theme.dart';
import '../widgets/motion.dart';

/*
 * SPESIFIKASI BERSAMA dengan RAVE Desktop (`src/components/Splash.tsx`) — ubah di KEDUA tempat agar tetap identik:
 * waktu, kurva, fisika piringan, cincin equalizer, proporsi (logo 92 % piringan; cincin 142 %), dan aset
 * `rave-vinyl.webp` + `rave-logo-xl.webp`.
 */
const _autoS = 3.0; // tanpa interaksi: masuk sendiri
const _idleS = 1.8; // setelah piringan dilepas: beri waktu melihatnya berputar
const _bars = 72;

/// Putaran diam 33⅓ RPM (rad/dtk).
const _cruise = 33.333 / 60 * 2 * pi;

double _span(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _outCubic(double x) => 1 - pow(1 - x, 3).toDouble();
double _outBack(double x) => 1 + 2.70158 * pow(x - 1, 3) + 1.70158 * pow(x - 1, 2);

/// Splash pembuka RAVE — logo + piringan khas RAVE, identik dengan desktop. Piringan berputar masuk, logo resmi jatuh &
/// memantul di atasnya. Interaktif: putar piringan dengan jari = scratch (pita penanda mustard memperlihatkan
/// putarannya, dengan haptik), dilepas = meluncur lalu kembali ke 33⅓ RPM; cincin equalizer tenang saat diam & melonjak
/// saat diputar. Masuk otomatis ±3 dtk, menunggu selama piringan dimainkan; ketuk → langsung masuk.
/// Kurangi gerakan → komposisi akhir diam sebentar.
class Splash extends StatefulWidget {
  const Splash({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<Splash> createState() => SplashState();
}

@visibleForTesting
class SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _frame = ValueNotifier<int>(0);
  bool _started = false, _done = false, _still = false;
  Duration _last = Duration.zero;

  /// Jam animasi (dtk) dengan dt terjepit → jeda saat aplikasi memuat tidak melompati gerak.
  double s = 0;
  double angle = -4, vel = _cruise, energy = 0;
  double _until = _autoS;
  Offset _aim = Offset.zero, _look = Offset.zero;

  // Jari yang memegang piringan.
  int? _pointer;
  double _a = 0, _moved = 0, _notch = 0;
  Duration _at = Duration.zero;
  double _held = 0; // dtk sejak gerakan terakhir

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _still = RaveMotion.reduced(context);
    if (_still) {
      s = 10;
      angle = 0;
      Future<void>.delayed(const Duration(milliseconds: 1200), _finish);
    } else {
      _ticker.start();
    }
    HapticFeedback.lightImpact();
  }

  void _finish() {
    if (_done || !mounted) return;
    _done = true;
    widget.onDone();
  }

  void _tick(Duration now) {
    final dt = min((now - _last).inMicroseconds / 1e6, 0.05);
    _last = now;
    s += dt;
    if (_pointer != null) {
      _held += dt;
      if (_held > 0.06) vel *= exp(-14 * dt); // ditahan diam → piringan berhenti
    } else {
      vel += (_cruise - vel) * (1 - exp(-1.7 * dt));
      angle += vel * dt;
    }
    final spin = ((vel.abs() - _cruise) / 16).clamp(0.0, 1.0);
    energy += (spin - energy) * (1 - exp(-(spin > energy ? 18 : 4) * dt));
    _look += (_aim - _look) * (1 - exp(-7 * dt));
    _frame.value++;
    // Server masih dipilih? Piringan tetap bisa dimainkan sampai layar berganti.
    if (_pointer == null && s >= _until) _finish();
    if (_done && !RaveMotion.infinite) _ticker.stop();
  }

  (double, bool) _polar(Offset p, Offset c, double r) {
    final d = p - c;
    return (d.direction, d.distance <= r);
  }

  void _lookAt(Offset p, Size z) => _aim = Offset(p.dx / z.width * 2 - 1, p.dy / z.height * 2 - 1);

  void _down(PointerDownEvent e, Offset c, double r) {
    if (_still || _pointer != null) return;
    final (a, inside) = _polar(e.localPosition, c, r);
    if (!inside) return;
    _pointer = e.pointer;
    _a = a;
    _at = e.timeStamp;
    _moved = _held = _notch = 0;
    vel = 0;
    HapticFeedback.selectionClick();
  }

  void _move(PointerMoveEvent e, Offset c, double r, Size z) {
    if (e.pointer != _pointer) return;
    _lookAt(e.localPosition, z);
    final (a, _) = _polar(e.localPosition, c, r);
    var d = a - _a;
    if (d > pi) d -= 2 * pi;
    if (d < -pi) d += 2 * pi;
    final dt = max((e.timeStamp - _at).inMicroseconds / 1e6, 0.004);
    angle += d;
    vel += ((d / dt).clamp(-32.0, 32.0) - vel) * 0.45;
    _a = a;
    _at = e.timeStamp;
    _held = 0;
    _moved += d.abs();
    // Gerigi halus di jari setiap ±20° putaran.
    _notch += d.abs();
    if (_notch > 0.35) {
      _notch = 0;
      HapticFeedback.selectionClick();
    }
  }

  // Ketuk (tanpa memutar) di mana pun → masuk; lepas setelah scratch → piringan meluncur, splash menunggu sebentar.
  void _up(PointerUpEvent e) {
    final mine = e.pointer == _pointer;
    if (_pointer != null && !mine) return;
    final played = mine && _moved >= 0.06;
    _pointer = null;
    _aim = Offset.zero;
    if (!played) return _finish();
    _until = s + _idleS;
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _aim = Offset.zero;
    _until = s + _idleS;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final z = MediaQuery.sizeOf(context);
    final d = min(z.width * 0.70, z.height * 0.60);
    final c = Offset(z.width / 2, z.height * 0.475);
    final logo = d * 0.92;
    final hint = App.of(context).s.splashHint;
    final vinyl = RepaintBoundary(child: Image.asset('assets/textures/rave-vinyl.webp', width: d, height: d, filterQuality: FilterQuality.medium, gaplessPlayback: true, excludeFromSemantics: true));
    final mark = RepaintBoundary(child: RaveLogoShadow(width: logo));
    return Scaffold(
      backgroundColor: Rave.canvas,
      body: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _down(e, c, d / 2),
        onPointerMove: (e) => _move(e, c, d / 2, z),
        onPointerUp: _up,
        onPointerCancel: _cancel,
        child: ValueListenableBuilder<int>(
          valueListenable: _frame,
          builder: (context, _, _) {
            final rise = _outCubic(_span(s, 0, 0.95));
            final fall = _span(s, 0.62, 1.25);
            final drop = fall <= 0 ? 0.0 : _outBack(fall);
            final beat = _still ? 0.0 : exp(-((s * 2) % 1) * 5) * 0.008 + energy * 0.03;
            final open = _outCubic(_span(s, 0.8, 1.5));
            return Stack(children: [
              Positioned.fill(
                child: Opacity(
                  opacity: rise,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(_look.dx * 0.07, -0.05 + _look.dy * 0.07),
                        radius: 1.18 * (1 + energy * 0.18),
                        colors: const [Rave.purple, Rave.plum, Color(0x000E0C0F)],
                        stops: const [0, 0.56, 1],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: c.dx - d / 2,
                top: c.dy - d / 2,
                width: d,
                height: d,
                child: Transform.translate(
                  offset: Offset(0, (1 - rise) * z.height * 0.62),
                  child: Opacity(
                    opacity: (rise * 1.6).clamp(0.0, 1.0),
                    child: Stack(clipBehavior: Clip.none, children: [
                      Positioned(left: -d * 0.21, top: -d * 0.21, width: d * 1.42, height: d * 1.42, child: CustomPaint(painter: _RingPainter(_still ? 0.5 : s, open, energy))),
                      Transform.rotate(angle: angle, child: vinyl),
                      const Positioned.fill(child: CustomPaint(painter: _SheenPainter())),
                      Positioned(
                        left: d * 0.04,
                        top: (d - logo / RaveLogoShadow.aspect) / 2,
                        child: Opacity(
                          opacity: _span(s, 0.62, 0.8),
                          child: Transform.translate(
                            offset: Offset(_look.dx * d * 0.026, _look.dy * d * 0.018 - (1 - drop) * d * 0.35),
                            child: Transform.rotate(
                              angle: ((1 - drop) * -9 + (vel - _cruise).clamp(-20.0, 20.0) * 0.12) * pi / 180,
                              child: Transform.scale(scale: 1 + beat, child: mark),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: MediaQuery.paddingOf(context).bottom + 28,
                child: Opacity(
                  opacity: _span(s, 1.3, 1.8),
                  child: Text(hint.toUpperCase(), textAlign: TextAlign.center, style: Rave.label(size: 10.5, color: Rave.paper.withValues(alpha: 0.6))),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

/// Cincin equalizer mengelilingi piringan: ungu & rendah saat tenang, memanjang ke mustard saat piringan diputar.
class _RingPainter extends CustomPainter {
  const _RingPainter(this.time, this.open, this.energy);
  final double time, open, energy;
  @override
  void paint(Canvas canvas, Size size) {
    if (open <= 0) return;
    final c = size.center(Offset.zero), half = size.width / 2;
    final r0 = half / 1.42 * 1.045, room = half - r0;
    final kick = exp(-((time * 2) % 1) * 5); // 120 BPM
    final p = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = max(1.5, 2 * pi * r0 / _bars * 0.3);
    for (var i = 0; i < _bars; i++) {
      final u = i / _bars;
      final w = sin(u * pi * 6 + time * 2.1) * 0.5 + sin(u * pi * 14 - time * 3.3) * 0.3 + sin(u * pi * 34 + time * 6.2) * 0.2;
      final h = (0.05 + 0.10 * (w * 0.5 + 0.5) + 0.07 * kick * (0.5 + 0.5 * w) + energy * (0.32 + 0.5 * w.abs())).clamp(0.04, 1.0) * open;
      final k = ((h - 0.1) * 2.2).clamp(0.0, 1.0);
      final dir = Offset.fromDirection(u * 2 * pi - pi / 2);
      p.color = Color.lerp(Rave.purpleSoft, Rave.mustard, k)!.withValues(alpha: open * (0.55 + 0.45 * k));
      canvas.drawLine(c + dir * r0, c + dir * (r0 + room * h), p);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.time != time || old.open != open || old.energy != energy;
}

/// Kilau lampu diam di atas piringan → putaran terbaca (sudut & warna sama dengan VINYL_SHEEN desktop).
class _SheenPainter extends CustomPainter {
  const _SheenPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    const deg = [0.0, 18.0, 42.0, 60.0, 180.0, 198.0, 222.0, 240.0, 360.0];
    const a = [0.0, 0.17, 0.035, 0.0, 0.0, 0.12, 0.025, 0.0, 0.0];
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(rect)
        ..addOval(Rect.fromCircle(center: rect.center, radius: size.width * 0.244)),
      Paint()
        ..shader = SweepGradient(
          colors: [for (final v in a) Color.fromRGBO(255, 232, 200, v)],
          stops: [for (final v in deg) v / 360],
          transform: const GradientRotation(25 * pi / 180),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SheenPainter old) => false;
}

/// Logo resmi + bayangan sablon (offset keras) seperti elemen RAVE lain.
class RaveLogoShadow extends StatelessWidget {
  const RaveLogoShadow({super.key, required this.width});
  final double width;

  /// Lebar / tinggi logo.
  static const aspect = 420 / 246;

  @override
  Widget build(BuildContext context) {
    Widget img({Color? color, String? label}) => Image.asset(
          'assets/brand/rave-logo-xl.webp',
          width: width,
          height: width / aspect,
          color: color,
          filterQuality: FilterQuality.medium,
          semanticLabel: label,
          excludeFromSemantics: label == null,
        );
    final d = (width * 0.016).clamp(2.0, 6.0);
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(left: d, top: d, child: img(color: Rave.shadow)),
      img(label: 'RAVE'),
    ]);
  }
}
