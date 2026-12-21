import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/api.dart';
import '../core/models.dart' show Json;
import '../core/version.dart';
import 'device_key.dart';
import 'license.dart';
import 'ofl.dart';
import 'play_log.dart';
import 'store.dart';

/// Galat unduhan yang siap tampil (pesan sudah manusiawi: dari `detail` server atau teks umum).
class DownloadFailure implements Exception {
  const DownloadFailure(this.message, {this.code, this.offline = false, this.retryAfter});
  final String message;
  final String? code;
  final bool offline;
  final Duration? retryAfter;
  @override
  String toString() => message;
}

/// Pintu ke API/jaringan; dipisah agar logika unduh bisa diuji tanpa jaringan.
abstract class OfflineBackend {
  String? get userId;
  Future<dynamic> request(String path, {String method = 'GET', Object? body});
  String absolute(String url);
  Future<http.StreamedResponse> fetch(String url);
}

class ApiBackend implements OfflineBackend {
  ApiBackend(this.api);
  final Api api;
  final _client = http.Client();
  @override
  String? get userId => api.user?.id;
  @override
  Future<dynamic> request(String path, {String method = 'GET', Object? body}) =>
      api.request<dynamic>(path, method: method, body: body, timeout: const Duration(seconds: 25));
  @override
  String absolute(String url) => api.media(url)!;
  @override
  Future<http.StreamedResponse> fetch(String url) => _client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 30));
}

/// Ringkasan satu putaran unggah laporan putar offline.
class PlayUploadResult {
  const PlayUploadResult({this.sent = 0, this.accepted = 0, this.duplicate = 0, this.rejected = 0});
  final int sent, accepted, duplicate, rejected;
}

/// Ringkasan satu putaran recheck lisensi.
class RecheckResult {
  const RecheckResult({this.renewed = 0, this.removed = 0});
  final int renewed, removed;
}

/// Kemajuan unduhan satu konten.
class DownloadProgress {
  const DownloadProgress(this.phase, this.title, [this.fraction]);
  final String title;
  /// `device` · `license` · `preparing` · `file`
  final String phase;
  final double? fraction;
}

/// Hasil [OfflineManager.open]: berkas siap diputar (dekripsi per potongan) + metadata.
class OflPlayback {
  const OflPlayback(this.record, this.reader, this.deviceId);
  final DownloadRecord record;
  final OflReader reader;
  final String deviceId;
}

/// Unduhan offline (ADR-0004), irisan 1: unduh satu konten, daftar, hapus, buka untuk diputar.
/// Berkas = `RAVEOFL1` terenkripsi; CEK tidak pernah disimpan polos (dibuka dari lisensi dengan kunci perangkat saat memutar).
class OfflineManager extends ChangeNotifier {
  OfflineManager(this.backend, {Future<Directory> Function()? dir, SecretKv? kv, OfflineClock? clock, this.pollCap = const Duration(seconds: 10), this.maxPolls = 12, this.autoUpload = true})
      : _dir = dir ?? _defaultDir,
        _kv = kv ?? const SecureKv(),
        clock = clock ?? OfflineClock();

  final OfflineBackend backend;
  final Future<Directory> Function() _dir;
  final SecretKv _kv;
  final _keys = <String, DeviceKey>{};
  PlayLog? _plays;
  String? _syncedUser;
  final OfflineClock clock;
  final Duration pollCap;
  final int maxPolls;

  /// Unggah laporan otomatis begitu putar lokal selesai (dimatikan hanya di uji).
  final bool autoUpload;

  static Future<Directory> _defaultDir() async => Directory('${(await getApplicationSupportDirectory()).path}/offline');

  DownloadStore? _store;
  List<DownloadRecord> _all = [];
  Map<String, dynamic> _meta = {};
  bool ready = false;
  final _readyDone = Completer<void>();

