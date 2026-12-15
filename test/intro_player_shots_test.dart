import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/app_state.dart';
import 'package:rave_mobile/core/models.dart';
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/core/theme.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:rave_mobile/screens/home.dart';
import 'package:rave_mobile/screens/intro.dart';
import 'package:rave_mobile/screens/now_playing.dart';
import 'package:rave_mobile/widgets/mini_player.dart';
import 'package:rave_mobile/widgets/motion.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _fonts() async {
  // Ikon Material dari SDK (hanya untuk tangkapan layar).
  final icons = File('${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
  }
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


Future<AppState> _app(WidgetTester t, {bool track = true}) async {
  await t.runAsync(_fonts);
  RaveMotion.infinite = false;
  SharedPreferences.setMockInitialValues({'locale': 'id'});
  final settings = await Settings.load();
  final api = Api(settings);
  final app = AppState(settings, api, Player(api, settings), Likes(api));
  if (track) app.player.current = const Playable(id: 't1', kind: 'track', title: 'The Thin Light Enters', subtitle: 'Psynada', durationMs: 243000);
  await app.cache.load('/v1/catalog/home?', () async => HomeData.fromJson(const {'quick_picks': [], 'sections': []}));
  return app;
}

final _key = GlobalKey();
Future<void> _mount(WidgetTester t, AppState app, Widget child, {double w = 412, double h = 915, bool light = false}) async {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  t.view.padding = const FakeViewPadding(top: 40 * 3, bottom: 20 * 3);
  addTearDown(t.view.reset);
  await t.pumpWidget(RepaintBoundary(key: _key, child: App(state: app, child: MaterialApp(debugShowCheckedModeBanner: false, theme: light ? Rave.light : Rave.dark, home: child))));
}

Future<void> _shot(WidgetTester t, String name) async {
  if (Platform.environment['RAVE_SHOTS'] != '1') return;
  await t.runAsync(() async {
    final img = await (_key.currentContext!.findRenderObject()! as dynamic).toImage(pixelRatio: 1.5) as ui.Image;
    final b = await img.toByteData(format: ui.ImageByteFormat.png);
    File('build/shots/$name.png')..createSync(recursive: true)..writeAsBytesSync(b!.buffer.asUint8List());
  });
}

void main() {
  for (final (w, h, light) in [(412.0, 915.0, false), (412.0, 915.0, true), (360.0, 640.0, false)]) {
    testWidgets('pemutar ${w.round()}×${h.round()} ${light ? 'terang' : 'gelap'}: tanpa overflow', (t) async {
      final app = await _app(t);
      await _mount(t, app, const NowPlayingScreen(), w: w, h: h, light: light);
      await t.pump(const Duration(milliseconds: 600));
      expect(t.takeException(), isNull);
      await _shot(t, 'np-${w.round()}${light ? '-light' : ''}');
    });
  }

  testWidgets('splash: logo jatuh, selesai sekali, bisa dilewati', (t) async {
    final app = await _app(t);
    var done = 0;
    await _mount(t, app, DarkZone(child: Splash(onDone: () => done++)));
    // Gambar aset didekode di luar waktu uji.
    await t.runAsync(() => precacheImage(const AssetImage('assets/brand/rave-logo-xl.webp'), _key.currentContext!));
    var at = 0;
    for (final ms in [400, 800, 1000, 1200, 1700, 2250]) {
      await t.pump(Duration(milliseconds: ms - at));
      at = ms;
      await _shot(t, 'splash-$ms');
    }
    expect(done, 0);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(done, 1);
    await t.tapAt(const Offset(200, 400));
    expect(done, 1, reason: 'ketukan setelah selesai tidak memanggil onDone lagi');
  });

  testWidgets('onboarding: logo & langkah', (t) async {
    final app = await _app(t);
    await _mount(t, app, DarkZone(child: Onboarding(onDone: () {})));
    await t.runAsync(() => precacheImage(const AssetImage('assets/brand/rave-logo-xl.webp'), _key.currentContext!));
    await t.pump(const Duration(milliseconds: 450));
    await _shot(t, 'ob-a');
    await t.pumpAndSettle();
    await _shot(t, 'ob-b');
    await t.tap(find.text('MULAI'));
    await t.pumpAndSettle();
    await _shot(t, 'ob-c');
    expect(t.takeException(), isNull);
  });

  for (final light in [false, true]) {
    testWidgets('beranda + mini-player ${light ? 'terang' : 'gelap'}', (t) async {
      final app = await _app(t);
      await _mount(t, app, const Scaffold(body: HomeScreen(), bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [MiniPlayer()])), light: light);
      await t.pump(const Duration(milliseconds: 900));
      await t.pump(const Duration(milliseconds: 900));
      expect(t.takeException(), isNull);
      await _shot(t, 'home-${light ? 'light' : 'dark'}');
    });
  }
}
