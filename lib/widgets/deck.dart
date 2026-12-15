import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import 'motion.dart';
import 'spectrum.dart';
import 'wear.dart';

export 'spectrum.dart' show SpectrumRepo;

/// Kontrol pemutar bergaya tape deck vintage lusuh tipis — sama dengan web (`index.css` .deck-*):
/// baki plastik gelap satu warna (butir mikro & baret halus), tombol "piano key" plastik (kilau lebar di atas,
/// retak rambut, bevel terbalik saat ditekan), PLAY mustard, LED toggle, layar LCD kaca tua fosfor mustard,
/// kenop bulat cembung, dan fader alur dalam dengan tutup plastik bergerigi.
abstract final class Deck {
  static const keyTop = Color(0xFF57545E), keyMid = Color(0xFF45424C), keyBot = Color(0xFF3A3840);
  static const hiLight = Color(0xFF8D8996), loLight = Color(0xFF1E1D22), edge = Color(0xFF0B0A0D);
  /// Plastik pelat/baki (satu warna) & celah terdalam (bingkai luar, alur fader).
  static const plate = Color(0xFF161518), deep = Color(0xFF050506);
  static const playTop = Color(0xFFFFD650), playBot = Color(0xFFD9A90F);
  static const ledOff = Color(0xFF3A3010), ledOn = Color(0xFFFFD650);

  /// Tema terang (web `[data-fan-theme='light'] [data-fan-shell]`): plastik krem, baki krem lebih tua, tepi cokelat-abu.
  static const cream = Color(0xFFECE5D6), creamTray = Color(0xFFD6CEBD), creamEdge = Color(0xFF8F8676);

  /// Deck berkulit krem bila tema APLIKASI terang — juga di dalam [DarkZone] (LCD tetap kaca gelap).
  static bool light(BuildContext context) => DarkZone.appColors(context).isLight;
}

/// Baki tombol: plastik gelap satu warna berbevel, aus tipis (butir mikro, baret halus, kotoran di tepi).
/// Tema terang: baki krem cekung (bayangan cokelat di kiri-atas, pantulan putih di kanan-bawah), butir saja.
class DeckTray extends StatelessWidget {
  const DeckTray({super.key, required this.children, this.gap = 6, this.padding = 6});
  final List<Widget> children;
  final double gap, padding;
  @override
  Widget build(BuildContext context) {
    final light = Deck.light(context);
    return Container(
      decoration: BoxDecoration(color: light ? Deck.creamTray : Deck.plate, border: Border.fromBorderSide(BorderSide(color: light ? Deck.creamEdge : Deck.deep))),
      foregroundDecoration: light ? const _Bevel(light: Color(0x593C2D14), dark: Color(0x99FFFFFF)) : const _Bevel(light: Color(0xFF2A282E), dark: Deck.deep),
      child: Stack(children: [
        Positioned.fill(child: light ? const Wear(layers: [Grunge.grain], soot: Color(0x593C2D14)) : const Wear(soot: Color(0x66000000))),
        Padding(
          padding: EdgeInsets.all(padding),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(width: gap), children[i]],
          ]),
        ),
      ]),
    );
  }
}

/// Garis bevel 1px: [light] di kiri-atas, [dark] di kanan-bawah (dibalik untuk permukaan cekung/ditekan).
class _Bevel extends Decoration {
  const _Bevel({required this.light, required this.dark});
  final Color light, dark;
  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _BevelPainter(light, dark);
}

class _BevelPainter extends BoxPainter {
  _BevelPainter(this.light, this.dark);
  final Color light, dark;
  @override
  void paint(Canvas c, Offset o, ImageConfiguration cfg) {
    final s = cfg.size!;
    final r = o & s;
    final pl = Paint()..color = light;
    final pd = Paint()..color = dark;
    c.drawRect(Rect.fromLTWH(r.left, r.top, r.width, 1), pl);
    c.drawRect(Rect.fromLTWH(r.left, r.top, 1, r.height), pl);
    c.drawRect(Rect.fromLTWH(r.left, r.bottom - 1, r.width, 1), pd);
    c.drawRect(Rect.fromLTWH(r.right - 1, r.top, 1, r.height), pd);
  }
}

/// Tombol "piano key" bergaya tape deck vintage. `toggle` → LED (menyala saat [active]). `play` → kunci PLAY mustard.
///
/// Gerak tekan mekanis: muka tombol turun menutupi "rok" (sisi gelap tombol) dalam ±70 ms saat jari menyentuh,
/// lalu kembali dengan pegas sedikit memantul saat dilepas (tekanan singkat tetap terlihat penuh). Toggle yang aktif
/// tetap "terkunci" setengah turun seperti tuts deck kaset. Haptik dua tahap: klik ringan saat masuk, klik halus saat
/// kembali. Gerak dikurangi → langsung tanpa animasi.
class DeckKey extends StatefulWidget {
  const DeckKey({
    super.key,
    required this.child,
    required this.onTap,
    this.toggle = false,
    this.active = false,
    this.play = false,
    this.locked = false,
    this.width = 52,
    this.height = 44,
    this.wear = 0,
    this.label,
    required this.semantic,
  });
  final Widget child;
  final VoidCallback? onTap;
  final bool toggle, active, play, locked;
  final double width, height;
  final String semantic;

  /// Teks tercetak di bawah simbol (mis. PLAY, PAUSE) seperti tuts tape deck — dekoratif (semantik dari [semantic]).
  final String? label;

  /// Indeks pola aus (geser tekstur) — tuts sebaris diberi indeks berbeda agar retak & baretnya tidak kembar.
  final int wear;

  /// Jarak tempuh muka tombol (dp) — juga tinggi "rok" yang terlihat di bawah muka saat diam.
  static const travel = 3.0;
  /// Posisi tuts toggle aktif (0 = diam, 1 = tertekan penuh).
  static const latched = 0.6;

