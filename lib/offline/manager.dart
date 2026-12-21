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
  const OflPlayback(this.record, this.reader);
  final DownloadRecord record;
  final OflReader reader;
}

/// Unduhan offline (ADR-0004), irisan 1: unduh satu konten, daftar, hapus, buka untuk diputar.
/// Berkas = `RAVEOFL1` terenkripsi; CEK tidak pernah disimpan polos (dibuka dari lisensi dengan kunci perangkat saat memutar).
class OfflineManager extends ChangeNotifier {
  OfflineManager(this.backend, {Future<Directory> Function()? dir, SecretKv? kv, OfflineClock? clock, this.pollCap = const Duration(seconds: 10), this.maxPolls = 12})
      : _dir = dir ?? _defaultDir,
        _kv = kv ?? const SecureKv(),
        clock = clock ?? OfflineClock() {
    _key = DeviceKey(_kv);
  }

  final OfflineBackend backend;
  final Future<Directory> Function() _dir;
  final SecretKv _kv;
  late final DeviceKey _key;
  final OfflineClock clock;
  final Duration pollCap;
  final int maxPolls;

  static Future<Directory> _defaultDir() async => Directory('${(await getApplicationSupportDirectory()).path}/offline');

  DownloadStore? _store;
  List<DownloadRecord> _all = [];
  Map<String, dynamic> _meta = {};
  bool ready = false;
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

  /// Muat indeks, pulihkan jam kebijakan, buang unduhan akun lain & berkas sisa. Aman dipanggil berulang.
  Future<void> init() async {
    final st = await _st();
    _all = await st.load();
    _meta = {...?await st.loadMeta()};
    final c = OfflineClock.fromJson(_meta['clock'] as Map<String, dynamic>?);
    clock.deviceSeen ??= c.deviceSeen;
    if (c.serverSeen != null && (clock.serverSeen == null || c.serverSeen!.isAfter(clock.serverSeen!))) clock.serverSeen = c.serverSeen;
    clock.observe();
    // Lisensi akun lain di perangkat ini → tolak & hapus (ADR §Kewajiban klien).
    final u = backend.userId;
    if (u != null) {
      final foreign = _all.where((r) => r.userId != u).toList();
      for (final r in foreign) {
        await st.deleteFile(r.file);
      }
      if (foreign.isNotEmpty) _all = [for (final r in _all) if (r.userId == u) r];
    }
    await st.sweep(_all);
    await _persist();
    ready = true;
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
  String? _deviceId;

  Future<String> _ensureDevice() async {
    final cached = _deviceId ?? await _kv.read('ofl_device_id');
    if (cached != null) return _deviceId = cached;
    final r = await backend.request('/v1/me/devices', method: 'POST', body: {
      'platform': 'android',
      'name': 'Android · RAVE Mobile',
      'public_key': await _key.publicKeyB64u(),
      'app_version': '$appVersion+$appBuild',
    }) as Json;
    final id = r['id'] as String;
    await _kv.write('ofl_device_id', id);
    return _deviceId = id;
  }

  Future<void> _forgetDevice() async {
    _deviceId = null;
    await _kv.delete('ofl_device_id');
    await _key.reset();
  }

  ({String kid, List<int> raw})? _pub;

  /// Kunci publik lisensi: memori → indeks lokal → server. [refresh] memaksa ambil ulang (kid tak dikenal).
  Future<({String kid, List<int> raw})> _pubKey({bool refresh = false}) async {
    if (!refresh) {
      final m = _meta['pub'];
      if (_pub == null && m is Map && m['kid'] is String && m['raw'] is String) _pub = (kid: m['kid'] as String, raw: b64uDecode(m['raw'] as String));
      if (_pub != null) return _pub!;
    }
    final j = await backend.request('/v1/offline/pubkey') as Json;
    if (j['alg'] != 'Ed25519') throw const LicenseException(LicenseFault.signature, 'alg pubkey');
    final raw = b64uDecode(j['public_key'] as String);
    if (raw.length != 32) throw const LicenseException(LicenseFault.signature, 'pubkey');
    _pub = (kid: j['kid'] as String, raw: raw);
    _meta['pub'] = {'kid': _pub!.kid, 'raw': b64uEncode(raw)};
    return _pub!;
  }

  Future<LicensePayload> _verify(SignedLicense lic) async {
    var pub = await _pubKey();
    if (lic.kid != pub.kid) pub = await _pubKey(refresh: true); // kid tak dikenal → ambil ulang sekali
    return verifySignature(lic, pub.raw);
  }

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
        deviceId = await _ensureDevice();
      } on ApiError catch (e) {
        throw _fail(e);
      }
      Json lic;
      var attempt = 0;
      while (true) {
        step(attempt == 0 ? 'license' : 'preparing');
        try {
          lic = await backend.request('/v1/offline/licenses', method: 'POST', body: {'device_id': deviceId, kind == 'track' ? 'track_id' : 'episode_id': id}) as Json;
        } on ApiError catch (e) {
          if (e.code == 'device_not_found' && attempt == 0) {
            await _forgetDevice(); // perangkat hilang di server → daftar ulang dengan kunci baru
            attempt++;
            if (attempt > 1) throw _fail(e);
            deviceId = await _ensureDevice();
            continue;
          }
          throw _fail(e);
        }
        if (lic['status'] != 'preparing') break;
        if (++attempt > maxPolls) throw const DownloadFailure('preparing', code: 'preparing_timeout');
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
      final cek = await unwrapCek(payload, await _key.pair());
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
      final old = [for (final r in _all) if (r.userId == userId && r.kind == kind && r.contentId == id && r.file != name) r];
      _all = [for (final r in _all) if (!old.contains(r)) r, rec];
      for (final o in old) {
        await st.deleteFile(o.file);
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
    clock.ensureValid(r.expiresAt);
    final userId = backend.userId;
    final deviceId = _deviceId ?? await _kv.read('ofl_device_id');
    if (userId == null || deviceId == null) throw const LicenseException(LicenseFault.device);
    final p = await verifySignature(r.license, (await _pubKey()).raw);
    checkBinding(p, userId: userId, deviceId: deviceId, kind: kind, contentId: id);
    if (p.licenseId != r.licenseId) throw const LicenseException(LicenseFault.content);
    final cek = await unwrapCek(p, await _key.pair());
    final file = (await _st()).fileOf(r.file);
    if (!await file.exists()) {
      _all = [for (final x in _all) if (x.licenseId != r.licenseId) x];
      await _persist();
      notifyListeners();
      return null;
    }
    final reader = await OflReader.open(file, cek);
    await _persist();
    return OflPlayback(r, reader);
  }

  /// Hasil unduhan siap diputar saat tak ada jaringan (tersedia & berlaku).
  bool canPlayOffline(String kind, String id) {
    final r = find(kind, id);
    return r != null && isUsable(r);
  }

  @visibleForTesting
  String debugJson() => jsonEncode([for (final r in _all) r.toJson()]);
}