  /// Selesai saat [init] tuntas (sinkron yang terpicu lebih awal dari init menunggu, bukan hilang diam-diam).
  Future<void> get whenReady => _readyDone.future;
  final active = <String, DownloadProgress>{};

  /// Unduhan milik akun yang sedang masuk (terbaru dulu).
  List<DownloadRecord> get records {
    final u = backend.userId;
    return [for (final r in _all) if (r.userId == u) r]..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
  }

  int get totalBytes => records.fold(0, (a, r) => a + r.size);

  DownloadRecord? find(String kind, String id) {
    final u = backend.userId;
    for (final r in _all) {
      if (r.userId == u && r.kind == kind && r.contentId == id) return r;
    }
    return null;
  }

  bool has(String kind, String id) => find(kind, id) != null;

  /// Lisensi masih berlaku menurut jam kebijakan (tanpa membuka kunci).
  bool isUsable(DownloadRecord r) {
    if (clock.rolledBack) return false;
    return clock.effective.isBefore(r.expiresAt);
  }

  Future<DownloadStore> _st() async => _store ??= DownloadStore(await _dir());
  Future<PlayLog> _pl() async => _plays ??= PlayLog((await _st()).dir, now: () => clock.now);

  /// Kunci ECDH per pengguna (akun lain tak boleh memakai/menimpa kunci ini).
  DeviceKey _keyFor(String userId) => _keys[userId] ??= DeviceKey(_kv, userId, onRegenerated: () => _dropUserDownloads(userId));

  /// Muat indeks, pulihkan jam kebijakan, buang unduhan akun lain & berkas sisa. Aman dipanggil berulang.
  Future<void> init() async {
    final st = await _st();
    _all = await st.load();
    _meta = {...?await st.loadMeta()};
    final c = OfflineClock.fromJson(_meta['clock'] as Map<String, dynamic>?);
    clock.deviceSeen ??= c.deviceSeen;
    if (c.serverSeen != null && (clock.serverSeen == null || c.serverSeen!.isAfter(clock.serverSeen!))) clock.serverSeen = c.serverSeen;
    clock.observe();
    _meta.remove('pub'); // format lama (satu kunci di index.json): kunci publik kini di penyimpanan rahasia
    await _purgeLegacy(st);
    await _dropForeign(st);
    await st.sweep(_all);
    await _persist();
    ready = true;
    if (!_readyDone.isCompleted) _readyDone.complete();
    notifyListeners();
  }

  /// Dipanggil saat masuk/ganti akun (tanpa restart): buang unduhan akun lain. Kunci & id perangkat akun lain TIDAK disentuh.
  Future<void> syncAccount() async {
    await whenReady;
    if (backend.userId == _syncedUser) return;
    final st = await _st();
    await _dropForeign(st);
    await st.sweep(_all);
    await _persist();
    notifyListeners();
  }

  /// Lisensi akun lain di perangkat ini → tolak & hapus (ADR §Kewajiban klien).
  Future<void> _dropForeign(DownloadStore st) async {
    final u = backend.userId;
    _syncedUser = u;
    if (u == null) return;
    final foreign = _all.where((r) => r.userId != u).toList();
    for (final r in foreign) {
      await st.deleteFile(r.file);
    }
    if (foreign.isNotEmpty) _all = [for (final r in _all) if (r.userId == u) r];
  }

  /// Kunci/id perangkat global format lama (sebelum per-pengguna): tak diketahui pemiliknya → buang bersih beserta unduhan.
  Future<void> _purgeLegacy(DownloadStore st) async {
    String? id, key;
    try {
      id = await _kv.read('ofl_device_id');
      key = await _kv.read('ofl_device_key');
    } catch (_) {}
    if (id == null && key == null) return;
    for (final k in const ['ofl_device_id', 'ofl_device_key']) {
      try {
        await _kv.delete(k);
      } catch (_) {}
    }
    for (final r in _all) {
      await st.deleteFile(r.file);
    }
    _all = [];
  }