  /// Geser tekstur per [wear] (sama dengan `--wear-x/y` tuts web).
  static const _wearShift = [Offset.zero, Offset(-73, -41), Offset(-151, -97), Offset(-38, -188), Offset(-212, -23), Offset(-119, -260)];

  @override
  State<DeckKey> createState() => _DeckKeyState();
}

class _DeckKeyState extends State<DeckKey> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, lowerBound: -0.25, upperBound: 1, value: _rest);
  bool _held = false;
  bool _reduced = false; // diperbarui di build — aman dibaca saat widget sedang dilepas

  /// Toggle aktif & PLAY yang sedang memutar tetap "terkunci" setengah turun (latching tape deck).
  double get _rest => (widget.toggle || widget.play) && widget.active ? DeckKey.latched : 0;

  @override
  void initState() {
    super.initState();
    MetalTex.ensure();
  }

  @override
  void didUpdateWidget(DeckKey old) {
    super.didUpdateWidget(old);
    if (!_held && (old.active != widget.active || old.toggle != widget.toggle || old.play != widget.play)) _settle();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  // Listener (bukan onTapDown) → tuts bereaksi saat jari menyentuh, tanpa jeda 100 ms pengenal ketukan.
  void _down(PointerDownEvent _) {
    if (widget.locked) return;
    _held = true;
    HapticFeedback.lightImpact();
    if (_reduced) {
      _c.value = 1;
    } else {
      _c.animateTo(1, duration: const Duration(milliseconds: 70), curve: Curves.easeOutCubic);
    }
  }

  void _up(PointerEvent e) {
    if (!_held) return;
    _held = false;
    if (_reduced || _c.value >= 1) return _release(click: e is PointerUpEvent);
    // Tekanan secepat kilat: tuntaskan dulu perjalanan turun, baru kembali — tuts selalu terasa "masuk".
    _c
        .animateTo(1, duration: Duration(milliseconds: (70 * (1 - _c.value)).round().clamp(16, 70)), curve: Curves.easeOutCubic)
        .then((_) {
      if (mounted && !_held) _release(click: e is PointerUpEvent);
    });
  }

  void _release({required bool click}) {
    if (click) HapticFeedback.selectionClick();
    _settle();
  }

  void _settle() {
    if (_reduced) {
      _c.value = _rest;
    } else {
      // Pegas pendek: sedikit melewati posisi diam (naik) lalu mengendap — seperti tuts deck yang memantul.
      _c.animateTo(_rest, duration: const Duration(milliseconds: 260), curve: Curves.easeOutBack);
    }
  }

  @override
  Widget build(BuildContext context) {
    _reduced = RaveMotion.reduced(context);
    final light = Deck.light(context);
    final look = widget.play ? _KeyLook.play : light ? _KeyLook.cream : _KeyLook.grey;
    final edge = !light ? Deck.edge : widget.play ? const Color(0xFF6B5005) : Deck.creamEdge;
    const tr = DeckKey.travel;
    return Semantics(
      button: true,
      label: widget.semantic,
      toggled: widget.toggle ? widget.active : null,
      enabled: !widget.locked,
      // Area sentuh setinggi ≥ 48 dp tanpa menggeser muka tombol: lebar = lebar muka (tepi kiri/kanan yang terlihat
      // tetap sejajar gutter), tinggi diperluas simetris di sekitar muka.
      child: Listener(
        onPointerDown: _down,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.locked || widget.onTap == null ? null : widget.onTap,
        child: SizedBox(
          width: widget.width,
          height: max(widget.height, Rave.tap),
          child: Center(
            child: Opacity(
              opacity: widget.locked ? 0.55 : 1,
              child: SizedBox(
                width: widget.width,
                height: widget.height,
                // Lapis cat sendiri: gerak tuts tidak mengecat ulang layar; tekstur aus (lapis [Wear]) ikut bergeser.
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _c,
                    builder: (context, _) {
                      final v = _c.value; // bisa sedikit < 0 saat memantul
                      final t = v.clamp(0.0, 1.0);
                      final lerp = [for (var i = 0; i < 3; i++) Color.lerp(look.up[i], look.down[i], t)!];
                      return Stack(clipBehavior: Clip.none, children: [
                        // Sumur + rok tuts: sisi gelap yang tampak di bawah muka saat tuts naik.
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: look.skirt),
                              border: Border.all(color: edge),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          top: tr * v,
                          height: widget.height - tr,
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: lerp),
                              border: Border.all(color: edge),
                            ),
                            foregroundDecoration: _Bevel(light: Color.lerp(look.hiUp, look.hiDown, t)!, dark: Color.lerp(look.loUp, look.loDown, t)!),
                            child: Stack(alignment: Alignment.center, children: [
                              // Muka logam: krom/baja sikat foto + karat foto (CC0) yang menumpuk di tepi, sudut & sela —
                              // lapis statis tersendiri. Sebelum tekstur termuat: karat prosedural sebagai cadangan.
                              Positioned.fill(
                                child: ValueListenableBuilder<bool>(
                                  valueListenable: MetalTex.ready,
                                  builder: (context, ok, _) => ok
                                      ? RepaintBoundary(child: CustomPaint(painter: _MetalFace(look: look, seed: widget.wear, light: light)))
                                      : KeyRust(seed: widget.wear, amount: look.rust),
                                ),
                              ),
                              Positioned.fill(child: Wear(layers: look.wear, shift: DeckKey._wearShift[widget.wear % DeckKey._wearShift.length], soot: look.soot)),
                              // Tuts tertekan/terkunci sedikit lebih gelap (masuk ke sumur, cahaya terhalang).
                              if (t > 0) Positioned.fill(child: ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.16 * t))),
                              // Kilau plastik memudar saat tuts turun (web: tuts tertekan tanpa kilau).
                              Positioned.fill(child: CustomPaint(painter: _KeyGloss(look: look, amount: 1 - t))),
                              IconTheme(
                                data: IconThemeData(
                                  // Tuts krem tertekan/terkunci → simbol ungu (warna aktif tema terang).
                                  color: Color.lerp(look.icon, look.iconOn, (t / DeckKey.latched).clamp(0.0, 1.0)),
                                  size: widget.height * 0.5,
                                  shadows: [Shadow(color: look.iconShadow.withValues(alpha: look.iconShadow.a * (1 - 0.6 * t)), offset: look.iconShadowAt)],
                                ),
                                child: widget.label == null
                                    ? widget.child
                                    : Builder(builder: (context) {
                                        final it = IconTheme.of(context);
                                        return Column(mainAxisSize: MainAxisSize.min, children: [
                                          IconTheme(data: it.copyWith(size: widget.height * 0.4), child: widget.child),
                                          const SizedBox(height: 1),
                                          ExcludeSemantics(
                                            child: Text(widget.label!, maxLines: 1, style: Rave.label(size: 7, color: it.color ?? look.icon).copyWith(letterSpacing: 0.8, shadows: it.shadows)),
                                          ),
                                        ]);
                                      }),
                              ),
                              if (widget.toggle)
                                Positioned(
                                  left: 4,
                                  top: 4,
                                  child: AnimatedContainer(
                                    duration: _reduced ? Duration.zero : const Duration(milliseconds: 160),
                                    width: 8,
                                    height: 4,
                                    decoration: BoxDecoration(
                                      color: widget.active ? Deck.ledOn : look.ledOff,
                                      boxShadow: widget.active ? const [BoxShadow(color: Color(0xBFF4C21F), blurRadius: 5, spreadRadius: 1)] : null,
                                    ),
                                  ),
                                ),
                            ]),
                          ),
                        ),
                      ]);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Rupa tuts per jenis: abu-abu (tema gelap), krem (tema terang, web `[data-fan-theme='light']`), PLAY mustard
/// (kedua tema). `up`/`down` = gradien muka diam/tertekan; `hi*`/`lo*` = bevel kiri-atas/kanan-bawah; `sheet` = kilau
/// lembar atas→bawah; `polish` = poles jari di tengah ([polishR] radius relatif, pusat [polishY]); `shade` = bayangan
/// dalam tepi bawah.
class _KeyLook {
  const _KeyLook({
    required this.up,
    required this.down,
    required this.skirt,
    required this.sheet,
    required this.hiUp,
    required this.loUp,
    required this.hiDown,
    required this.loDown,
    required this.icon,
    required this.iconOn,
    required this.iconShadow,
    required this.iconShadowAt,
    required this.polish,
    required this.polishR,
    required this.polishY,
    required this.shade,
    required this.soot,
    required this.ledOff,
    required this.wear,
    required this.rust,
    this.steel,
  });
  final List<Color> up, down, skirt, sheet;
  final Color hiUp, loUp, hiDown, loDown, icon, iconOn, iconShadow, polish, shade, soot, ledOff;
  final Offset iconShadowAt;
  final Size polishR;
  final double polishY;
  final List<Grunge> wear;

  /// Kekuatan karat tuts (0 = bersih, 1 = penuh) — ikon tetap kontras karena karat terkumpul di tepi/sudut.
  final double rust;

  /// Nada krom/baja sikat (modulasi tekstur foto); null = tanpa logam (PLAY berenamel mustard).
  final Color? steel;

  static const grey = _KeyLook(
    up: [Deck.keyTop, Deck.keyMid, Deck.keyBot],
    down: [Color(0xFF34323A), Color(0xFF393740), Color(0xFF3E3C45)],
    skirt: [Color(0xFF2B2930), Color(0xFF141317)],
    sheet: [Color(0x21FFFFFF), Color(0x0DFFFFFF), Color(0x00FFFFFF), Color(0x1A000000)],
    hiUp: Deck.hiLight,
    loUp: Deck.loLight,
    hiDown: Color(0xFF16151A),
    loDown: Color(0xFF6D6977),
    // Simbol dicetak hitam di krom, tepi terang di bawah (kesan dicap/diembos).
    icon: Color(0xFF141317),
    iconOn: Color(0xFF141317),
    iconShadow: Color(0x99FFFFFF),
    iconShadowAt: Offset(0, 1),
    polish: Color(0x0DFFFFFF),
    polishR: Size(0.55, 0.5),
    polishY: 0.5,
    shade: Color(0x47000000),
    soot: Color(0x66000000),
    ledOff: Deck.ledOff,
    wear: [Grunge.rustFine, Grunge.grain, Grunge.scratch, Grunge.keyCracks],
    rust: 1,
    steel: Color(0xFFE6E6EA),
  );

  // Baret putih tak tampak di krem → hanya butir & retak; simbol terukir (tepi putih di bawah).
  static const cream = _KeyLook(
    up: [Color(0xFFF4F0E8), Color(0xFFE2DBCD), Color(0xFFD3CBBB)],
    down: [Color(0xFFCFC7B7), Color(0xFFD5CEBF), Color(0xFFDCD5C7)],
    skirt: [Color(0xFFBDB4A2), Deck.creamEdge],
    sheet: [Color(0x80FFFFFF), Color(0x1FFFFFFF), Color(0x00FFFFFF), Color(0x0F3C2D14)],
    hiUp: Color(0xFFFFFFFF),
    loUp: Color(0x2E3C2D14),
    hiDown: Color(0x663C2D14),
    loDown: Color(0x8CFFFFFF),
    icon: Color(0xFF2A262E),
    iconOn: Rave.purple,
    iconShadow: Color(0xD9FFFFFF),
    iconShadowAt: Offset(0, 1),
    polish: Color(0x00FFFFFF),
    polishR: Size(0.55, 0.5),
    polishY: 0.5,
    shade: Color(0x2E3C2D14),
    soot: Color(0x2E3C2D14),
    ledOff: Color(0xFFBDB197),
    wear: [Grunge.rustFine, Grunge.grain, Grunge.keyCracks],
    rust: 0.85,
    steel: Color(0xFFFFFFFF),
  );

  static const play = _KeyLook(
    up: [Deck.playTop, Rave.mustard, Deck.playBot],
    down: [Deck.playBot, Rave.mustard, Rave.mustard],
    skirt: [Color(0xFFB88A08), Color(0xFF6E5004)],
    sheet: [Color(0x4DFFFAE1), Color(0x14FFFAE1), Color(0x00FFFAE1), Color(0x1F5A3C00)],
    hiUp: Color(0xFFFFF0B3),
    loUp: Color(0xFF8A6505),
    hiDown: Color(0xFF16151A),
    loDown: Color(0xFF6D6977),
    icon: Rave.ink,
    iconOn: Rave.ink,
    iconShadow: Color(0x8AFFFFFF),
    iconShadowAt: Offset(1, 1),
    polish: Color(0x24966414),
    polishR: Size(0.45, 0.42),
    polishY: 0.52,
    shade: Color(0x59785000),
    soot: Color(0x66000000),
    ledOff: Deck.ledOff,
    wear: [Grunge.rustFine, Grunge.grain, Grunge.scratch, Grunge.keyCracks],
    rust: 0.75,
  );
}

/// Kilau tuts plastik: lembar terang lebar di atas, bawah sedikit gelap, tengah dipoles jari, bayangan dalam di tepi
/// bawah. [amount] 1 = tuts diam, 0 = tertekan penuh (tanpa kilau).
class _KeyGloss extends CustomPainter {
  const _KeyGloss({required this.look, required this.amount});
  final _KeyLook look;
  final double amount;

  @override
  void paint(Canvas canvas, Size size) {
    if (amount <= 0) return;
    final rect = Offset.zero & size;
    Color a(Color c) => c.withValues(alpha: c.a * amount);
    canvas.drawRect(
      rect,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [for (final c in look.sheet) a(c)], stops: const [0, 0.28, 0.5, 1]).createShader(rect),
    );
    if (look.polish.a > 0) {
      final rx = size.width * look.polishR.width, ry = size.height * look.polishR.height;
      canvas.save();
      canvas.translate(size.width / 2, size.height * look.polishY);
      canvas.scale(1, ry / rx);
      final spot = Rect.fromCircle(center: Offset.zero, radius: rx);
      canvas.drawCircle(Offset.zero, rx, Paint()..shader = RadialGradient(colors: [a(look.polish), a(look.polish.withValues(alpha: 0))], stops: const [0, 0.78]).createShader(spot));
      canvas.restore();
    }
    paintInsetShadow(canvas, RRect.fromRectXY(rect, 0, 0), color: a(look.shade), blur: 3, offset: const Offset(0, -2));
  }

  @override
  bool shouldRepaint(_KeyGloss old) => old.amount != amount || old.look != look;
}

/// Layar LCD: status (PLAY/PAUSE/BUFFER/STOP), codec, waktu besar fosfor mustard, dan spektrum yang mengikuti lagu
/// ([DeckSpectrum]) memenuhi SISA lebar LCD — bilah sebanyak lebarnya. Tanpa [trackId]/[spectrum] → dekoratif.
class DeckLcd extends StatelessWidget {
  const DeckLcd({
    super.key,
    required this.status,
    required this.codec,
    required this.time,
    required this.on,
    this.dim = false,
    this.trackId,
    this.position,
    this.spectrum,
  });
  final String status;
  final String? codec;
  final String time;
  final bool on, dim;

  /// Lagu yang amplop spektrumnya diputar (null: episode, iklan, live → dekoratif).
  final String? trackId;
  final Duration Function()? position;
  final SpectrumRepo? spectrum;

  static const _glow = [Shadow(color: Color(0x8CF4C21F), blurRadius: 6)];

  @override
  Widget build(BuildContext context) {
    const phosphor = Rave.mustard;
    final dimC = Rave.mustard.withValues(alpha: 0.3);
    TextStyle mono(double s, {bool dim = false}) =>
        TextStyle(fontFamily: Rave.mono, fontSize: s, fontWeight: FontWeight.w700, height: 1, letterSpacing: s > 12 ? 0.8 : 1.2, color: dim ? dimC : phosphor, shadows: dim ? null : _glow, fontFeatures: const [FontFeature.tabularFigures()]);
    final timeStyle = mono(24, dim: dim);
    return Container(
      height: 46,
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF050506), Color(0xFF0D0C0F)]),
        border: Border.fromBorderSide(BorderSide(color: Deck.edge)),
      ),
      foregroundDecoration: const _Bevel(light: Colors.black, dark: Color(0xFF3A3842)),
      child: Stack(children: [
        const Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _LcdGlass())))),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
          SizedBox(
            width: 64,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(status, style: mono(9)),
              const SizedBox(height: 4),
              Text(codec ?? '----', maxLines: 1, overflow: TextOverflow.clip, style: mono(9, dim: codec == null)),
            ]),
          ),
          // Segmen "88:88" yang padam tampak samar di belakang angka.
          Stack(children: [
            Text(time.replaceAll(RegExp(r'\d'), '8'), style: timeStyle.copyWith(color: Rave.mustard.withValues(alpha: 0.09), shadows: const [])),
            Text(time, style: timeStyle),
          ]),
          const SizedBox(width: 10),
          Expanded(
            child: DeckSpectrum(trackId: trackId, playing: on, dim: dim, position: position, repo: spectrum),
          ),
          ]),
        ),
      ]),
    );
  }
}

