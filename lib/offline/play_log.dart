import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Log putar lokal untuk `POST /v1/events/offline-plays` (ADR-0004 §Putar offline, API.md §12.1).
///
/// Tiap putar dari berkas unduhan dicatat persisten dengan `seq` monoton per perangkat (kunci idempotensi `(device_id, seq)`).
/// Entri menunggu unggah (OfflineManager.uploadPlays) sampai batas `download.report_max_age_days` (default 35 hari) lalu dibuang.
/// Berkas `plays.json` di folder unduhan (privat, tak ikut cadangan). Tulis atomik & diserialkan.
class PlayLog {
  PlayLog(this.dir, {DateTime Function()? now, this.maxAge = const Duration(days: 35), this.maxEntries = 5000}) : _now = now ?? DateTime.now;
  final Directory dir;
  final DateTime Function() _now;
  final Duration maxAge;
  final int maxEntries;

  File get _file => File('${dir.path}/plays.json');

  Map<String, int> _next = {};
  List<Map<String, dynamic>> _plays = [];
  bool _loaded = false;
  Future<void> _chain = Future.value();

  Future<T> _locked<T>(Future<T> Function() f) {
    final r = _chain.catchError((Object _) {}).then((_) => f());
    _chain = r.then((_) {}, onError: (Object _) {});
    return r;
  }

  Future<void> _load() async {
    if (_loaded) return;
    try {
      if (await _file.exists()) {
        final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
        _next = {for (final e in (j['next'] as Map<String, dynamic>? ?? const {}).entries) e.key: (e.value as num).toInt()};
        _plays = [for (final p in (j['plays'] as List? ?? const [])) if (p is Map<String, dynamic>) p];
      }
    } catch (_) {
      // Berkas rusak: mulai kosong (seq bisa terpakai ulang → server menjawab `duplicate`; putar itu hilang, bukan ganda).
      _next = {};
      _plays = [];
    }
    _loaded = true;
  }

  Future<void> _save() async {
    await dir.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({'v': 1, 'next': _next, 'plays': _plays}), flush: true);
    await tmp.rename(_file.path);
  }

  /// Catat awal putar; mengembalikan `seq` yang dipakai. [startedAt] = jam perangkat (UTC).
  Future<int> begin({required String deviceId, required String licenseId, required String kind, required String contentId, DateTime? startedAt}) => _locked(() async {
        await _load();
        final now = _now().toUtc();
        final cutoff = now.subtract(maxAge);
        _plays.removeWhere((p) => (DateTime.tryParse(p['started_at'] as String? ?? '') ?? now).isBefore(cutoff));
        final seq = _next[deviceId] ?? 0;
        _next[deviceId] = seq + 1;
        _plays.add({
          'device_id': deviceId,
          'seq': seq,
          'license_id': licenseId,
          kind == 'track' ? 'track_id' : 'episode_id': contentId,
          'started_at': (startedAt ?? now).toUtc().toIso8601String(),
          'played_ms': 0,
        });
        if (_plays.length > maxEntries) _plays.removeRange(0, _plays.length - maxEntries);
        await _save();
        return seq;
      });

  /// Perbarui lama dengar (ms) untuk entri tersebut (dipangkas 0..86 400 000 sesuai kontrak API).
  Future<void> setPlayed(String deviceId, int seq, int playedMs) => _locked(() async {
        await _load();
        final i = _plays.indexWhere((p) => p['device_id'] == deviceId && p['seq'] == seq);
        if (i < 0) return;
        _plays[i]['played_ms'] = playedMs.clamp(0, 86400000);
        await _save();
      });

  /// Hapus entri yang sudah final di server (`accepted`/`duplicate`/`rejected`).
  Future<void> remove(String deviceId, Set<int> seqs) => _locked(() async {
        await _load();
        if (seqs.isEmpty) return;
        final before = _plays.length;
        _plays.removeWhere((p) => p['device_id'] == deviceId && seqs.contains(p['seq']));
        if (_plays.length != before) await _save();
      });

  /// Entri menunggu unggah (salinan). Format tiap entri = isi `plays[]` + `device_id` untuk pengelompokan batch.
  Future<List<Map<String, dynamic>>> pending() => _locked(() async {
        await _load();
        return [for (final p in _plays) Map<String, dynamic>.of(p)];
      });
}

/// Pencatat satu sesi putar lokal: menghitung waktu dengar nyata (hanya saat `playing`) dan menyimpannya berkala
/// serta saat selesai. Jam diinjeksi agar bisa diuji.
class LocalPlayTracker {
  LocalPlayTracker(this._log, this.deviceId, this.seq, {DateTime Function()? now, this.every = const Duration(seconds: 15), this.onDone}) : _now = now ?? DateTime.now;
  final PlayLog _log;
  final String deviceId;
  final int seq;
  final DateTime Function() _now;
  final Duration every;
  /// Dipanggil sekali setelah total akhir tertulis (pemicu unggah laporan).
  final void Function()? onDone;

  int _ms = 0;
  DateTime? _since;
  Timer? _timer;
  bool _done = false;

  int get playedMs => _ms + (_since == null ? 0 : _now().difference(_since!).inMilliseconds);

  void setPlaying(bool playing) {
    if (_done) return;
    if (playing && _since == null) {
      _since = _now();
      _timer ??= Timer.periodic(every, (_) => unawaited(_log.setPlayed(deviceId, seq, playedMs)));
    } else if (!playing && _since != null) {
      _ms += _now().difference(_since!).inMilliseconds;
      _since = null;
      _timer?.cancel();
      _timer = null;
      unawaited(_log.setPlayed(deviceId, seq, _ms));
    }
  }

  /// Akhiri sesi dan tulis total akhir.
  Future<void> finish() async {
    if (_done) return;
    final total = playedMs;
    _done = true;
    _since = null;
    _timer?.cancel();
    _timer = null;
    await _log.setPlayed(deviceId, seq, total);
    onDone?.call();
  }
}