  /// Unduhan satu pengguna tak terbuka lagi (kunci/id perangkat hilang atau dibuat ulang) → hapus bersih.
  Future<void> _dropUserDownloads(String userId) async {
    final st = await _st();
    final mine = _all.where((r) => r.userId == userId).toList();
    for (final r in mine) {
      await st.deleteFile(r.file);
    }
    if (mine.isEmpty) return;
    _all = [for (final r in _all) if (r.userId != userId) r];
    await _persist();
    notifyListeners();
  }

  Future<void> _writing = Future.value();

  /// Tulis indeks; diserialkan agar dua penulisan bersamaan tidak berebut berkas sementara.
  Future<void> _persist() {
    final next = _writing.catchError((Object _) {}).then((_) async {
      _meta['clock'] = clock.toJson();
      await (await _st()).save(_all, meta: _meta);
    });
    return _writing = next;
  }

  // ---- Perangkat & kunci publik lisensi ----
  final _deviceIds = <String, String>{};

  /// Baca id perangkat; galat penyimpanan (mis. PlatformException setelah restore) → reset bersih id, kunci & unduhan pengguna.
  Future<String?> _readDeviceId(String userId) async {
    final cached = _deviceIds[userId];
    if (cached != null) return cached;
    try {
      final id = await _kv.read(deviceIdKey(userId));
      if (id != null) _deviceIds[userId] = id;
      return id;
    } catch (_) {
      await _forgetDevice(userId);
      return null;
    }
  }

  Future<String> _ensureDevice(String userId) async {
    await _keyFor(userId).pair(); // kunci dulu: bila dibuat ulang, id lama otomatis dihapus & unduhan lama dibuang
    final cached = await _readDeviceId(userId);
    if (cached != null) return cached;
    final r = await backend.request('/v1/me/devices', method: 'POST', body: {
      'platform': 'android',
      'name': 'Android · RAVE Mobile',
      'public_key': await _keyFor(userId).publicKeyB64u(),
      'app_version': '$appVersion+$appBuild',
    }) as Json;
    final id = r['id'] as String;
    await _kv.write(deviceIdKey(userId), id);
    return _deviceIds[userId] = id;
  }

  /// Perangkat hilang/rusak: hapus id & kunci pengguna ini, dan unduhannya (CEK terikat kunci lama, tak bisa dibuka lagi).
  Future<void> _forgetDevice(String userId) async {
    _deviceIds.remove(userId);
    try {
      await _kv.delete(deviceIdKey(userId));
    } catch (_) {}
    await _keyFor(userId).reset();
    await _dropUserDownloads(userId);
  }

  /// Peta kid → kunci publik Ed25519 mentah (kid dihitung LOKAL dari kuncinya), di penyimpanan rahasia — bukan index.json.
  /// Banyak entri agar lisensi lama tetap terverifikasi setelah rotasi kunci server.
  Map<String, List<int>>? _pubs;
  static const _pubsKey = 'ofl_pub_keys';