/// Kaca LCD tua (statis): garis pindai, lampu latar tidak rata (terang di tengah, redup di tepi), debu & baret halus,
/// satu retak rambut samar di kanan, dan pantulan miring tipis.
class _LcdGlass extends CustomPainter {
  const _LcdGlass();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final scan = Paint()..color = const Color(0x06FFFFFF);
    for (double y = 0; y < size.height; y += 3) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), scan);
    }
    // Lampu latar: pendar mustard elips 70 % × 90 % berpusat sedikit kiri.
    final r = size.width * 0.7;
    canvas.save();
    canvas.translate(size.width * 0.42, size.height / 2);
    canvas.scale(1, size.height * 0.9 / r);
    canvas.drawCircle(Offset.zero, r, Paint()..shader = const RadialGradient(colors: [Color(0x0FF4C21F), Color(0x00F4C21F)], stops: [0, 0.75]).createShader(Rect.fromCircle(center: Offset.zero, radius: r)));
    canvas.restore();
    Grunge.grain.paint(canvas, rect);
    Grunge.scratch.paint(canvas, rect);
    // Retak rambut (lcd-crack.svg 400 × 60, tepi kanannya 40 dp melewati tepi LCD).
    canvas.save();
    canvas.translate(size.width + 40 - 400, 0);
    canvas.scale(1, size.height / 60);
    final hair = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(300, 60)
        ..cubicTo(304, 44, 309, 33, 312, 24)
        ..cubicTo(315, 15, 318, 9, 322, 0),
      hair
        ..strokeWidth = 0.45
        ..color = const Color(0x21FFFFFF),
    );
    canvas.drawPath(
      Path()
        ..moveTo(312, 24)
        ..cubicTo(318, 25, 324, 28, 329, 32),
      hair
        ..strokeWidth = 0.35
        ..color = const Color(0x14FFFFFF),
    );
    canvas.restore();
    // Pantulan kaca miring (112°).
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment(-0.37, -1),
          end: Alignment(0.37, 1),
          colors: [Color(0x00FFFFFF), Color(0x08FFFFFF), Color(0x00FFFFFF)],
          stops: [0.38, 0.46, 0.53],
        ).createShader(rect),
    );
    paintInsetShadow(canvas, RRect.fromRectXY(rect, 0, 0), color: const Color(0xD9000000), blur: 14);
  }

  @override
  bool shouldRepaint(_LcdGlass old) => false;
}

