import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/offline/device_key.dart';
import 'package:rave_mobile/offline/ecdh.dart';
import 'package:rave_mobile/offline/gate.dart';
import 'package:rave_mobile/offline/license.dart';
import 'package:rave_mobile/offline/manager.dart';
import 'package:rave_mobile/offline/ofl.dart';
import 'package:rave_mobile/offline/play_log.dart';
import 'package:rave_mobile/offline/store.dart';

/// Vektor uji dibuat dari kode server sungguhan (`packages/service-kit/src/offline.ts`: createOflEncryptor, wrapCek,
/// signLicense) — membuktikan kompatibilitas Dart ↔ Node, bukan hanya bolak-balik dengan implementasi sendiri.
/// Isi: berkas RAVEOFL1 (70.000 byte plaintext = 2 potongan), lisensi bertanda tangan, kunci perangkat ECDH P-256.
late final Map<String, dynamic> vec;
late final Uint8List ofl;
const user = 'user-1', device = 'dev-1', track = '11111111-2222-3333-4444-555555555555';

SignedLicense get signed => SignedLicense.fromJson(vec['license'] as Map<String, dynamic>);
List<int> get pubRaw => b64uDecode(vec['pubkey'] as String);

Future<P256Pair> devicePair() async => P256Pair(b64uDecode(vec['d']), b64uDecode(vec['x']), b64uDecode(vec['y']));

Future<Uint8List> cekOf() async => unwrapCek(await verifySignature(signed, pubRaw), await devicePair());

class FakeBackend implements OfflineBackend {
  FakeBackend({this.userId = user, this.fileBytes, this.sha, this.preparingFirst = 0});
  @override
  String? userId;
  Uint8List? fileBytes;
  String? sha;
  int preparingFirst;
  final calls = <String>[];
  @override
  Future<dynamic> request(String path, {String method = 'GET', Object? body}) async {
    calls.add('$method $path');
    if (path == '/v1/me/devices') return {'id': device};
    if (path == '/v1/offline/pubkey') return {'alg': 'Ed25519', 'kid': vec['license']['kid'], 'public_key': vec['pubkey']};
    if (path == '/v1/offline/licenses' && method == 'POST') {
      if (preparingFirst-- > 0) return {'status': 'preparing', 'retry_after_s': 1};
      final b = fileBytes ?? ofl;
      return {
        'id': 'aaaaaaaa-0000-0000-0000-000000000001',
        'status': 'ACTIVE',
        'license': vec['license'],
        'download': {'url': '/v1/catalog/media/ofl-x.rofl?exp=1&sig=2', 'size': b.length, 'sha256': sha ?? hex((await Sha256().hash(ofl)).bytes)},
      };
    }
    if (method == 'DELETE') return {'status': 'REVOKED'};
    throw StateError('rute tak terduga $path');
  }

  @override
  String absolute(String url) => 'https://rave.test$url';
  @override
  Future<http.StreamedResponse> fetch(String url) async {
    final b = fileBytes ?? ofl;
    return http.StreamedResponse(Stream.fromIterable([for (var i = 0; i < b.length; i += 20000) b.sublist(i, i + 20000 > b.length ? b.length : i + 20000)]), 200);
  }
}

/// FakeBackend + rute sinkron tahap 2 (offline-plays, recheck) yang bisa diskrip.
class ScriptBackend extends FakeBackend {
  ScriptBackend() : super();
  final uploads = <Map<String, dynamic>>[];
  Map<int, String> status = {};
  int failUploads = 0;
  Object? error;
  Map<String, dynamic>? recheck, lastRecheck;
  DateTime? next;
  @override
  Future<dynamic> request(String path, {String method = 'GET', Object? body}) async {
    if (path == '/v1/events/offline-plays') {
      if (failUploads-- > 0) throw const OfflineError();
      if (error != null) throw error!;
      final b = Map<String, dynamic>.from(body! as Map);
      uploads.add(b);
      return {'results': [for (final p in b['plays'] as List) {'seq': p['seq'], 'status': status[p['seq']] ?? 'accepted'}]};
    }
    if (path == '/v1/offline/recheck') {
      if (error != null) throw error!;
      lastRecheck = Map<String, dynamic>.from(body! as Map);
      calls.add('POST $path');
      return {'checked_at': DateTime.now().toUtc().toIso8601String(), 'next_recheck_at': next?.toIso8601String(), 'renewed': [], 'revoked': [], 'expired': [], 'unknown': [], 'unchanged': [], ...?recheck};
    }
    return super.request(path, method: method, body: body);
  }
}

