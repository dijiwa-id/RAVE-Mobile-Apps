import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'ecdh.dart';
import 'ofl.dart';
import 'store.dart' show isUuid;

Uint8List b64uDecode(String s) {
  final t = s.replaceAll('-', '+').replaceAll('_', '/');
  return base64.decode(t.padRight((t.length + 3) ~/ 4 * 4, '='));
}

String b64uEncode(List<int> b) => base64Url.encode(b).replaceAll('=', '');

/// Alasan lisensi ditolak (kode mesin; UI memetakan ke teks).
enum LicenseFault { signature, kid, shape, user, device, content, hash, expired, clock, key }

class LicenseException implements Exception {
  const LicenseException(this.fault, [this.detail = '']);
  final LicenseFault fault;
  final String detail;
  @override
  String toString() => 'LicenseException(${fault.name}) $detail';
}

/// Isi lisensi yang sudah diverifikasi tanda tangannya (ADR-0004 §Skema kripto 4).
class LicensePayload {
  const LicensePayload({
    required this.licenseId, required this.userId, required this.deviceId, required this.kind, required this.contentId,
    required this.artifactSha256, required this.artifactSize, required this.plainSize,
    required this.issuedAt, required this.expiresAt, required this.recheckAt, required this.epk, required this.iv, required this.ct, required this.keyAlg,
  });
  final String licenseId, userId, deviceId, kind, contentId, artifactSha256, keyAlg, epk, iv, ct;
  final int artifactSize, plainSize;
  final DateTime issuedAt, expiresAt, recheckAt;

  factory LicensePayload.fromJson(Map<String, dynamic> j) {
    try {
      if (j['v'] != 1 || j['typ'] != 'rave.offline.license') throw const LicenseException(LicenseFault.shape, 'v/typ');
      final track = j['track_id'] as String?, episode = j['episode_id'] as String?;
      if ((track == null) == (episode == null)) throw const LicenseException(LicenseFault.shape, 'konten');
      final a = j['artifact'] as Map<String, dynamic>, k = j['key'] as Map<String, dynamic>;
      if (a['format'] != 'RAVEOFL1') throw const LicenseException(LicenseFault.shape, 'format');
      final licenseId = j['license_id'] as String;
      if (!isUuid(licenseId)) throw const LicenseException(LicenseFault.shape, 'license_id');
      return LicensePayload(
        licenseId: licenseId,
        userId: j['user_id'] as String,
        deviceId: j['device_id'] as String,
        kind: track != null ? 'track' : 'episode',
        contentId: (track ?? episode)!,
        artifactSha256: (a['sha256'] as String).toLowerCase(),
        artifactSize: (a['size'] as num).toInt(),
        plainSize: (a['plain_size'] as num).toInt(),
        issuedAt: DateTime.parse(j['issued_at'] as String),
        expiresAt: DateTime.parse(j['expires_at'] as String),
        recheckAt: DateTime.parse(j['recheck_at'] as String),
        keyAlg: k['alg'] as String,
        epk: k['epk'] as String,
        iv: k['iv'] as String,
        ct: k['ct'] as String,
      );
    } on LicenseException {
      rethrow;
    } catch (_) {
      throw const LicenseException(LicenseFault.shape, 'bentuk payload');
    }
  }
}

/// Lisensi bertanda tangan dari server: `{alg, kid, payload, sig}`.
class SignedLicense {
  const SignedLicense({required this.alg, required this.kid, required this.payload, required this.sig});
  final String alg, kid, payload, sig;
  factory SignedLicense.fromJson(Map<String, dynamic> j) =>
      SignedLicense(alg: j['alg'] as String, kid: j['kid'] as String, payload: j['payload'] as String, sig: j['sig'] as String);
  Map<String, dynamic> toJson() => {'alg': alg, 'kid': kid, 'payload': payload, 'sig': sig};
}

/// `kid` = 16 hex pertama SHA-256 kunci publik mentah.
Future<String> keyIdOf(List<int> rawPublicKey) async => hex((await Sha256().hash(rawPublicKey)).bytes).substring(0, 16);

/// Verifikasi tanda tangan Ed25519 atas BYTE payload, `alg`, `kid`, bentuk. Tidak memeriksa pemilik/waktu (lihat [checkBinding]).
Future<LicensePayload> verifySignature(SignedLicense lic, List<int> publicKeyRaw) async {
  if (lic.alg != 'Ed25519') throw const LicenseException(LicenseFault.signature, 'alg');
  if (lic.kid != await keyIdOf(publicKeyRaw)) throw const LicenseException(LicenseFault.kid);
  final Uint8List bytes, sig;
  try {
    bytes = b64uDecode(lic.payload);
    sig = b64uDecode(lic.sig);
  } catch (_) {
    throw const LicenseException(LicenseFault.signature, 'base64');
  }
  final ok = await Ed25519().verify(bytes, signature: Signature(sig, publicKey: SimplePublicKey(publicKeyRaw, type: KeyPairType.ed25519)));
  if (!ok) throw const LicenseException(LicenseFault.signature);
  final json = jsonDecode(utf8.decode(bytes));
  if (json is! Map<String, dynamic>) throw const LicenseException(LicenseFault.shape);
  return LicensePayload.fromJson(json);
}