/// Fader timeline tape deck: celah tertanam dalam, level mustard, tutup fader plastik 3D bergerigi bergaris tengah
/// mustard. Nilai ditahan selama digeser, dikirim saat dilepas (satu seek, bukan puluhan permintaan range).
/// [locked] → alur saja tanpa tutup (sama dengan web: progres Gratis/iklan tidak bisa digeser).
class DeckSlider extends StatefulWidget {
  const DeckSlider({super.key, required this.value, required this.max, required this.onChanged, this.locked = false, this.onDrag, this.onLocked, this.semantic = ''});
  final double value, max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double?>? onDrag;
  final bool locked;

  /// Dipanggil saat pengguna mencoba menggeser/mengetuk slider yang [locked] (mis. info "khusus Premium").
  final VoidCallback? onLocked;
  final String semantic;
  @override
  State<DeckSlider> createState() => _DeckSliderState();
}

class _DeckSliderState extends State<DeckSlider> {
  double? drag;
  double _at(Offset local, double w) => (local.dx / w).clamp(0.0, 1.0) * widget.max;

  void _set(double? v) {
    setState(() => drag = v);
    widget.onDrag?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    final v = (drag ?? widget.value).clamp(0.0, widget.max <= 0 ? 1.0 : widget.max);
    final pct = widget.max <= 0 ? 0.0 : v / widget.max;
    return Semantics(
      slider: true,
      label: widget.semantic,
      value: '${(pct * 100).round()}%',
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final hint = widget.onLocked;
        if (widget.locked) {
          // Hanya tampilan: progres tetap jalan, gestur geser/ketuk tidak mengubah posisi.
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: hint == null ? null : (_) => hint(),
            onTapUp: hint == null ? null : (_) => hint(),
            child: _track(w, pct, cap: false),
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => _set(_at(d.localPosition, w)),
          onHorizontalDragUpdate: (d) => _set(_at(d.localPosition, w)),
          onHorizontalDragEnd: (_) {
            if (drag != null) widget.onChanged(drag!);
            _set(null);
          },
          onTapUp: (d) => widget.onChanged(_at(d.localPosition, w)),
          child: _track(w, pct),
        );
      }),
    );
  }

  Widget _track(double w, double pct, {bool cap = true}) => CustomPaint(size: Size(w, 32), painter: _FaderPainter(pct: pct, cap: cap, light: Deck.light(context)));
}

