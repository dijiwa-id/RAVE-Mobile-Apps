import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/app_state.dart';
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/core/theme.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:rave_mobile/screens/intro.dart';
import 'package:rave_mobile/screens/now_playing.dart';
import 'package:rave_mobile/widgets/deck.dart';
import 'package:rave_mobile/widgets/motion.dart';
import 'package:rave_mobile/widgets/stamp_logo.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Splash berkarat + logo resmi: bisa dilewati, kurangi gerakan → statis lalu lanjut, varian logo mengikuti tema.
/// RAVE_SHOTS=1 → tangkapan beberapa frame splash, slide sambutan onboarding, dan Sedang Diputar ke build/shots.
final _shots = Platform.environment['RAVE_SHOTS'] == '1';

Future<void> _fonts() async {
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
  final icons = File('${Platform.environment['FLUTTER_ROOT'] ?? r'C:\Users\Melod\rave-mobile-tools\flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await l.load();
  }
}

Future<AppState> _state() async {
  SharedPreferences.setMockInitialValues({'locale': 'id', 'server': 'http://127.0.0.1:9'});
  final settings = await Settings.load();
  final api = Api(settings);
  return AppState(settings, api, Player(api, settings), Likes(api));
}

final _key = GlobalKey();

Future<void> _pump(WidgetTester t, AppState app, Widget home, {bool light = false, bool reduced = false}) async {
  t.view.physicalSize = const Size(412 * 3, 892 * 3);
  t.view.devicePixelRatio = 3;
  t.view.padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
  addTearDown(t.view.reset);
  await t.pumpWidget(RepaintBoundary(
    key: _key,
    child: App(
      state: app,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: light ? Rave.light : Rave.dark,
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: reduced), child: child!),
        home: home,
      ),
    ),
  ));
}

Future<void> _shot(WidgetTester t, String name) async {
  if (!_shots) return;
  await t.runAsync(() async {
    // Biarkan aset gambar (logo webp) selesai didekode sebelum ditangkap.
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await t.pump();
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await boundary.toImage(pixelRatio: 1.5);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File('build/shots/rusty/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  setUp(() => RaveMotion.infinite = false);

  for (final light in [false, true]) {
    final mode = light ? 'light' : 'dark';
    testWidgets('splash $mode: logo resmi sesuai tema, lanjut setelah animasi', (t) async {
      if (_shots) await t.runAsync(_fonts);
      final app = await _state();
      var done = 0;
      await _pump(t, app, Splash(onDone: () => done++), light: light);
      final logo = t.widget<Image>(find.descendant(of: find.byType(StampLogo), matching: find.byType(Image)));
      expect((logo.image as AssetImage).assetName, light ? StampLogo.onLight : StampLogo.dark);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'RAVE' && (w.properties.image ?? false)), findsOneWidget);
      for (final ms in [300, 900, 1250, 1500, 2000, 2550]) {
        await t.pump(Duration(milliseconds: _gap(ms)));
        await _shot(t, 'splash-$mode-${ms.toString().padLeft(4, '0')}');
      }
      expect(done, 0);
      await t.pump(const Duration(milliseconds: 200));
      expect(done, 1);
    });
  }

  testWidgets('splash dapat dilewati (ketuk) dan onDone hanya sekali', (t) async {
    final app = await _state();
    var done = 0;
    await _pump(t, app, Splash(onDone: () => done++));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('LEWATI'));
    expect(done, 1);
    await t.pump(const Duration(seconds: 3));
    expect(done, 1);
  });

  testWidgets('kurangi gerakan: splash statis (logo langsung tampil) lalu lanjut', (t) async {
    final app = await _state();
    var done = 0;
    await _pump(t, app, Splash(onDone: () => done++), reduced: true);
    await t.pump();
    final op = t.widgetList<Opacity>(find.ancestor(of: find.byType(StampLogo), matching: find.byType(Opacity))).first;
    expect(op.opacity, 1);
    expect(done, 0);
    await t.pump(const Duration(milliseconds: 950));
    expect(done, 1);
  });

  testWidgets('onboarding: logo resmi dicap di slide sambutan', (t) async {
    if (_shots) await t.runAsync(_fonts);
    final app = await _state();
    await _pump(t, app, DarkZone(child: Onboarding(onDone: () {})));
    await t.pump(const Duration(milliseconds: 200));
    await _shot(t, 'onboarding-welcome-stamp');
    await t.pump(const Duration(milliseconds: 800));
    expect(find.byType(StampLogo), findsOneWidget);
    await _shot(t, 'onboarding-welcome');
  });

  for (final light in [false, true]) {
    testWidgets('Sedang Diputar berkarat (${light ? 'terang' : 'gelap'})', (t) async {
      if (_shots) await t.runAsync(_fonts);
      final app = await _state();
      app.player.current = const Playable(id: 't1', kind: 'track', title: 'Senja di Pelabuhan Tua', subtitle: 'Senja Kolektif', durationMs: 214000);
      // Tekstur foto tuts (baja sikat + karat CC0) dimuat nyata agar muka tuts logam ikut teruji/tertangkap.
      await t.runAsync(MetalTex.load);
      expect(MetalTex.ready.value, isTrue);
      await _pump(t, app, const NowPlayingScreen(), light: light);
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('SHUFFLE'), findsOneWidget);
      expect(find.text('PLAY'), findsOneWidget);
      expect(find.text('SENJA DI PELABUHAN TUA'), findsOneWidget);
      await _shot(t, 'now-playing-${light ? 'light' : 'dark'}');
    });
  }
}

/// Selisih waktu dari frame sebelumnya pada urutan tangkapan splash.
int _gap(int ms) => switch (ms) { 300 => 300, 900 => 600, 1250 => 350, 1500 => 250, 2000 => 500, _ => 550 };
