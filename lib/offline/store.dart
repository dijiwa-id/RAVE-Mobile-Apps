import 'dart:convert';
import 'dart:io';

import 'license.dart' show SignedLicense;

final _uuidRe = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
final _oflNameRe = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.rofl$');
final _partNameRe = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.part$');

bool isUuid(String s) => _uuidRe.hasMatch(s);

/// Nama berkas unduhan yang sah: `<uuid>.rofl`. Indeks bisa diubah pihak lain, jadi nama tak boleh dipercaya apa adanya
/// (path traversal, berkas lain di folder).
bool isOflFileName(String s) => _oflNameRe.hasMatch(s);

/// Satu unduhan di perangkat: metadata tampilan + lisensi bertanda tangan + berkas terenkripsi. Tanpa CEK polos.
class DownloadRecord {
  const DownloadRecord({
    required this.licenseId, required this.userId, required this.kind, required this.contentId, required this.title, required this.subtitle,
    required this.durationMs, required this.file, required this.size, required this.license, required this.expiresAt, required this.recheckAt, required this.downloadedAt,
    this.imageUrl, this.artistKey, this.releaseId,
  });
  final String licenseId, userId, kind, contentId, title, subtitle, file;
  final String? imageUrl, artistKey, releaseId;
  final int durationMs, size;
  final SignedLicense license;
  final DateTime expiresAt, recheckAt, downloadedAt;

  String get key => '$kind:$contentId';

  Map<String, dynamic> toJson() => {
        'license_id': licenseId, 'user_id': userId, 'kind': kind, 'content_id': contentId, 'title': title, 'subtitle': subtitle,
        'duration_ms': durationMs, 'file': file, 'size': size, 'license': license.toJson(), 'expires_at': expiresAt.toIso8601String(),
        'recheck_at': recheckAt.toIso8601String(), 'downloaded_at': downloadedAt.toIso8601String(),
        'image_url': imageUrl, 'artist_key': artistKey, 'release_id': releaseId,
      };

  factory DownloadRecord.fromJson(Map<String, dynamic> j) {
    final id = j['license_id'], file = j['file'];
    if (id is! String || !isUuid(id) || file is! String || !isOflFileName(file)) throw const FormatException('license_id/file tidak sah');
    return DownloadRecord._parse(j);
  }

  factory DownloadRecord._parse(Map<String, dynamic> j) => DownloadRecord(
        licenseId: j['license_id'] as String, userId: j['user_id'] as String, kind: j['kind'] as String, contentId: j['content_id'] as String,
        title: j['title'] as String, subtitle: j['subtitle'] as String, durationMs: (j['duration_ms'] as num).toInt(), file: j['file'] as String,
        size: (j['size'] as num).toInt(), license: SignedLicense.fromJson(j['license'] as Map<String, dynamic>),
        expiresAt: DateTime.parse(j['expires_at'] as String), recheckAt: DateTime.parse(j['recheck_at'] as String),
        downloadedAt: DateTime.parse(j['downloaded_at'] as String),
        imageUrl: j['image_url'] as String?, artistKey: j['artist_key'] as String?, releaseId: j['release_id'] as String?,
      );
}

/// Indeks unduhan (`index.json`) + berkas `.rofl` di folder privat aplikasi (`getApplicationSupportDirectory()/offline`,
/// tidak terlihat aplikasi lain/galeri; tidak ikut cadangan otomatis bila manifest menonaktifkannya). Tulis atomik (tmp → rename).
class DownloadStore {
  DownloadStore(this.dir);
  final Directory dir;
  File get _index => File('${dir.path}/index.json');

  /// Hanya `<uuid>.rofl` / `<uuid>.part`; nama lain ditolak (tak ada pemisah path).
  File fileOf(String name) {
    if (!_oflNameRe.hasMatch(name) && !_partNameRe.hasMatch(name)) throw ArgumentError.value(name, 'name', 'nama berkas tidak sah');
    return File('${dir.path}/$name');
  }

  Future<({List<DownloadRecord> records, Map<String, dynamic>? clock})> _read() async {
    try {
      if (!await _index.exists()) return (records: <DownloadRecord>[], clock: null);
      final j = jsonDecode(await _index.readAsString()) as Map<String, dynamic>;
      final out = <DownloadRecord>[];
      for (final r in (j['records'] as List? ?? const [])) {
        try {
          out.add(DownloadRecord.fromJson(r as Map<String, dynamic>));
        } catch (_) {} // entri rusak dilewati
      }
      return (records: out, clock: j['clock'] as Map<String, dynamic>?);
    } catch (_) {
      return (records: <DownloadRecord>[], clock: null); // indeks rusak → kosong; berkas yatim dibersihkan [sweep]
    }
  }

  Future<List<DownloadRecord>> load() async => (await _read()).records;
  Future<Map<String, dynamic>?> loadMeta() async => (await _read()).clock;

  Future<void> save(List<DownloadRecord> records, {Map<String, dynamic>? meta}) async {
    await dir.create(recursive: true);
    final tmp = File('${_index.path}.tmp');
    await tmp.writeAsString(jsonEncode({'v': 1, 'records': [for (final r in records) r.toJson()], 'clock': meta}), flush: true);
    await tmp.rename(_index.path);
  }

  Future<void> deleteFile(String name) async {
    if (!_oflNameRe.hasMatch(name) && !_partNameRe.hasMatch(name)) return;
    try {
      final f = fileOf(name);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Hapus berkas `.rofl`/`.part` yang tidak ada di indeks (sisa unduhan gagal/terputus).
  Future<int> sweep(Iterable<DownloadRecord> keep) async {
    if (!await dir.exists()) return 0;
    final names = {for (final r in keep) r.file};
    var n = 0;
    final tmp = File('${_index.path}.tmp'); // sisa tulis indeks yang terputus
    if (await tmp.exists()) {
      try {
        await tmp.delete();
        n++;
      } catch (_) {}
    }
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if ((name.endsWith('.rofl') || name.endsWith('.part')) && !names.contains(name)) {
        try {
          await e.delete();
          n++;
        } catch (_) {}
      }
    }
    return n;
  }
}