/// Level tipis tanpa tutup (progres bilah mini) — alur & isian sama dengan [DeckSlider].
class DeckMeter extends StatelessWidget {
  const DeckMeter({super.key, required this.value, this.height = 4});

  /// 0..1.
  final double value;
  final double height;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size(double.infinity, height), painter: _FaderPainter(pct: value, cap: false, light: Deck.light(context), groove: height));
}

/// Alur tetap gelap di kedua tema (lubang); tema terang: pantulan putih di bawah celah, tutup plastik krem bergaris
/// tengah gelap.
class _FaderPainter extends CustomPainter {
  const _FaderPainter({required this.pct, required this.cap, required this.light, this.groove = 6});
  final double pct, groove;
  final bool cap, light;

  /// Ukuran tutup fader mendatar (dp) — web 20 × 12, sedikit dibesarkan untuk jari.
  static const _capW = 24.0, _capH = 14.0;

  @override
  void paint(Canvas canvas, Size size) {
    // Celah tertanam: tepi bawah memantulkan cahaya, dalamnya gelap pekat dengan bayangan dalam dari atas.
    final slot = RRect.fromRectXY(Rect.fromLTWH(0, (size.height - groove) / 2, size.width, groove), 1, 1);
    canvas.drawRRect(slot.shift(const Offset(0, 1)), Paint()..color = light ? const Color(0xCCFFFFFF) : const Color(0x12FFFFFF));
    canvas.drawRRect(slot, Paint()..color = Deck.deep);
    paintInsetShadow(canvas, slot, color: const Color(0xE6000000), blur: 3, offset: const Offset(0, 2));
    paintInsetShadow(canvas, slot, color: const Color(0x0FFFFFFF), blur: 0, offset: const Offset(0, -1));
    final level = Rect.fromLTWH(1, slot.top + 1, (size.width - 2) * pct.clamp(0.0, 1.0), groove - 2);
    if (level.width > 0) {
      canvas.drawRect(level, Paint()..color = const Color(0x59F4C21F)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
      canvas.drawRect(level, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFC99A10), Color(0xFF8A6505)]).createShader(level));
    }
    if (!cap) return;
    // Tutup fader tetap di dalam lintasan → tepi slider yang terlihat = tepi isi.
    final x = (size.width * pct - _capW / 2).clamp(0.0, max(0.0, size.width - _capW)).toDouble();
    final body = Rect.fromLTWH(x, (size.height - _capH) / 2, _capW, _capH);
    final r = RRect.fromRectXY(body, 2, 2);
    canvas.drawRRect(r.shift(const Offset(0, 3)), Paint()..color = light ? const Color(0x593C2D14) : const Color(0x99000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    canvas.drawRRect(r.inflate(1), Paint()..color = light ? const Color(0xFF6F6758) : Deck.deep);
    canvas.drawRRect(
      r,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: light ? const [Color(0xFFF4F0E8), Color(0xFFE2DBCD), Color(0xFFB9B09F)] : const [Color(0xFF5A5762), Color(0xFF4A4752), Color(0xFF2B2A2F)],
          stops: const [0, 0.45, 1],
        ).createShader(body),
    );
    // Gerigi pegangan tegak di tengah tutup.
    final ridge = Paint()..color = light ? const Color(0x473C2D14) : const Color(0x59000000);
    for (var x = body.center.dx - 7; x < body.center.dx + 7; x += 3) {
      canvas.drawRect(Rect.fromLTWH(x, body.center.dy - 3, 1, 6), ridge);
    }
    paintInsetShadow(canvas, r, color: light ? const Color(0xFFFFFFFF) : const Color(0x4DFFFFFF), blur: 0, offset: const Offset(0, 1));
    paintInsetShadow(canvas, r, color: light ? const Color(0x593C2D14) : const Color(0x99000000), blur: 0, offset: const Offset(0, -1));
    // Garis tanda tengah (tegak): mustard berpendar di gelap, tinta gelap di krem.
    final mark = Rect.fromLTWH(body.center.dx - 0.5, body.top + 2, 1, _capH - 4);
    if (!light) canvas.drawRect(mark, Paint()..color = const Color(0x99F4C21F)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5));
    canvas.drawRect(mark, Paint()..color = light ? const Color(0xFF2A262E) : Rave.mustard);
  }

  @override
  bool shouldRepaint(_FaderPainter old) => old.pct != pct || old.cap != cap || old.light != light || old.groove != groove;
}

