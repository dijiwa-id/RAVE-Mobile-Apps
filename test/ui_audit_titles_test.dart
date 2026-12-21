import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/app_state.dart';
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/core/theme.dart';
import 'package:rave_mobile/offline/device_key.dart';
import 'package:rave_mobile/offline/gate.dart';
import 'package:rave_mobile/offline/manager.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:rave_mobile/screens/library.dart';
import 'package:rave_mobile/widgets/common.dart';
import 'package:rave_mobile/widgets/motion.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:http/http.dart' as http;

/// Audit UI 21-12-2026: judul layar SATU baris di 360/412 dp, juga pada skala teks 1,3×.
const _widths = [360.0, 412.0];
const _scales = [1.0, 1.3];

Future<void> _host(WidgetTester t, Widget child, double w, double scale) async {
  t.view.physicalSize = Size(w * 3, 800 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: Rave.dark,
    builder: (c, ch) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: ch!),
    home: Scaffold(body: SafeArea(child: child)),
  ));
  await t.pump();
}

/// Tinggi paragraf ≤ ±1,3 baris → satu baris.
void _expectOneLine(WidgetTester t, Finder f, double size, double scale) {
  final h = t.getSize(f).height;
  final fs = (t.widget<Text>(f).style!.fontSize!);
  expect(h, lessThan(fs * scale * 1.3), reason: 'lebih dari satu baris (h=$h, fs=$fs)');
  expect(size, greaterThan(0));
}

class _Backend implements OfflineBackend {
  @override
  String? get userId => 'u1';
  @override
  Future<dynamic> request(String path, {String method = 'GET', Object? body}) async => {};
  @override
  String absolute(String url) => url;
  @override
  Future<http.StreamedResponse> fetch(String url) => throw const OfflineError();
}

Future<void> _brandFonts() async {
  for (final (family, files) in [
    ('Bricolage', ['assets/fonts/BricolageGrotesque-Variable.ttf']),
    ('Staatliches', ['assets/fonts/Staatliches-Regular.ttf']),
    ('SpaceMono', ['assets/fonts/SpaceMono-Regular.ttf', 'assets/fonts/SpaceMono-Bold.ttf']),
  ]) {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(rootBundle.load(f));
    }
    await l.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Font brand asli: tanpa ini teks memakai font uji berlebar penuh dan ukuran tidak bermakna.
  setUpAll(_brandFonts);
  setUp(() => RaveMotion.infinite = false);
  tearDown(OfflineGate.debugReset);

  const long = 'Ride Together With Brap Helmet Bareng Geng Motor Bandung Raya';
  for (final w in _widths) {
    for (final sc in _scales) {
      testWidgets('FitTitle satu baris: ${w.toInt()} dp × $sc (judul layar, nama panjang, lencana)', (t) async {
        await _host(
          t,
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
            FitTitle('Good afternoon, Bima', size: 40, minSize: 26, trailing: SizedBox(width: 28, height: 28), trailingWidth: 36, key: Key('greet')),
            FitTitle('Good afternoon, Bimasakti Prasetyawan Kusumawardhani', size: 40, minSize: 26, trailing: SizedBox(width: 28, height: 28), trailingWidth: 36, key: Key('greet-long')),
            FitTitle('Your collection', size: 34, minSize: 22, key: Key('lib')),
            FitTitle('Picks for Bimasakti Prasetyawan', size: 28, minSize: 20, key: Key('picks')),
          ]),
          w,
          sc,
        );
        expect(t.takeException(), isNull);
        for (final k in ['greet', 'greet-long', 'lib', 'picks']) {
          final txt = find.descendant(of: find.byKey(Key(k)), matching: find.byType(Text));
          _expectOneLine(t, txt, w, sc);
          expect(t.getRect(txt).right, lessThanOrEqualTo(w + 0.5));
        }
      });

      testWidgets('FitTitle hero konten: ${w.toInt()} dp × $sc — judul playlist muat 1 baris; ekstrem maks 2 baris', (t) async {
        await _host(
          t,
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
            Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: FitTitle('Ride together with Brap Helmet', size: 42, minSize: 26, maxLines: 2, key: Key('hero'))),
            Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: FitTitle(long, size: 42, minSize: 26, maxLines: 2, key: Key('hero-long'))),
          ]),
          w,
          sc,
        );
        expect(t.takeException(), isNull);
        final hero = find.descendant(of: find.byKey(const Key('hero')), matching: find.byType(Text));
        if (sc == 1.0) _expectOneLine(t, hero, w, sc);
        final extreme = find.descendant(of: find.byKey(const Key('hero-long')), matching: find.byType(Text));
        final fs = t.widget<Text>(extreme).style!.fontSize!;
        expect(t.getSize(extreme).height, lessThan(fs * sc * 2.6));
      });
    }
  }

  test('FitTitle.fit: ukuran turun bertahap, tak pernah di bawah minimum', () {
    const sc = TextScaler.noScaling;
    final big = FitTitle.fit('A', 300, size: 40, minSize: 20, scaler: sc);
    final mid = FitTitle.fit('GOOD AFTERNOON, BIMASAKTI', 250, size: 40, minSize: 20, scaler: sc);
    final tiny = FitTitle.fit('GOOD AFTERNOON, BIMASAKTI PRASETYAWAN', 50, size: 40, minSize: 20, scaler: sc);
    expect(big, 40);
    expect(mid, lessThan(40));
    expect(mid, greaterThan(20));
    expect(tiny, 20);
  });

  for (final w in _widths) {
    for (final sc in _scales) {
      testWidgets('Pustaka (3 ikon header, unduhan aktif): judul 1 baris di ${w.toInt()} dp × $sc, tanpa luapan', (t) async {
        OfflineGate.debugEnabled = true;
        SharedPreferences.setMockInitialValues({'locale': 'en'});
        final settings = await Settings.load();
        final api = Api(settings)..debugAccessToken = 'tok';
        final dir = Directory.systemTemp.createTempSync('ua');
        addTearDown(() => dir.deleteSync(recursive: true));
        final off = (await t.runAsync(() async {
          final m = OfflineManager(_Backend(), dir: () async => dir, kv: MemoryKv());
          await m.init();
          return m;
        }))!;
        final app = AppState(settings, api, Player(api, settings), Likes(api), off);
        t.view.physicalSize = Size(w * 3, 800 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        await t.pumpWidget(App(
          state: app,
          child: MaterialApp(
            theme: Rave.dark,
            builder: (c, ch) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(sc)), child: ch!),
            home: const LibraryScreen(),
          ),
        ));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull);
        final title = find.text('YOUR COLLECTION');
        expect(title, findsOneWidget);
        _expectOneLine(t, title, w, sc);
      });
    }
  }
}