/// Kewajiban klien: lisensi harus milik pengguna sesi & perangkat ini (dan konten yang diminta bila diketahui).
void checkBinding(LicensePayload p, {required String userId, required String deviceId, String? kind, String? contentId}) {
  if (p.userId != userId) throw const LicenseException(LicenseFault.user);
  if (p.deviceId != deviceId) throw const LicenseException(LicenseFault.device);
  if (kind != null && (p.kind != kind || p.contentId != contentId)) throw const LicenseException(LicenseFault.content);
}

/// Buka CEK dengan kunci privat perangkat: ECDH P-256 → HKDF-SHA256(salt = epk mentah, info `rave-offline-cek-v1`) →
/// AES-256-GCM (AAD `rave-ofl1:<kind>:<id>`). Salah kunci/AAD → [LicenseException] `key`.
Future<Uint8List> unwrapCek(LicensePayload p, P256Pair devicePair) async {
  if (p.keyAlg != 'ECDH-ES+HKDF-SHA256+A256GCM') throw const LicenseException(LicenseFault.key, 'alg');
  try {
    final epkRaw = b64uDecode(p.epk);
    if (epkRaw.length != 65 || epkRaw[0] != 4) throw const LicenseException(LicenseFault.key, 'epk');
    final shared = SecretKey(ecdhP256(devicePair.d, epkRaw));
    final kek = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(secretKey: shared, nonce: epkRaw, info: utf8.encode('rave-offline-cek-v1'));
    final all = b64uDecode(p.ct);
    if (all.length != 48) throw const LicenseException(LicenseFault.key, 'ct');
    final box = SecretBox(all.sublist(0, 32), nonce: b64uDecode(p.iv), mac: Mac(all.sublist(32)));
    final cek = await AesGcm.with256bits().decrypt(box, secretKey: kek, aad: utf8.encode('rave-ofl1:${p.kind}:${p.contentId}'));
    return Uint8List.fromList(cek);
  } on LicenseException {
    rethrow;
  } catch (_) {
    throw const LicenseException(LicenseFault.key);
  }
}

/// Jam kebijakan offline: jam perangkat + waktu server terakhir yang terlihat; jam yang mundur → tolak memutar.
/// Keadaan ([deviceSeen], [serverSeen]) disimpan agar tahan restart.
class OfflineClock {
  OfflineClock({this.deviceSeen, this.serverSeen, DateTime Function()? now}) : _now = now ?? DateTime.now;
  DateTime? deviceSeen, serverSeen;
  final DateTime Function() _now;

  /// Toleransi koreksi jam otomatis (NTP, zona waktu bukan masalah karena UTC).
  static const skew = Duration(minutes: 5);

  DateTime get now => _now().toUtc();

  /// Jam perangkat lebih mundur dari yang pernah dilihat (di luar toleransi).
  bool get rolledBack {
    final d = deviceSeen, s = serverSeen, n = now;
    return (d != null && n.isBefore(d.subtract(skew))) || (s != null && n.isBefore(s.subtract(skew)));
  }

  /// Catat waktu yang dilihat (monoton naik). [server] = waktu dari server (mis. `issued_at` lisensi).
  void observe({DateTime? server}) {
    final n = now;
    if (!rolledBack && (deviceSeen == null || n.isAfter(deviceSeen!))) deviceSeen = n;
    if (server != null && (serverSeen == null || server.isAfter(serverSeen!))) serverSeen = server.toUtc();
  }

  /// Waktu efektif: yang terbesar dari jam perangkat dan waktu server terakhir.
  DateTime get effective {
    final s = serverSeen, n = now;
    return s != null && s.isAfter(n) ? s : n;
  }

  /// Lempar bila jam mundur atau lisensi sudah lewat `expires_at`.
  void ensureValid(DateTime expiresAt) {
    if (rolledBack) throw const LicenseException(LicenseFault.clock);
    if (!effective.isBefore(expiresAt)) throw const LicenseException(LicenseFault.expired);
  }

  Map<String, dynamic> toJson() => {'device': deviceSeen?.toIso8601String(), 'server': serverSeen?.toIso8601String()};
  factory OfflineClock.fromJson(Map<String, dynamic>? j, {DateTime Function()? now}) => OfflineClock(
        deviceSeen: j?['device'] is String ? DateTime.tryParse(j!['device'] as String) : null,
        serverSeen: j?['server'] is String ? DateTime.tryParse(j!['server'] as String) : null,
        now: now,
      );
}