/// Tombol bulat tape deck (tutup, antrean, lirik): kenop plastik gelap cembung — kilau di kiri-atas, bibir gelap,
/// bayangan jatuh. Ditekan → cekung, ikon mustard menyala. Ikon diberi emboss (bayangan tanpa blur) → timbul tetapi
/// tetap tajam. Tema terang: kubah krem, ikon gelap terukir, ditekan → ikon ungu (tanpa pendar). Area sentuh
/// ≥ [Rave.tap] di sekitar kenop berdiameter [size].
class DeckRound extends StatefulWidget {
  const DeckRound({super.key, required this.icon, required this.onTap, required this.semantic, this.size = diameter});
  final IconData icon;
  final VoidCallback onTap;
  final String semantic;
  final double size;

  /// Diameter kenop bawaan (dp).
  static const diameter = 40.0;

  @override
  State<DeckRound> createState() => _DeckRoundState();
}

class _DeckRoundState extends State<DeckRound> {
  bool _down = false;

  void _press(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final box = max(widget.size, Rave.tap);
    final light = Deck.light(context);
    const engrave = [Shadow(color: Color(0xD9FFFFFF), offset: Offset(0, 1))];
    return Semantics(
      button: true,
      label: widget.semantic,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.semantic,
        excludeFromSemantics: true,
        child: Listener(
          onPointerDown: (_) => _press(true),
          onPointerUp: (_) => _press(false),
          onPointerCancel: (_) => _press(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: SizedBox.square(
              dimension: box,
              child: Center(
                child: Transform.translate(
                  offset: Offset(0, _down ? 1 : 0),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: Size.square(widget.size),
                      painter: _KnobPainter(sunken: _down, light: light, seed: widget.icon.codePoint),
                      child: SizedBox.square(
                        dimension: widget.size,
                        child: Icon(
                          widget.icon,
                          size: widget.size * 0.5,
                          color: light
                              ? (_down ? Rave.purple : const Color(0xFF3A3540))
                              : (_down ? Rave.mustard : const Color(0xFFCFCBD6)),
                          shadows: light
                              ? engrave
                              : _down
                                  ? const [Shadow(color: Color(0x73F4C21F), blurRadius: 3), Shadow(color: Color(0xCC000000), offset: Offset(0, 1))]
                                  : const [Shadow(color: Color(0xBF000000), offset: Offset(0, -1)), Shadow(color: Color(0x24FFFFFF), offset: Offset(0, 1))],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KnobPainter extends CustomPainter {
  const _KnobPainter({required this.sunken, required this.light, this.seed = 0});
  final bool sunken, light;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final c = rect.center, rad = size.width / 2;
    final disc = RRect.fromRectXY(rect, rad, rad);
    if (!sunken) {
      canvas.drawCircle(c + const Offset(0, 3), rad + 1, Paint()..color = light ? const Color(0x403C2D14) : const Color(0x8C000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5));
      canvas.drawCircle(c + const Offset(0, 2), rad + 1, Paint()..color = light ? const Color(0xFFB5AB98) : Deck.edge);
    } else if (!light) {
      canvas.drawCircle(c + const Offset(0, 1), rad + 1, Paint()..color = const Color(0x0DFFFFFF));
    }
    canvas.drawCircle(c, rad + 1, Paint()..color = light ? Deck.creamEdge : Deck.deep);
    final body = switch ((light, sunken)) {
      (false, false) => const [Color(0xFF3A3840), Color(0xFF222126), Color(0xFF17161A)],
      (false, true) => const [Color(0xFF1D1C20), Color(0xFF141316), Color(0xFF0E0D10)],
      (true, false) => const [Color(0xFFF3EEE5), Color(0xFFDDD5C5), Color(0xFFC9C0AE)],
      (true, true) => const [Color(0xFFD3CBBB), Color(0xFFDDD6C8), Color(0xFFE4DDD0)],
    };
    canvas.drawCircle(c, rad, Paint()..shader = RadialGradient(center: Alignment(0, sunken ? 0.2 : -0.2), colors: body, stops: const [0, 0.7, 1]).createShader(rect));
    canvas.save();
    canvas.clipRRect(disc);
    Grunge.grain.paint(canvas, rect);
    canvas.restore();
    if (sunken) {
      paintInsetShadow(canvas, disc, color: light ? const Color(0x733C2D14) : const Color(0xBF000000), blur: 4, offset: const Offset(0, 2));
      paintInsetShadow(canvas, disc, color: light ? const Color(0x99FFFFFF) : const Color(0x14FFFFFF), blur: 0, offset: const Offset(0, -1));
    } else {
      // Kilau kubah di kiri-atas.
      canvas.drawCircle(
        c,
        rad,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.32, -0.44),
            radius: 0.9,
            colors: light ? const [Color(0xE6FFFFFF), Color(0x33FFFFFF), Color(0x00FFFFFF)] : const [Color(0x38FFFFFF), Color(0x0AFFFFFF), Color(0x00FFFFFF)],
            stops: const [0, 0.38, 0.6],
          ).createShader(rect),
      );
      paintInsetShadow(canvas, disc, color: light ? const Color(0xFFFFFFFF) : const Color(0x2EFFFFFF), blur: 0, offset: const Offset(0, 1));
      paintInsetShadow(canvas, disc, color: light ? const Color(0x383C2D14) : const Color(0x80000000), blur: 3, offset: const Offset(0, -2));
    }
  }

  @override
  bool shouldRepaint(_KnobPainter old) => old.sunken != sunken || old.light != light || old.seed != seed;
}

/// Pelat deck tape vintage (web `.deck-worn`/`.deck-plate`): plastik satu warna — gelap `#161518`, krem di tema terang —
/// aus tipis (butir mikro, baret halus [gelap saja], retak rambut samar), kilau tepi atas, bayangan tepi bawah, sudut
/// sedikit membulat dan opsional 4 [screws] Phillips di sudut. Lapis statis tersendiri (tidak dicat ulang oleh isi
/// yang beranimasi).
class DeckPlate extends StatelessWidget {
  const DeckPlate({super.key, required this.child, this.padding = EdgeInsets.zero, this.radius = 6, this.screws = false, this.shadow = true, this.shift = Offset.zero});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool screws, shadow;

  /// Geser pola aus agar pelat-pelat di satu layar tidak kembar.
  final Offset shift;

  /// Jarak pusat sekrup ke tepi pelat (dp) — isi pelat perlu padding ≥ dua kali ini di sudut.
  static const screwInset = 6.0;

  @override
  Widget build(BuildContext context) {
    final light = Deck.light(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: shadow ? [BoxShadow(color: light ? const Color(0x593C2D14) : const Color(0xB3000000), offset: const Offset(0, 4), blurRadius: 8, spreadRadius: -4)] : null,
      ),
      child: Stack(children: [
        Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _PlatePainter(light: light, radius: radius, screws: screws, shift: shift))))),
        Padding(padding: padding, child: child),
      ]),
    );
  }
}

/// Bingkai plastik tipis yang aus di sekeliling [child] (sampul), selebar [thickness] — menutup tepi [child], tidak
/// mengubah ukurannya.
class DeckFrame extends StatelessWidget {
  const DeckFrame({super.key, required this.child, this.thickness = 4});
  final Widget child;
  final double thickness;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.passthrough, children: [
        child,
        Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _PlatePainter(light: Deck.light(context), radius: 0, frame: thickness, shift: const Offset(-61, -133)))))),
      ]);
}

