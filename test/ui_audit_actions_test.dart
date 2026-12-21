import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/app_state.dart';
import 'package:rave_mobile/core/models.dart';
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/core/theme.dart';
import 'package:rave_mobile/offline/device_key.dart';
import 'package:rave_mobile/offline/gate.dart';
import 'package:rave_mobile/offline/license.dart';
import 'package:rave_mobile/offline/manager.dart';
import 'package:rave_mobile/offline/store.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:rave_mobile/screens/library.dart';
import 'package:rave_mobile/screens/now_playing.dart';
import 'package:rave_mobile/widgets/media.dart';
import 'package:rave_mobile/widgets/mini_player.dart';
import 'package:rave_mobile/widgets/motion.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Audit UI 21-12-2026: redundansi tombol dihapus + titik masuk Unduhan/offline (semua di balik OfflineGate).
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

DownloadRecord _rec(String id) {
  final lid = '${id.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}${id.codeUnitAt(id.length - 1).toRadixString(16).padLeft(4, '0')}-0000-0000-0000-000000000000';
  return DownloadRecord(
    licenseId: lid, userId: 'u1', kind: 'track', contentId: id, title: 'Lagu $id', subtitle: 'Artis', durationMs: 200000,
    file: '$lid.rofl', size: 3 * 1024 * 1024, license: const SignedLicense(alg: 'Ed25519', kid: 'k', payload: 'p', sig: 's'),
    expiresAt: DateTime.utc(2099), recheckAt: DateTime.utc(2099), downloadedAt: DateTime.utc(2026, 12, 20),
  );
}

Future<AppState> _app(WidgetTester t, {List<DownloadRecord> records = const [], bool authed = true}) async {
  SharedPreferences.setMockInitialValues({'locale': 'id'});
  final settings = await Settings.load();
  final api = Api(settings)..debugAccessToken = authed ? 'tok' : null;
  final dir = Directory.systemTemp.createTempSync('uaa');
  addTearDown(() => dir.deleteSync(recursive: true));
  final off = (await t.runAsync(() async {
    await DownloadStore(dir).save(records);
    final m = OfflineManager(_Backend(), dir: () async => dir, kv: MemoryKv());
    await m.init();
    return m;
  }))!;
  return AppState(settings, api, Player(api, settings), Likes(api), off);
}

Future<void> _mount(WidgetTester t, AppState app, Widget home, {double w = 360, double h = 800}) async {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(App(state: app, child: MaterialApp(theme: Rave.dark, home: home)));
  await t.pump(const Duration(milliseconds: 300));
}

const _playable = Playable(id: 't1', kind: 'track', title: 'The Thin Light Enters', subtitle: 'Psynada', durationMs: 243000);

void main() {
  setUp(() => RaveMotion.infinite = false);
  tearDown(OfflineGate.debugReset);

  for (final w in [360.0, 412.0]) {
    testWidgets('pemutar penuh ${w.toInt()} dp: hanya SATU tombol antrean', (t) async {
      final app = await _app(t);
      app.player.current = _playable;
      await _mount(t, app, const NowPlayingScreen(), w: w, h: 800);
      expect(find.byIcon(Icons.queue_music_rounded), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  for (final on in [false, true]) {
    testWidgets('pemutar penuh: label Offline saat putar lokal — gate ${on ? 'nyala' : 'mati'}', (t) async {
      OfflineGate.debugEnabled = on;
      final app = await _app(t);
      app.player.current = _playable;
      app.player.localPlayback = true;
      await _mount(t, app, const NowPlayingScreen(), h: 800);
      expect(find.byKey(const Key('np-offline')), on ? findsOneWidget : findsNothing);
    });

    testWidgets('mini player: tanda Offline saat putar lokal — gate ${on ? 'nyala' : 'mati'}', (t) async {
      OfflineGate.debugEnabled = on;
      final app = await _app(t);
      app.player.current = _playable;
      app.player.localPlayback = true;
      await _mount(t, app, const Scaffold(bottomNavigationBar: MiniPlayer()));
      final mark = find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Offline');
      expect(mark, on ? findsOneWidget : findsNothing);
    });

    testWidgets('Pustaka: titik masuk "Terunduh" + jumlah & ukuran, header hanya avatar/judul/tambah — gate ${on ? 'nyala' : 'mati'}', (t) async {
      OfflineGate.debugEnabled = on;
      final app = await _app(t, records: [_rec('a'), _rec('b')]);
      await _mount(t, app, const LibraryScreen());
      expect(find.byKey(const ValueKey('lib-downloads')), on ? findsOneWidget : findsNothing);
      if (on) {
        expect(find.text('Terunduh'), findsOneWidget);
        expect(find.textContaining('2 lagu'), findsOneWidget);
        expect(find.textContaining('6.0 MB'), findsOneWidget);
        expect(t.getSize(find.byKey(const ValueKey('lib-downloads'))).height, greaterThanOrEqualTo(48));
      }
      // Ikon header ambigu & gerigi ganda sudah tidak ada; pengaturan lewat avatar (≥48 dp).
      expect(find.byIcon(Icons.download_for_offline_outlined), findsNothing);
      expect(find.byIcon(Icons.settings_outlined), findsNothing);
      expect(t.getSize(find.byKey(const ValueKey('lib-avatar'))).shortestSide, greaterThanOrEqualTo(48));
    });
  }

  for (final on in [false, true]) {
    testWidgets('baris lagu: tanda tersimpan offline hanya untuk lagu terunduh — gate ${on ? 'nyala' : 'mati'}', (t) async {
      OfflineGate.debugEnabled = on;
      final app = await _app(t, records: [_rec('t1')]);
      final tr = [
        for (final id in ['t1', 't2']) Track(id: id, title: 'Lagu $id', durationMs: 1000, trackNumber: 1, explicit: false, hasLyrics: false, artist: const ArtistRef('a', 'Artis', 'a'), releaseId: '', releaseTitle: ''),
      ];
      await _mount(t, app, Scaffold(body: Column(children: [TrackTile(tracks: tr, index: 0), TrackTile(tracks: tr, index: 1)])));
      expect(find.byType(OfflineMark), on ? findsNWidgets(2) : findsNothing);
      expect(find.byIcon(Icons.download_done_rounded), on ? findsOneWidget : findsNothing);
      expect(find.byTooltip('Aksi lainnya'), findsNWidgets(2));
    });
  }
}