MemoryKv seededKv([String u = user]) => MemoryKv()
  ..map[deviceKeyKey(u)] = jsonEncode({'d': vec['d'], 'x': vec['x'], 'y': vec['y']})
  ..map[deviceIdKey(u)] = device;

Future<OfflineManager> manager(Directory dir, FakeBackend be, {OfflineClock? clock, MemoryKv? kv0, bool auto = true}) async {
  final kv = kv0 ?? seededKv();
  final m = OfflineManager(be, dir: () async => dir, kv: kv, clock: clock, pollCap: const Duration(milliseconds: 1), autoUpload: auto);
  await m.init();
  return m;
}

Future<DownloadRecord> dl(OfflineManager m) => m.download(kind: 'track', id: track, title: 'Judul', subtitle: 'Artis', durationMs: 1000);

void main() {
  setUpAll(() {
    vec = jsonDecode(File('test/fixtures/vec.json').readAsStringSync()) as Map<String, dynamic>;
    ofl = File('test/fixtures/vec.ofl').readAsBytesSync();
  });

  group('berkas RAVEOFL1', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ofl'));
    tearDown(() => tmp.deleteSync(recursive: true));
    File put(List<int> b) => File('${tmp.path}/f.rofl')..writeAsBytesSync(b);

    test('header & ukuran dari server dikenali', () {
      final h = OflHeader.parse(ofl);
      expect((h.plainSize, h.chunks, h.fileSize), (70000, 2, ofl.length));
    });

    test('dekripsi penuh cocok dengan sha256 plaintext dari server; seek lintas potongan', () async {
      final r = await OflReader.open(put(ofl), await cekOf());
      final all = await r.readAll();
      expect(hex((await Sha256().hash(all)).bytes), vec['plain_sha256']);
      final bytes = await r.read(65000, 66000).fold<List<int>>([], (a, c) => a..addAll(c));
      expect(bytes, all.sublist(65000, 66000));
      expect(await r.read(69990).fold<List<int>>([], (a, c) => a..addAll(c)), all.sublist(69990));
      expect(await r.read(10, 10).toList(), isEmpty);
    });

    test('berkas diubah / terpotong / magic salah / kunci salah ditolak', () async {
      final cek = await cekOf();
      final flipped = Uint8List.fromList(ofl)..[100] ^= 1;
      await expectLater(OflReader.open(put(flipped), cek).then((r) => r.readAll()), throwsA(isA<OflException>()));
      await expectLater(OflReader.open(put(ofl.sublist(0, ofl.length - 5)), cek), throwsA(isA<OflException>()));
      final magic = Uint8List.fromList(ofl)..[0] = 0x58;
      await expectLater(OflReader.open(put(magic), cek), throwsA(isA<OflException>()));
      final reserved = Uint8List.fromList(ofl)..[9] = 1;
      await expectLater(OflReader.open(put(reserved), cek), throwsA(isA<OflException>()));
      await expectLater(OflReader.open(put(ofl), Uint8List(32)).then((r) => r.readAll()), throwsA(isA<OflException>()));
      // tukar urutan potongan terdeteksi (AAD memuat indeks)
      final swapped = Uint8List.fromList(ofl);
      final a = OflHeader.chunkSize + OflHeader.tag;
      final second = swapped.sublist(32 + a);
      swapped.setRange(32 + a, 32 + a + second.length, swapped.sublist(32, 32 + second.length));
      await expectLater(OflReader.open(put(swapped), cek).then((r) => r.readAll()), throwsA(isA<OflException>()));
    });
  });

  group('lisensi', () {
    test('tanda tangan Ed25519 dari server lolos; payload diubah / kid salah / kunci lain ditolak', () async {
      final p = await verifySignature(signed, pubRaw);
      expect((p.userId, p.deviceId, p.kind, p.contentId), (user, device, 'track', track));
      final bytes = b64uDecode(signed.payload);
      bytes[10] ^= 1;
      final bad = SignedLicense(alg: signed.alg, kid: signed.kid, payload: b64uEncode(bytes), sig: signed.sig);
      await expectLater(verifySignature(bad, pubRaw), throwsA(isA<LicenseException>().having((e) => e.fault, 'fault', LicenseFault.signature)));
      final otherKid = SignedLicense(alg: signed.alg, kid: '0000000000000000', payload: signed.payload, sig: signed.sig);
      await expectLater(verifySignature(otherKid, pubRaw), throwsA(isA<LicenseException>().having((e) => e.fault, 'fault', LicenseFault.kid)));
      final other = Uint8List.fromList(pubRaw)..[0] ^= 1;
      await expectLater(verifySignature(signed, other), throwsA(isA<LicenseException>()));
    });

    test('pengikatan: akun lain, perangkat lain, konten lain ditolak', () async {
      final p = await verifySignature(signed, pubRaw);
      checkBinding(p, userId: user, deviceId: device, kind: 'track', contentId: track);
      expect(() => checkBinding(p, userId: 'x', deviceId: device), throwsA(isA<LicenseException>().having((e) => e.fault, 'f', LicenseFault.user)));
      expect(() => checkBinding(p, userId: user, deviceId: 'x'), throwsA(isA<LicenseException>().having((e) => e.fault, 'f', LicenseFault.device)));
      expect(() => checkBinding(p, userId: user, deviceId: device, kind: 'episode', contentId: track), throwsA(isA<LicenseException>()));
    });

    test('CEK terbuka hanya dengan kunci perangkat & AAD konten yang benar', () async {
      final p = await verifySignature(signed, pubRaw);
      expect((await unwrapCek(p, await devicePair())).length, 32);
      await expectLater(unwrapCek(p, generateP256()), throwsA(isA<LicenseException>()));
      final json = jsonDecode(utf8.decode(b64uDecode(signed.payload))) as Map<String, dynamic>;
      json['track_id'] = '99999999-2222-3333-4444-555555555555'; // lisensi dipindah ke konten lain → AAD beda
      await expectLater(unwrapCek(LicensePayload.fromJson(json), await devicePair()), throwsA(isA<LicenseException>()));
    });
  });

  group('jam kebijakan', () {
    test('kedaluwarsa menurut jam perangkat atau waktu server terakhir', () {
      var now = DateTime.utc(2026, 12, 1);
      final c = OfflineClock(now: () => now);
      final exp = DateTime.utc(2026, 12, 31);
      c.ensureValid(exp);
      now = DateTime.utc(2026, 12, 31, 0, 0, 1);
      expect(() => c.ensureValid(exp), throwsA(isA<LicenseException>().having((e) => e.fault, 'f', LicenseFault.expired)));
      now = DateTime.utc(2026, 12, 1);
      final c2 = OfflineClock(now: () => now)..observe(server: DateTime.utc(2027, 1, 5)); // jam perangkat mundur dari server
      expect(c2.rolledBack, isTrue);
    });

    test('jam dimundurkan ditolak; koreksi kecil (NTP) ditoleransi; keadaan tahan restart', () {
      var now = DateTime.utc(2026, 12, 10, 12);
      final c = OfflineClock(now: () => now)..observe();
      now = DateTime.utc(2026, 12, 10, 11, 58);
      expect(c.rolledBack, isFalse);
      now = DateTime.utc(2026, 12, 9);
      expect(c.rolledBack, isTrue);
      expect(() => c.ensureValid(DateTime.utc(2099)), throwsA(isA<LicenseException>().having((e) => e.fault, 'f', LicenseFault.clock)));
      final restored = OfflineClock.fromJson(c.toJson(), now: () => now);
      expect(restored.rolledBack, isTrue);
    });
  });

  group('OfflineManager', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ofm'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('unduh (menunggu 202 dulu) → tersimpan terenkripsi → bisa dibuka & diputar → hapus', () async {
      final be = FakeBackend(preparingFirst: 1);
      final m = await manager(tmp, be);
      final seen = <String>[];
      m.addListener(() => seen.addAll(m.active.values.map((e) => e.phase)));
      final rec = await dl(m);
      expect(seen, containsAll(['preparing', 'file']));
      expect(be.calls.where((c) => c == 'POST /v1/offline/licenses'), hasLength(2));
      expect(m.has('track', track), isTrue);
      expect(m.active, isEmpty);
      final file = File('${tmp.path}/${rec.file}');
      expect(file.existsSync(), isTrue);
      expect(file.readAsBytesSync(), ofl); // disimpan apa adanya (masih terenkripsi), bukan plaintext
      expect(tmp.listSync().whereType<File>().where((f) => f.path.endsWith('.part')), isEmpty);

      final pb = await m.open('track', track);
      expect(hex((await Sha256().hash(await pb!.reader.readAll())).bytes), vec['plain_sha256']);

      // restart: indeks dimuat ulang dari disk
      final m2 = await manager(tmp, FakeBackend());
      expect(m2.records.single.contentId, track);
      expect(m2.canPlayOffline('track', track), isTrue);

      await m2.remove(m2.records.single);
      expect(file.existsSync(), isFalse);
      expect(m2.records, isEmpty);
    });

    test('sha256 tidak cocok → gagal, tidak ada berkas/rekaman tersisa', () async {
      final tampered = Uint8List.fromList(ofl)..[500] ^= 1;
      final m = await manager(tmp, FakeBackend(fileBytes: tampered));
      await expectLater(dl(m), throwsA(isA<DownloadFailure>().having((e) => e.code, 'code', 'license_hash')));
      expect(m.records, isEmpty);
      expect(tmp.listSync().whereType<File>().map((f) => f.uri.pathSegments.last).where((n) => n.endsWith('.part') || n.endsWith('.rofl')), isEmpty);
    });

    test('lisensi untuk pengguna lain ditolak saat unduh; unduhan akun lain dihapus saat ganti akun', () async {
      final m = await manager(tmp, FakeBackend(userId: 'orang-lain'));
      await expectLater(dl(m), throwsA(isA<DownloadFailure>().having((e) => e.code, 'code', 'license_user')));

      final ok = await manager(tmp, FakeBackend());
      final rec = await dl(ok);
      final switched = await manager(tmp, FakeBackend(userId: 'orang-lain'));
      expect(switched.records, isEmpty);
      expect(File('${tmp.path}/${rec.file}').existsSync(), isFalse);
    });

    test('kedaluwarsa: open() menolak & daftar menandai tak bisa diputar; jam mundur juga', () async {
      var now = DateTime.now().toUtc();
      final clock = OfflineClock(now: () => now);
      final m = await manager(tmp, FakeBackend(), clock: clock);
      final rec = await dl(m);
      expect(m.isUsable(rec), isTrue);
      now = DateTime.utc(2099, 1, 2);
      expect(m.isUsable(rec), isFalse);
      await expectLater(m.open('track', track), throwsA(isA<LicenseException>()));
      now = DateTime.now().toUtc().subtract(const Duration(days: 3));
      await expectLater(m.open('track', track), throwsA(isA<LicenseException>().having((e) => e.fault, 'f', LicenseFault.clock)));
    });

    test('hapus tetap berhasil lokal walau server tak terjangkau', () async {
      final be = _OfflineOnDelete();
      final m = await manager(tmp, be);
      final rec = await dl(m);
      await m.remove(rec);
      expect(m.records, isEmpty);
    });

    test('galat API (perangkat penuh) diteruskan dengan kode & pesan server; unduhan ganda ditolak', () async {
      final m = await manager(tmp, _Failing());
      await expectLater(dl(m), throwsA(isA<DownloadFailure>().having((e) => e.code, 'code', 'device_limit').having((e) => e.message, 'msg', 'Perangkat penuh')));
      expect(m.active, isEmpty);
    });

    test('indeks rusak tidak membuat aplikasi gagal & berkas yatim dibersihkan', () async {
      File('${tmp.path}/index.json').writeAsStringSync('{bukan json');
      File('${tmp.path}/sisa.part').writeAsBytesSync([1]);
      File('${tmp.path}/yatim.rofl').writeAsBytesSync([1]);
      final m = await manager(tmp, FakeBackend());
      expect(m.records, isEmpty);
      expect(File('${tmp.path}/sisa.part').existsSync(), isFalse);
      expect(File('${tmp.path}/yatim.rofl').existsSync(), isFalse);
    });
  });

  group('keamanan unduhan (review #1)', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ofs'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('A1: expires_at di index.json diubah ke masa depan → open() tetap menolak (payload bertanda tangan menang)', () async {
      final m = await manager(tmp, FakeBackend());
      await dl(m);
      final f = File('${tmp.path}/index.json');
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      for (final r in j['records'] as List) {
        (r as Map<String, dynamic>)['expires_at'] = '2200-01-01T00:00:00.000Z';
      }
      f.writeAsStringSync(jsonEncode(j));
      final m2 = await manager(tmp, FakeBackend(), clock: OfflineClock(now: () => DateTime.utc(2100, 1, 1)));
      expect(m2.records, hasLength(1));
      await expectLater(m2.open('track', track), throwsA(isA<LicenseException>().having((e) => e.fault, 'f', LicenseFault.expired)));
    });

    test('A2: ganti akun tanpa restart tidak menyentuh id/kunci akun A; sinkron akun membuang unduhan A', () async {
      final kv = seededKv();
      final be = FakeBackend();
      final m = await manager(tmp, be, kv0: kv);
      final rec = await dl(m);
      final keyBefore = kv.map[deviceKeyKey(user)], idBefore = kv.map[deviceIdKey(user)];
      be.userId = 'orang-lain';
      await expectLater(dl(m), throwsA(isA<DownloadFailure>())); // device baru B terdaftar, lisensi fixture milik A ditolak
      expect(kv.map[deviceKeyKey(user)], keyBefore);
      expect(kv.map[deviceIdKey(user)], idBefore);
      expect(kv.map[deviceKeyKey('orang-lain')], isNotNull);
      expect(File('${tmp.path}/${rec.file}').existsSync(), isTrue); // belum disinkronkan: unduhan A utuh
      be.userId = user;
      expect(await m.open('track', track), isNotNull);
      be.userId = 'orang-lain';
      await m.syncAccount();
      expect(m.records, isEmpty);
      expect(File('${tmp.path}/${rec.file}').existsSync(), isFalse);
      expect(kv.map[deviceKeyKey(user)], keyBefore);
    });

    test('A2: kunci/id global format lama dibuang bersih beserta unduhan', () async {
      final m0 = await manager(tmp, FakeBackend());
      final rec = await dl(m0);
      final kv = MemoryKv()..map['ofl_device_id'] = 'x'..map['ofl_device_key'] = 'y';
      final m = await manager(tmp, FakeBackend(), kv0: kv);
      expect(kv.map.containsKey('ofl_device_id'), isFalse);
      expect(kv.map.containsKey('ofl_device_key'), isFalse);
      expect(m.records, isEmpty);
      expect(File('${tmp.path}/${rec.file}').existsSync(), isFalse);
    });

    test('A2: kunci dibuat ulang → id perangkat dihapus & unduhan terikat kunci lama dibuang', () async {
      final kv = seededKv();
      final m = await manager(tmp, FakeBackend(), kv0: kv);
      final rec = await dl(m);
      kv.map.remove(deviceKeyKey(user)); // mis. kunci hilang setelah restore
      final m2 = await manager(tmp, FakeBackend(), kv0: kv);
      await expectLater(m2.open('track', track), throwsA(isA<LicenseException>()));
      expect(kv.map[deviceIdKey(user)], isNull);
      expect(m2.records, isEmpty);
      expect(File('${tmp.path}/${rec.file}').existsSync(), isFalse);
    });

    test('C3: galat baca SecureKv (PlatformException) → reset id/kunci & hapus unduhan bersih', () async {
      final kv = _ThrowingKv();
      kv.map.addAll(seededKv().map);
      final m = await manager(tmp, FakeBackend(), kv0: kv);
      final rec = await dl(m);
      kv.broken = true;
      final m2 = await manager(tmp, FakeBackend(), kv0: kv);
      await expectLater(m2.open('track', track), throwsA(isA<LicenseException>()));
      kv.broken = false;
      expect(m2.records, isEmpty);
      expect(File('${tmp.path}/${rec.file}').existsSync(), isFalse);
      expect(kv.map[deviceIdKey(user)], isNull);
    });

    test('A3: license_id / nama berkas tidak sah di indeks dibuang; fileOf menolak path traversal', () async {
      final m = await manager(tmp, FakeBackend());
      await dl(m);
      final f = File('${tmp.path}/index.json');
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final good = (j['records'] as List).first as Map<String, dynamic>;
      j['records'] = [
        {...good, 'file': '../../x.rofl'},
        {...good, 'license_id': 'bukan-uuid'},
        {...good, 'file': 'index.json'},
        good,
      ];
      f.writeAsStringSync(jsonEncode(j));
      final m2 = await manager(tmp, FakeBackend());
      expect(m2.records, hasLength(1));
      expect(() => DownloadStore(tmp).fileOf('../x.rofl'), throwsArgumentError);
      expect(() => DownloadStore(tmp).fileOf('a/b.rofl'), throwsArgumentError);
    });

    test('A3: kunci publik disimpan sebagai peta kid→kunci di SecureKv (bukan index.json) dan dipakai tanpa jaringan', () async {
      final kv = seededKv();
      final be = FakeBackend();
      final m = await manager(tmp, be, kv0: kv);
      await dl(m);
      final map = jsonDecode(kv.map['ofl_pub_keys']!) as Map<String, dynamic>;
      expect(map.keys.single, vec['license']['kid']);
      expect(File('${tmp.path}/index.json').readAsStringSync().contains('"pub"'), isFalse);
      final be2 = FakeBackend();
      final m2 = await manager(tmp, be2, kv0: kv);
      expect(await m2.open('track', track), isNotNull);
      expect(be2.calls.where((c) => c.contains('pubkey')), isEmpty);
    });

    test('A3: unduh ulang license_id sama → satu rekaman; polling 202 + device_not_found tidak saling mengganggu', () async {
      final m = await manager(tmp, FakeBackend(preparingFirst: 2));
      await dl(m);
      await dl(m);
      expect(m.records, hasLength(1));
      expect(tmp.listSync().whereType<File>().where((f) => f.path.endsWith('.rofl')), hasLength(1));
      final be = _DeviceGoneOnce(preparing: 1);
      final m2 = await manager(Directory.systemTemp.createTempSync('ofs2'), be);
      // kunci baru → CEK fixture tak terbuka (wajar); yang diuji: daftar ulang tepat sekali, lisensi diminta ulang sekali
      await expectLater(dl(m2), throwsA(isA<DownloadFailure>().having((e) => e.code, 'code', 'license_key')));
      expect(be.calls.where((c) => c == 'POST /v1/me/devices'), hasLength(1));
      expect(be.calls.where((c) => c == 'POST /v1/offline/licenses'), hasLength(2));
    });

    test('kecil: sweep menyapu index.json.tmp', () async {
      File('${tmp.path}/index.json.tmp').writeAsStringSync('{');
      await manager(tmp, FakeBackend());
      expect(File('${tmp.path}/index.json.tmp').existsSync(), isFalse);
    });

    test('C1c: putar lokal dicatat persisten (seq monoton per perangkat, format offline-plays) dan bertahan restart', () async {
      final m = await manager(tmp, FakeBackend());
      await dl(m);
      final pb = (await m.open('track', track))!;
      final t1 = (await m.beginPlay(pb))!;
      t1.setPlaying(true);
      await t1.finish();
      final t2 = (await m.beginPlay(pb))!;
      expect((t1.seq, t2.seq), (0, 1));
      final m2 = await manager(tmp, FakeBackend());
      final p = await m2.pendingPlays();
      expect(p, hasLength(2));
      expect(p[0], {
        'device_id': device, 'seq': 0, 'license_id': 'aaaaaaaa-0000-0000-0000-000000000001', 'track_id': track,
        'started_at': p[0]['started_at'], 'played_ms': p[0]['played_ms'],
      });
      expect(DateTime.parse(p[0]['started_at'] as String).isUtc, isTrue);
      final t3 = (await m2.beginPlay(await m2.open('track', track) as OflPlayback))!;
      expect(t3.seq, 2); // tidak pernah dipakai ulang setelah restart
    });
  });

  group('PlayLog / pencatat', () {
    test('played_ms hanya menghitung waktu playing, dipangkas, dan dibatasi umur entri', () async {
      final tmp = Directory.systemTemp.createTempSync('opl');
      addTearDown(() => tmp.deleteSync(recursive: true));
      var now = DateTime.utc(2026, 12, 21, 10);
      final log = PlayLog(tmp, now: () => now);
      final seq = await log.begin(deviceId: 'd', licenseId: 'l', kind: 'episode', contentId: 'e');
      final t = LocalPlayTracker(log, 'd', seq, now: () => now, every: const Duration(days: 1));
      t.setPlaying(true);
      now = now.add(const Duration(seconds: 40));
      t.setPlaying(false);
      now = now.add(const Duration(minutes: 5)); // jeda tak dihitung
      t.setPlaying(true);
      now = now.add(const Duration(seconds: 20));
      await t.finish();
      final p = (await log.pending()).single;
      expect(p['played_ms'], 60000);
      expect(p['episode_id'], 'e');
      expect(p.containsKey('track_id'), isFalse);
      now = now.add(const Duration(days: 36));
      await log.begin(deviceId: 'd', licenseId: 'l', kind: 'track', contentId: 't');
      expect(await log.pending(), hasLength(1)); // entri > 35 hari dibuang
    });
  });

  group('sinkron online (tahap 2): laporan putar & recheck', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ofs'));
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<OfflineManager> withPlays(ScriptBackend be, int n, {OfflineClock? clock}) async {
      final m = await manager(tmp, be, clock: clock, auto: false);
      await dl(m);
      final pb = (await m.open('track', track))!;
      for (var i = 0; i < n; i++) {
        final t = (await m.beginPlay(pb))!;
        t.setPlaying(true);
        await t.finish();
      }
      return m;
    }

    test('batch ≤ 200, urut seq; accepted/duplicate/rejected dihapus lokal; field sesuai kontrak', () async {
      final be = ScriptBackend();
      final m = await withPlays(be, 5);
      be.uploads.clear();
      be.status = {1: 'duplicate', 3: 'rejected'};
      final r = await m.uploadPlays(batchSize: 2);
      expect((r.accepted, r.duplicate, r.rejected), (3, 1, 1));
      expect(be.uploads.map((b) => (b['plays'] as List).map((p) => p['seq']).toList()), [[0, 1], [2, 3], [4]]);
      final p0 = (be.uploads.first['plays'] as List).first as Map;
      expect(be.uploads.first['device_id'], device);
      expect(p0.keys.toSet(), {'seq', 'license_id', 'track_id', 'started_at', 'played_ms'});
      expect(await m.pendingPlays(), isEmpty);
    });

    test('galat jaringan / 429 / 5xx: catatan dipertahankan, ada jeda (backoff), lalu terkirim ulang idempoten', () async {
      var now = DateTime.now().toUtc();
      final clock = OfflineClock(now: () => now);
      final be = ScriptBackend();
      final m = await withPlays(be, 2, clock: clock);
      be.uploads.clear();
      be.error = const OfflineError();
      await m.uploadPlays();
      expect(await m.pendingPlays(), hasLength(2));
      be.error = null;
      be.uploads.clear();
      await m.uploadPlays(); // masih dalam jeda
      expect(be.uploads, isEmpty);
      now = now.add(const Duration(minutes: 20));
      be.error = ApiError(429, 'terlalu sering', {'code': 'rate_limited', 'retry_after_s': 60});
      await m.uploadPlays();
      expect(await m.pendingPlays(), hasLength(2));
      be.error = null;
      now = now.add(const Duration(seconds: 61));
      await m.uploadPlays();
      expect(await m.pendingPlays(), isEmpty);
      be.uploads.clear();
      be.error = ApiError(502, 'hulu', {'code': 'upstream_error'});
      final m2 = await withPlays(be, 1, clock: clock);
      now = now.add(const Duration(hours: 1));
      await m2.uploadPlays();
      expect(await m2.pendingPlays(), hasLength(1));
    });

    test('400 membuang batch (tak diulang tanpa batas); putar yang sedang berjalan tidak diunggah; akun lain tak dikirim', () async {
      await PlayLog(tmp).begin(deviceId: 'dev-lain', licenseId: 'aaaaaaaa-0000-0000-0000-000000000009', kind: 'track', contentId: track);
      final be = ScriptBackend();
      final m = await withPlays(be, 1);
      final pb = (await m.open('track', track))!;
      final live = (await m.beginPlay(pb))!; // belum selesai
      be.uploads.clear();
      await m.uploadPlays();
      expect(be.uploads.single['plays'].map((p) => p['seq']), [0]); // seq berjalan tidak ikut
      expect((await m.pendingPlays()).where((p) => p['device_id'] == device).map((p) => p['seq']), [live.seq]);
      be.error = ApiError(400, 'tak valid');
      await live.finish();
      await m.uploadPlays();
      expect((await m.pendingPlays()).map((p) => p['device_id']), ['dev-lain']); // hanya milik akun lain yang tersisa
      be.error = null;
      be.uploads.clear();
      // catatan perangkat akun lain tidak dikirim atas nama akun aktif
      await m.uploadPlays();
      expect(be.uploads, isEmpty);
      be.userId = null; // tanpa akun
      await m.uploadPlays();
      expect(be.uploads, isEmpty);
    });

    test('syncOnline yang terpicu sebelum init selesai menunggu (tidak hilang diam-diam)', () async {
      final be = ScriptBackend();
      final m = await withPlays(be, 1);
      final late = OfflineManager(be, dir: () async => tmp, kv: seededKv(), autoUpload: false);
      final f = late.syncOnline(); // sebelum init
      be.uploads.clear();
      await late.init();
      await f;
      expect(be.uploads.single['plays'], hasLength(1));
      expect(await m.pendingPlays(), isNotNull);
    });

    test('recheck: tidak jatuh tempo → tak ada permintaan; renewed diverifikasi & disimpan; unchanged dibiarkan', () async {
      final be = ScriptBackend();
      final m = await manager(tmp, be);
      await dl(m);
      be.calls.clear();
      await m.recheckLicenses();
      expect(be.calls.where((c) => c.contains('recheck')), isEmpty);
      final lic = vec['license'];
      be.recheck = {'renewed': [{'license_id': 'aaaaaaaa-0000-0000-0000-000000000001', 'license': lic}], 'unchanged': []};
      var r = await m.recheckLicenses(force: true);
      expect((r.renewed, r.removed), (1, 0));
      expect(be.lastRecheck!['device_id'], device);
      expect(be.lastRecheck!['license_ids'], ['aaaaaaaa-0000-0000-0000-000000000001']);
      expect(m.canPlayOffline('track', track), isTrue);
      // tanda tangan rusak → lisensi lama dipertahankan
      final bad = Map<String, dynamic>.of(lic as Map<String, dynamic>)..['sig'] = b64uEncode(Uint8List(64));
      be.recheck = {'renewed': [{'license_id': 'aaaaaaaa-0000-0000-0000-000000000001', 'license': bad}]};
      be.next = null;
      r = await (await manager(tmp, be)).recheckLicenses(force: true);
      expect((r.renewed, r.removed), (0, 0));
      be.recheck = {'unchanged': ['aaaaaaaa-0000-0000-0000-000000000001']};
      r = await m.recheckLicenses(force: true);
      expect((r.renewed, r.removed), (0, 0));
      expect(m.has('track', track), isTrue);
    });

    test('recheck: revoked / expired / unknown menghapus berkas; id yang tak diminta diabaikan; 429 → jeda', () async {
      for (final key in ['revoked', 'expired', 'unknown']) {
        final be = ScriptBackend();
        final m = await manager(tmp, be);
        final rec = await dl(m);
        final id = rec.licenseId;
        be.recheck = {key: [if (key == 'revoked') {'license_id': id, 'reason': 'MEMBERSHIP'} else id, if (key != 'revoked') 'ffffffff-0000-0000-0000-000000000000']};
        final r = await m.recheckLicenses(force: true);
        expect(r.removed, 1, reason: key);
        expect(File('${tmp.path}/${rec.file}').existsSync(), isFalse, reason: key);
        expect(m.has('track', track), isFalse, reason: key);
        expect(await m.open('track', track), isNull);
      }
      final be = ScriptBackend();
      final m = await manager(tmp, be);
      await dl(m);
      be.error = ApiError(429, 'pelan', {'retry_after_s': 60});
      await m.recheckLicenses(force: true);
      be.error = null;
      be.calls.clear();
      await m.recheckLicenses();
      expect(be.calls.where((c) => c.contains('recheck')), isEmpty);
      expect(m.has('track', track), isTrue); // galat tidak menghapus apa pun
    });
  });

  test('gerbang RAVE_OFFLINE: default mati; bisa dinyalakan untuk uji', () {
    addTearDown(OfflineGate.debugReset);
    expect(OfflineGate.enabled, isFalse);
    OfflineGate.debugEnabled = true;
    expect(OfflineGate.enabled, isTrue);
  });

  test('ECDH P-256 pointycastle: kedua sisi menurunkan rahasia sama; titik di luar kurva ditolak', () {
    final a = generateP256(), b = generateP256();
    expect(ecdhP256(a.d, [4, ...b.x, ...b.y]), ecdhP256(b.d, [4, ...a.x, ...a.y]));
    expect(() => ecdhP256(a.d, [4, ...b.x, ...List<int>.filled(32, 7)]), throwsFormatException);
    expect(() => ecdhP256(a.d, [2, ...b.x]), throwsFormatException);
  });

  test('kunci perangkat: dibuat sekali, dipulihkan dari penyimpanan, titik publik 65 byte', () async {
    final kv = MemoryKv();
    final a = DeviceKey(kv, 'u1');
    final pub = b64uDecode(await a.publicKeyB64u());
    expect((pub.length, pub[0]), (65, 4));
    expect(await DeviceKey(kv, 'u1').publicKeyB64u(), b64uEncode(pub));
    await a.reset();
    expect(await DeviceKey(kv, 'u1').publicKeyB64u(), isNot(b64uEncode(pub)));
  });
}

class _OfflineOnDelete extends FakeBackend {
  @override
  Future<dynamic> request(String path, {String method = 'GET', Object? body}) {
    if (method == 'DELETE') throw const OfflineError();
    return super.request(path, method: method, body: body);
  }
}

class _Failing extends FakeBackend {
  @override
  Future<dynamic> request(String path, {String method = 'GET', Object? body}) async {
    if (path == '/v1/offline/licenses') throw ApiError(409, 'Perangkat penuh', {'code': 'device_limit'});
    return super.request(path, method: method, body: body);
  }
}

class _ThrowingKv extends MemoryKv {
  bool broken = false;
  @override
  Future<String?> read(String key) async {
    if (broken) throw StateError('PlatformException: keystore');
    return super.read(key);
  }
}

class _DeviceGoneOnce extends FakeBackend {
  _DeviceGoneOnce({int preparing = 0}) : super(preparingFirst: preparing);
  bool gone = false;
  @override
  Future<dynamic> request(String path, {String method = 'GET', Object? body}) async {
    if (path == '/v1/offline/licenses' && !gone) {
      gone = true;
      throw ApiError(404, 'Perangkat tidak ada', {'code': 'device_not_found'});
    }
    return super.request(path, method: method, body: body);
  }
}