class _PlatePainter extends CustomPainter {
  const _PlatePainter({required this.light, required this.radius, this.screws = false, this.frame, this.shift = Offset.zero});
  final bool light, screws;
  final double radius;

  /// Bila diisi: hanya cincin bingkai setebal ini (bagian dalam dibiarkan tembus).
  final double? frame;
  final Offset shift;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RRect.fromRectXY(rect, radius, radius);
    final inner = frame == null ? null : shape.deflate(frame!);
    canvas.save();
    canvas.clipPath(inner == null ? (Path()..addRRect(shape)) : Path.combine(PathOperation.difference, Path()..addRRect(shape), Path()..addRRect(inner)));
    canvas.drawRect(rect, Paint()..color = light ? Deck.cream : Deck.plate);
    // Krem: retak diredam (garis gelap lebih kontras), baret putih tak tampak → tidak dipakai.
    Grunge.cracks.paint(canvas, rect, shift: shift, opacity: light ? 0.45 : 1);
    Grunge.grain.paint(canvas, rect, shift: shift);
    if (!light) Grunge.scratch.paint(canvas, rect, shift: shift);
    paintInsetShadow(canvas, shape, color: light ? const Color(0x2E3C2D14) : const Color(0x59000000), blur: 4);
    paintInsetShadow(canvas, shape, color: light ? const Color(0xB3FFFFFF) : const Color(0x14FFFFFF), blur: 0, offset: const Offset(0, 1));
    paintInsetShadow(canvas, shape, color: light ? const Color(0xFFCFC6B4) : Deck.deep, blur: 0, offset: const Offset(0, -1));
    if (inner != null) {
      // Bibir dalam bingkai: bayangan ke arah isi.
      canvas.drawRRect(inner.inflate(0.5), Paint()..style = PaintingStyle.stroke..color = light ? const Color(0x663C2D14) : const Color(0xCC000000));
    }
    canvas.restore();
    if (screws) {
      const i = DeckPlate.screwInset;
      for (final c in [const Offset(i, i), Offset(size.width - i, i), Offset(i, size.height - i), Offset(size.width - i, size.height - i)]) {
        paintScrew(canvas, c, 2.6);
      }
    }
  }

  @override
  bool shouldRepaint(_PlatePainter old) => old.light != light || old.radius != radius || old.screws != screws || old.frame != frame || old.shift != shift;
}