  Future<Map<String, List<int>>> _loadPubs() async {
    final cached = _pubs;
    if (cached != null) return cached;
    final m = <String, List<int>>{};
    try {
      final raw = await _kv.read(_pubsKey);
      if (raw != null) {
        for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries) {
          final k = b64uDecode(e.value as String);
          if (k.length == 32) m[e.key] = k;
        }
      }
    } catch (_) {} // rusak/tak terbaca → kosong; diambil ulang dari server
    return _pubs = m;
  }

  /// Kunci publik untuk [kid]: peta lokal; tak dikenal → ambil dari server (sekali) lalu simpan di bawah kid hasil hitungan lokal.
  Future<List<int>> _pubFor(String kid) async {
    final pubs = await _loadPubs();
    final known = pubs[kid];
    if (known != null) return known;
    final j = await backend.request('/v1/offline/pubkey') as Json;
    if (j['alg'] != 'Ed25519') throw const LicenseException(LicenseFault.signature, 'alg pubkey');
    final raw = b64uDecode(j['public_key'] as String);
    if (raw.length != 32) throw const LicenseException(LicenseFault.signature, 'pubkey');
    pubs[await keyIdOf(raw)] = raw;
    try {
      await _kv.write(_pubsKey, jsonEncode({for (final e in pubs.entries) e.key: b64uEncode(e.value)}));
    } catch (_) {}
    final found = pubs[kid];
    if (found == null) throw const LicenseException(LicenseFault.kid);
    return found;
  }

  Future<LicensePayload> _verify(SignedLicense lic) async => verifySignature(lic, await _pubFor(lic.kid));

  // ---- Unduh ----
  /// Unduh satu lagu/episode. Melempar [DownloadFailure] dengan pesan siap tampil.
  Future<DownloadRecord> download({
    required String kind, required String id, required String title, required String subtitle, required int durationMs,
    String? imageUrl, String? artistKey, String? releaseId,
    String Function(String code)? describe,
  }) async {
    final userId = backend.userId;
    if (userId == null) throw const DownloadFailure('login', code: 'login_required');
    final key = '$kind:$id';
    if (active.containsKey(key)) throw const DownloadFailure('busy', code: 'busy');
    void step(String phase, [double? f]) {
      active[key] = DownloadProgress(phase, title, f);
      notifyListeners();
    }

    final st = await _st();
    File? part;
    try {
      step('device');
      String deviceId;
      try {
        deviceId = await _ensureDevice(userId);
      } on ApiError catch (e) {
        throw _fail(e);
      }
      Json lic;
      var polls = 0; // berapa kali server menjawab "sedang disiapkan"
      var reregistered = false; // daftar ulang perangkat paling banyak sekali
      while (true) {
        step(polls == 0 ? 'license' : 'preparing');
        try {
          lic = await backend.request('/v1/offline/licenses', method: 'POST', body: {'device_id': deviceId, kind == 'track' ? 'track_id' : 'episode_id': id}) as Json;
        } on ApiError catch (e) {
          if (e.code == 'device_not_found' && !reregistered) {
            reregistered = true;
            await _forgetDevice(userId); // perangkat hilang di server → daftar ulang dengan kunci baru
            try {
              deviceId = await _ensureDevice(userId);
            } on ApiError catch (e2) {
              throw _fail(e2);
            }
            continue;
          }
          throw _fail(e);
        }
        if (lic['status'] != 'preparing') break;
        if (++polls > maxPolls) throw const DownloadFailure('preparing', code: 'preparing_timeout');
        final secs = (lic['retry_after_s'] as num?)?.toInt() ?? 3;
        await Future<void>.delayed(Duration(milliseconds: (secs * 1000).clamp(0, pollCap.inMilliseconds)));
      }

      step('license');
      final signed = SignedLicense.fromJson(lic['license'] as Map<String, dynamic>);
      final payload = await _verify(signed);
      checkBinding(payload, userId: userId, deviceId: deviceId, kind: kind, contentId: id);
      clock.observe(server: payload.issuedAt);
      if (!payload.expiresAt.isAfter(clock.effective)) throw const LicenseException(LicenseFault.expired);
      final dl = lic['download'] as Map<String, dynamic>;
      if ((dl['sha256'] as String).toLowerCase() != payload.artifactSha256 || (dl['size'] as num).toInt() != payload.artifactSize) {
        throw const LicenseException(LicenseFault.hash, 'meta unduhan ≠ lisensi');
      }

      part = st.fileOf('${payload.licenseId}.part');
      await st.dir.create(recursive: true);
      await _fetchTo(part, backend.absolute(dl['url'] as String), payload.artifactSize, (f) => step('file', f));
      if (await sha256OfFile(part) != payload.artifactSha256) throw const LicenseException(LicenseFault.hash, 'sha256 berkas');

      // Buka kunci & dekripsi uji sebelum diterima: header/ukuran valid dan CEK benar.
      final cek = await unwrapCek(payload, await _keyFor(userId).pair());
      final reader = await OflReader.open(part, cek);
      if (reader.plainSize != payload.plainSize) throw const LicenseException(LicenseFault.hash, 'plain_size');
      await reader.read(0, 1).drain<void>();

      final name = '${payload.licenseId}.rofl';
      await part.rename(st.fileOf(name).path);
      part = null;
      final rec = DownloadRecord(
        licenseId: payload.licenseId, userId: userId, kind: kind, contentId: id, title: title, subtitle: subtitle, durationMs: durationMs,
        file: name, size: payload.artifactSize, license: signed, expiresAt: payload.expiresAt, recheckAt: payload.recheckAt, downloadedAt: clock.now,
        imageUrl: imageUrl, artistKey: artistKey, releaseId: releaseId,
      );
      // Unduh ulang: satu rekaman per konten (juga bila server mengembalikan license_id yang sama).
      final old = [for (final r in _all) if ((r.userId == userId && r.kind == kind && r.contentId == id) || r.licenseId == rec.licenseId) r];
      _all = [for (final r in _all) if (!old.contains(r)) r, rec];
      for (final o in old) {
        if (o.file != name) await st.deleteFile(o.file);
      }
      await _persist();
      return rec;
    } on DownloadFailure {
      rethrow;
    } on LicenseException catch (e) {
      throw DownloadFailure(e.fault.name, code: 'license_${e.fault.name}');
    } on OflException {
      throw const DownloadFailure('file', code: 'file_invalid');
    } on OfflineError {
      throw const DownloadFailure('offline', code: 'offline', offline: true);
    } on SocketException {
      throw const DownloadFailure('offline', code: 'offline', offline: true);
    } on TimeoutException {
      throw const DownloadFailure('offline', code: 'offline', offline: true);
    } on http.ClientException {
      throw const DownloadFailure('offline', code: 'offline', offline: true);
    } on FileSystemException {
      throw const DownloadFailure('storage', code: 'storage');
    } finally {
      if (part != null) {
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
      }
      active.remove(key);
      notifyListeners();
    }
  }

  DownloadFailure _fail(ApiError e) {
    final ra = e.problem['retry_after_s'];
    return DownloadFailure(e.message, code: e.code ?? 'http_${e.status}', retryAfter: ra is num ? Duration(seconds: ra.toInt()) : null);
  }

  Future<void> _fetchTo(File dest, String url, int expected, void Function(double) onProgress) async {
    final r = await backend.fetch(url);
    if (r.statusCode != 200) {
      await r.stream.drain<void>();
      throw DownloadFailure('http ${r.statusCode}', code: r.statusCode == 403 ? 'url_expired' : 'http_${r.statusCode}');
    }
    final sink = dest.openWrite();
    var got = 0;
    try {
      await for (final c in r.stream) {
        got += c.length;
        if (got > expected) throw const DownloadFailure('size', code: 'file_invalid'); // lebih besar dari yang dilisensikan
        sink.add(c);
        onProgress(expected == 0 ? 0 : got / expected);
      }
    } finally {
      await sink.close();
    }
    if (got != expected) throw const DownloadFailure('size', code: 'file_invalid');
  }

  // ---- Hapus ----
  /// Hapus berkas lokal lebih dulu (selalu berhasil, juga saat offline); beri tahu server bila bisa agar kuota perangkat lepas.
  Future<void> remove(DownloadRecord r) async {
    _all = [for (final x in _all) if (x.licenseId != r.licenseId) x];
    await (await _st()).deleteFile(r.file);
    await _persist();
    notifyListeners();
    try {
      await backend.request('/v1/offline/licenses/${r.licenseId}', method: 'DELETE');
    } catch (_) {
      // Offline/galat: lisensi di server kedaluwarsa sendiri; sinkron pencabutan menyusul (tindak lanjut).
    }
  }

  Future<void> removeAll() async {
    for (final r in List.of(records)) {
      await remove(r);
    }
  }

  // ---- Putar ----
  /// Siapkan pemutaran dari berkas lokal. Memverifikasi: jam, tanda tangan, pemilik, perangkat, konten, CEK. Melempar [LicenseException].
  Future<OflPlayback?> open(String kind, String id) async {
    final r = find(kind, id);
    if (r == null) return null;
    clock.observe();
    final userId = backend.userId;
    final deviceId = userId == null ? null : await _readDeviceId(userId);
    if (userId == null || deviceId == null) throw const LicenseException(LicenseFault.device);
    // Sumber kebenaran = payload bertanda tangan `p`; kolom di index.json (tak ditandatangani) hanya untuk tampilan.
    final p = await _verify(r.license);
    checkBinding(p, userId: userId, deviceId: deviceId, kind: kind, contentId: id);
    if (p.licenseId != r.licenseId) throw const LicenseException(LicenseFault.content);
    clock.ensureValid(p.expiresAt);
    final cek = await unwrapCek(p, await _keyFor(userId).pair());
    final file = (await _st()).fileOf(r.file);
    if (!await file.exists()) {
      _all = [for (final x in _all) if (x.licenseId != r.licenseId) x];
      await _persist();
      notifyListeners();
      return null;
    }
    final reader = await OflReader.open(file, cek);
    await _persist();
    return OflPlayback(r, reader, deviceId);
  }

  /// Catat awal putar lokal di log persisten (dikirim belakangan lewat `POST /v1/events/offline-plays`; unggahan = tindak lanjut).
  /// Mengembalikan pencatat lama dengar; null bila log gagal ditulis (putar tetap jalan).
  Future<LocalPlayTracker?> beginPlay(OflPlayback pb) async {
    try {
      final log = await _pl();
      final seq = await log.begin(deviceId: pb.deviceId, licenseId: pb.record.licenseId, kind: pb.record.kind, contentId: pb.record.contentId, startedAt: clock.now);
      final tag = '${pb.deviceId}:$seq';
      _live.add(tag);
      return LocalPlayTracker(log, pb.deviceId, seq, onDone: () {
        _live.remove(tag);
        if (autoUpload) unawaited(uploadPlays().catchError((Object _) => const PlayUploadResult()));
      });
    } catch (_) {
      return null;
    }
  }

  /// Putar yang masih berjalan (`deviceId:seq`): jangan diunggah dulu, lama dengarnya belum final.
  final _live = <String>{};

  /// Log putar lokal yang menunggu unggah.
  Future<List<Map<String, dynamic>>> pendingPlays() async => (await _pl()).pending();


  // ---- Sinkron saat online: laporan putar & recheck (ADR-0004 §Kewajiban klien) ----
  DateTime? _uploadNotBefore;
  int _uploadFails = 0;
  bool _uploading = false;
  DateTime? _recheckNotBefore;
  int _recheckFails = 0;
  bool _rechecking = false;

  static Duration _backoff(int fails) => Duration(seconds: (15 * (1 << (fails - 1).clamp(0, 6))).clamp(15, 900));

  /// Recheck lalu unggah laporan; aman dipanggil berulang (tiap bagian punya kunci & jeda sendiri). Tak pernah melempar.
  Future<void> syncOnline() async {
    await whenReady;
    if (backend.userId == null) return;
    try {
      await recheckLicenses();
    } catch (_) {}
    try {
      await uploadPlays();
    } catch (_) {}
  }

  /// Unggah catatan putar akun aktif (perangkat akun ini) dalam batch ≤ [batchSize]. Hapus lokal hanya untuk jawaban final.
  Future<PlayUploadResult> uploadPlays({int batchSize = 200}) async {
    final userId = backend.userId;
    if (userId == null || _uploading) return const PlayUploadResult();
    final nb = _uploadNotBefore;
    if (nb != null && clock.now.isBefore(nb)) return const PlayUploadResult();
    _uploading = true;
    var accepted = 0, duplicate = 0, rejected = 0, sent = 0;
    try {
      final deviceId = await _readDeviceId(userId);
      if (deviceId == null) return const PlayUploadResult();
      final log = await _pl();
      while (true) {
        final todo = [
          for (final p in await log.pending())
            if (p['device_id'] == deviceId && !_live.contains('$deviceId:${p['seq']}')) p,
        ]..sort((a, b) => (a['seq'] as int).compareTo(b['seq'] as int));
        if (todo.isEmpty) break;
        final batch = todo.take(batchSize).toList();
        final plays = [
          for (final p in batch) {for (final e in p.entries) if (e.key != 'device_id') e.key: e.value},
        ];
        Json res;
        try {
          res = await backend.request('/v1/events/offline-plays', method: 'POST', body: {'device_id': deviceId, 'plays': plays}) as Json;
        } on ApiError catch (e) {
          if (e.status == 400) {
            // Batch tak valid: bukan sementara → buang agar tak mengulang tanpa batas.
            debugPrint('offline-plays: batch ditolak 400 (${batch.length}): ${e.message}');
            await log.remove(deviceId, {for (final p in batch) p['seq'] as int});
            rejected += batch.length;
            continue;
          }
          debugPrint('offline-plays: ${e.status} ${e.code} ${e.message}');
          final ra = e.problem['retry_after_s'];
          _uploadFails++;
          _uploadNotBefore = clock.now.add(e.status == 429 && ra is num ? Duration(seconds: ra.toInt().clamp(1, 900)) : _backoff(_uploadFails));
          break; // 401/403/404/429/5xx: bukan final, simpan & coba lagi nanti
        } on OfflineError {
          debugPrint('offline-plays: server tak terjangkau');
          _uploadFails++;
          _uploadNotBefore = clock.now.add(_backoff(_uploadFails));
          break;
        }
        debugPrint('offline-plays: terkirim ${batch.length}, jawaban ${(res['results'] as List?)?.length}');
        final sentSeqs = {for (final p in batch) p['seq'] as int};
        final done = <int>{};
        for (final r in (res['results'] as List? ?? const [])) {
          if (r is! Map) continue;
          final seq = (r['seq'] as num?)?.toInt();
          if (seq == null || !sentSeqs.contains(seq)) continue;
          switch (r['status']) {
            case 'accepted':
              accepted++;
              done.add(seq);
            case 'duplicate':
              duplicate++;
              done.add(seq);
            case 'rejected':
              rejected++;
              debugPrint('offline-plays: seq $seq ditolak (${r['reason']})');
              done.add(seq);
          }
        }
        sent += batch.length;
        await log.remove(deviceId, done);
        _uploadFails = 0;
        _uploadNotBefore = null;
        if (done.isEmpty) break; // jawaban tak terbaca: jangan berputar
        if (batch.length < batchSize) break;
      }
    } finally {
      _uploading = false;
    }
    return PlayUploadResult(sent: sent, accepted: accepted, duplicate: duplicate, rejected: rejected);
  }

  /// Cek ulang lisensi akun aktif bila ada yang melewati `recheck_at`. `renewed` → simpan lisensi baru (setelah verifikasi
  /// tanda tangan & pengikatan); `revoked`/`expired`/`unknown` → hapus berkas; `unchanged` → biarkan.
  Future<RecheckResult> recheckLicenses({bool force = false}) async {
    final userId = backend.userId;
    if (userId == null || _rechecking) return const RecheckResult();
    final now = clock.now;
    final nb = _recheckNotBefore;
    if (!force && nb != null && now.isBefore(nb)) return const RecheckResult();
    final mine = records;
    if (mine.isEmpty || (!force && !mine.any((r) => !r.recheckAt.isAfter(now)))) return const RecheckResult();
    _rechecking = true;
    try {
      final deviceId = await _readDeviceId(userId);
      if (deviceId == null) return const RecheckResult();
      final ids = [for (final r in mine.take(2000)) r.licenseId];
      Json res;
      try {
        res = await backend.request('/v1/offline/recheck', method: 'POST', body: {'device_id': deviceId, 'license_ids': ids}) as Json;
      } on ApiError catch (e) {
        final ra = e.problem['retry_after_s'];
        _recheckFails++;
        _recheckNotBefore = clock.now.add(ra is num ? Duration(seconds: ra.toInt().clamp(1, 900)) : _backoff(_recheckFails));
        return const RecheckResult();
      } on OfflineError {
        _recheckFails++;
        _recheckNotBefore = clock.now.add(_backoff(_recheckFails));
        return const RecheckResult();
      }
      _recheckFails = 0;
      final checked = DateTime.tryParse('${res['checked_at']}');
      if (checked != null) clock.observe(server: checked);
      final next = DateTime.tryParse('${res['next_recheck_at']}');
      _recheckNotBefore = next != null && next.isAfter(clock.now) ? next : null;

      final asked = ids.toSet();
      final gone = <String>{};
      for (final r in (res['revoked'] as List? ?? const [])) {
        final id = r is Map ? r['license_id'] : null;
        if (id is String && asked.contains(id)) gone.add(id);
      }
      for (final k in ['expired', 'unknown']) {
        for (final id in (res[k] as List? ?? const [])) {
          if (id is String && asked.contains(id)) gone.add(id);
        }
      }
      var renewedN = 0;
      final st = await _st();
      final byId = {for (final r in _all) r.licenseId: r};
      final updated = <String, DownloadRecord>{};
      for (final r in (res['renewed'] as List? ?? const [])) {
        if (r is! Map) continue;
        final id = r['license_id'];
        final old = id is String && asked.contains(id) && !gone.contains(id) ? byId[id] : null;
        if (old == null || old.userId != userId) continue;
        try {
          final signed = SignedLicense.fromJson(r['license'] as Map<String, dynamic>);
          final p = await _verify(signed);
          checkBinding(p, userId: userId, deviceId: deviceId, kind: old.kind, contentId: old.contentId);
          if (p.licenseId != old.licenseId || p.artifactSha256 != (await _verify(old.license)).artifactSha256) continue;
          clock.observe(server: p.issuedAt);
          updated[id as String] = DownloadRecord(
            licenseId: old.licenseId, userId: old.userId, kind: old.kind, contentId: old.contentId, title: old.title, subtitle: old.subtitle,
            durationMs: old.durationMs, file: old.file, size: old.size, license: signed, expiresAt: p.expiresAt, recheckAt: p.recheckAt,
            downloadedAt: old.downloadedAt, imageUrl: old.imageUrl, artistKey: old.artistKey, releaseId: old.releaseId,
          );
          renewedN++;
        } catch (e) {
          debugPrint('recheck: lisensi baru ditolak ($id): $e'); // lisensi lama dipertahankan
        }
      }
      for (final id in gone) {
        final old = byId[id];
        if (old != null && old.userId == userId) await st.deleteFile(old.file);
      }
      _all = [
        for (final r in _all)
          if (!(gone.contains(r.licenseId) && r.userId == userId)) updated[r.licenseId] ?? r,
      ];
      await _persist();
      notifyListeners();
      return RecheckResult(renewed: renewedN, removed: gone.length);
    } finally {
      _rechecking = false;
    }
  }

  /// Hasil unduhan siap diputar saat tak ada jaringan (tersedia & berlaku).
  bool canPlayOffline(String kind, String id) {
    final r = find(kind, id);
    return r != null && isUsable(r);
  }

  @visibleForTesting
  String debugJson() => jsonEncode([for (final r in _all) r.toJson()]);
}
