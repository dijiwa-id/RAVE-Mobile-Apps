import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/app_state.dart';
import 'package:rave_mobile/core/models.dart' show Me;
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/core/theme.dart';
import 'package:rave_mobile/offline/device_key.dart';
import 'package:rave_mobile/offline/gate.dart';
import 'package:rave_mobile/screens/library.dart';
import 'package:rave_mobile/offline/license.dart';
import 'package:rave_mobile/offline/manager.dart';
import 'package:rave_mobile/offline/store.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:rave_mobile/screens/downloads.dart';
import 'package:rave_mobile/widgets/motion.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

String _uuid(String id) => '${id.codeUnitAt(0).toRadixString(16).padLeft(8, '0')}-0000-0000-0000-000000000000';

DownloadRecord _rec(String id, DateTime exp, {int size = 3 * 1024 * 1024}) => DownloadRecord(
      licenseId: _uuid(id), userId: 'u1', kind: 'track', contentId: id, title: 'Lagu Panjang Sekali Judulnya Untuk Uji Luapan Teks $id',
      subtitle: 'Artis Dengan Nama Yang Sangat Panjang Juga', durationMs: 200000, file: '${_uuid(id)}.rofl', size: size,
      license: const SignedLicense(alg: 'Ed25519', kid: 'k', payload: 'p', sig: 's'), expiresAt: exp, recheckAt: exp, downloadedAt: DateTime.utc(2026, 12, 20),
    );

Future<AppState> _app(WidgetTester t, {List<DownloadRecord> records = const [], bool authed = true, String locale = 'id'}) async {
  SharedPreferences.setMockInitialValues({'locale': locale});
  final settings = await Settings.load();
  final api = Api(settings)..debugAccessToken = authed ? 'tok' : null;
  final dir = Directory.systemTemp.createTempSync('dls');
  addTearDown(() => dir.deleteSync(recursive: true));
  // Dibuat di zona asli: Future internal manajer tidak boleh terjebak di antrean mikrotugas FakeAsync.
  final off = (await t.runAsync(() async {
    await DownloadStore(dir).save(records);
    final m = OfflineManager(_Backend(), dir: () async => dir, kv: MemoryKv());
    await m.init();
    return m;
  }))!;
  return AppState(settings, api, Player(api, settings), Likes(api), off);
}

Future<void> _pump(WidgetTester t, AppState app, {double width = 360}) async {
  t.view.physicalSize = Size(width * 3, 800 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(App(state: app, child: MaterialApp(theme: Rave.dark, home: const DownloadsScreen())));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => RaveMotion.infinite = false);
  tearDown(OfflineGate.debugReset);

  testWidgets('kosong: ajakan mengunduh (ID)', (t) async {
    await _pump(t, await _app(t));
    expect(find.text('BELUM ADA UNDUHAN'), findsOneWidget);
    expect(find.textContaining('Premium'), findsOneWidget);
  });

  testWidgets('tamu: ajakan masuk', (t) async {
    await _pump(t, await _app(t, authed: false));
    expect(find.text('Masuk dulu untuk melihat unduhanmu.'), findsOneWidget);
  });

  testWidgets('daftar: judul panjang tanpa luapan di 360 dp, ukuran total, kedaluwarsa ditandai', (t) async {
    final app = await _app(t, records: [_rec('a', DateTime.utc(2099, 1, 31)), _rec('b', DateTime.utc(2020, 1, 1))]);
    await _pump(t, app);
    expect(t.takeException(), isNull);
    expect(find.textContaining('Berlaku sampai 31/01/2099'), findsOneWidget);
    expect(find.textContaining('Kedaluwarsa'), findsOneWidget);
    expect(find.textContaining('6.0 MB'), findsOneWidget);
    expect(find.byTooltip('Hapus unduhan'), findsNWidgets(2));
    expect(t.getSize(find.byTooltip('Hapus unduhan').first).height, greaterThanOrEqualTo(48));
  });

  testWidgets('hapus: konfirmasi dulu; batal tidak menghapus; setuju menutup dialog & menghapus entri', (t) async {
    final app = await _app(t, records: [_rec('a', DateTime.utc(2099, 1, 31))]);
    await _pump(t, app);
    await t.tap(find.byTooltip('Hapus unduhan'));
    await t.pumpAndSettle();
    expect(find.textContaining('dari perangkat ini?'), findsOneWidget);
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(find.textContaining('dari perangkat ini?'), findsNothing);
    expect(app.offline.records, hasLength(1));
    await t.tap(find.byTooltip('Hapus unduhan'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'Hapus unduhan'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('dari perangkat ini?'), findsNothing);
    expect(app.offline.records, isEmpty); // penghapusan berkas & indeks diuji lengkap di offline_test.dart
  });

  for (final on in [false, true]) {
    testWidgets('gerbang RAVE_OFFLINE=$on: tombol Unduhan di Pustaka ${on ? 'tampil' : 'tersembunyi'}', (t) async {
      OfflineGate.debugEnabled = on;
      final app = await _app(t);
      app.api.user = const Me(id: 'u1', email: 'a@b.c', displayName: 'A');
      t.view.physicalSize = const Size(360 * 3, 800 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(App(state: app, child: MaterialApp(theme: Rave.dark, home: const LibraryScreen())));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('lib-downloads')), on ? findsOneWidget : findsNothing); // baris "Terunduh" menggantikan ikon header
    });
  }
}