/// Tekstur foto CC0 (ambientCG, lihat `assets/textures/CREDITS.md`): baja sikat, warna karat, dan peta tinggi karat.
/// Dimuat sekali (lazy) saat tuts pertama dibuat; [ready] memberi tahu tuts untuk beralih dari karat prosedural.
abstract final class MetalTex {
  static ui.Image? steel, rust, height;
  static final ready = ValueNotifier(false);
  static Future<void>? _loading;

  static void ensure() => load();

  /// Muat (sekali). Galat (mis. aset hilang) → tetap pakai cadangan prosedural.
  static Future<void> load() => _loading ??= () async {
        try {
          Future<ui.Image> img(String a) async {
            final d = await rootBundle.load(a);
            final codec = await ui.instantiateImageCodec(d.buffer.asUint8List());
            return (await codec.getNextFrame()).image;
          }

          final r = await Future.wait([img('assets/textures/brushed-steel.webp'), img('assets/textures/rust-color.webp'), img('assets/textures/rust-height.webp')]);
          steel = r[0];
          rust = r[1];
          height = r[2];
          ready.value = true;
        } catch (_) {}
      }();
}

/// Muka tuts logam: baja sikat foto (arah sikat mendatar, digeser per tuts) dimodulasi [_KeyLook.steel], lalu karat
/// foto (diputar & digeser per tuts) yang hanya tampak di tempat peta tinggi karat "menembus" DAN dekat tepi/sudut
/// (korosi merayap dari sela tuts); sisa sedikit di tengah. PLAY: enamel mustard dengan karat di tepi (cat terkelupas).
class _MetalFace extends CustomPainter {
  const _MetalFace({required this.look, required this.seed, required this.light});
  final _KeyLook look;
  final int seed;
  final bool light;

  static Float64List _m(double scale, double angle, Offset shift) {
    final c = cos(angle) * scale, s = sin(angle) * scale;
    return Float64List.fromList([c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, shift.dx, shift.dy, 0, 1]);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = Random(seed * 97 + 3);
    final steel = MetalTex.steel, rust = MetalTex.rust, height = MetalTex.height;
    if (steel == null || rust == null || height == null) return;
    if (look.steel != null) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ImageShader(steel, TileMode.mirror, TileMode.mirror, _m(0.45, 0, Offset(-r.nextDouble() * 200, -r.nextDouble() * 200)))
          ..colorFilter = ColorFilter.mode(look.steel!, BlendMode.modulate)
          ..filterQuality = FilterQuality.medium,
      );
    }
    if (look.rust <= 0) return;
    final angle = r.nextDouble() * 2 * pi, shift = Offset(-r.nextDouble() * 400, -r.nextDouble() * 400);
    canvas.saveLayer(rect, Paint());
    canvas.drawRect(rect, Paint()..shader = ImageShader(rust, TileMode.mirror, TileMode.mirror, _m(0.32, angle, shift))..filterQuality = FilterQuality.medium);
    // Topeng 1 — sebaran: kuat di tepi & sudut (cincin kabur), sedikit di tengah.
    canvas.saveLayer(rect, Paint()..blendMode = BlendMode.dstIn);
    final a = look.rust * (light ? 0.85 : 1);
    canvas.drawRect(rect, Paint()..color = Color.fromRGBO(255, 255, 255, 0.05 * a));
    final band = size.shortestSide * 0.12;
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(band))
        ..addRect(rect.deflate(band)),
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, a)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, band * 0.7),
    );
    for (final corner in [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight]) {
      if (r.nextDouble() < 0.5) {
        canvas.drawCircle(corner, size.shortestSide * (0.16 + r.nextDouble() * 0.16), Paint()..color = Color.fromRGBO(255, 255, 255, a)..maskFilter = MaskFilter.blur(BlurStyle.normal, band * 0.6));
      }
    }
    canvas.restore();
    // Topeng 2 — tambalan karat tak beraturan dari peta tinggi foto (luminans → alfa, kontras tinggi).
    canvas.saveLayer(rect, Paint()..blendMode = BlendMode.dstIn);
    const g = 2.8, bias = -0.8;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ImageShader(height, TileMode.mirror, TileMode.mirror, _m(0.64, angle, shift * 0.5))
        ..colorFilter = const ColorFilter.matrix([0, 0, 0, 0, 255, 0, 0, 0, 0, 255, 0, 0, 0, 0, 255, 0.2126 * g, 0.7152 * g, 0.0722 * g, 0, bias * 255]),
    );
    canvas.restore();
    canvas.restore();
    // Bayang korosi tipis di sela (tepi tuts menggelap kecokelatan).
    paintInsetShadow(canvas, RRect.fromRectXY(rect, 0, 0), color: Color.fromRGBO(70, 26, 8, 0.45 * a), blur: 2.5);
  }

  @override
  bool shouldRepaint(_MetalFace old) => old.look != look || old.seed != seed || old.light != light;
}
