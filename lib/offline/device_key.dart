import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'ecdh.dart';
import 'license.dart';

/// Penyimpanan rahasia kecil (kunci perangkat, id perangkat). Produksi: flutter_secure_storage (data terenkripsi; kunci pembungkusnya di Android Keystore); uji: memori.
abstract class SecretKv {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureKv implements SecretKv {
  const SecureKv();
  static const _s = FlutterSecureStorage(aOptions: AndroidOptions());
  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

class MemoryKv implements SecretKv {
  final map = <String, String>{};
  @override
  Future<String?> read(String key) async => map[key];
  @override
  Future<void> write(String key, String value) async => map[key] = value;
  @override
  Future<void> delete(String key) async => map.remove(key);
}

/// Nama kunci penyimpanan per pengguna: akun lain di perangkat yang sama tak boleh memakai/menimpa id & kunci akun ini.
String deviceIdKey(String userId) => 'ofl_device_id:$userId';
String deviceKeyKey(String userId) => 'ofl_device_key:$userId';

/// Pasangan kunci ECDH P-256 perangkat untuk satu pengguna (satu per instalasi per akun). Kunci privat disimpan terenkripsi di
/// flutter_secure_storage (kunci pembungkusnya di Android Keystore; BUKAN kunci non-ekspor Keystore), tidak pernah dikirim.
class DeviceKey {
  DeviceKey(this.kv, this.userId, {this.onRegenerated});
  final SecretKv kv;
  final String userId;

  /// Dipanggil saat kunci dibuat ulang padahal pernah ada/rusak: id perangkat lama sudah dihapus; unduhan terikat kunci lama
  /// tak bisa dibuka lagi (pemanggil membersihkannya).
  final Future<void> Function()? onRegenerated;
  P256Pair? _pair;

  String get _k => deviceKeyKey(userId);

  Future<P256Pair> pair() async {
    final cached = _pair;
    if (cached != null) return cached;
    String? saved;
    var broken = false;
    try {
      saved = await kv.read(_k);
    } catch (_) {
      broken = true; // mis. PlatformException setelah restore: kunci pembungkus Keystore hilang
    }
    if (saved != null) {
      try {
        final j = jsonDecode(saved) as Map<String, dynamic>;
        final p = P256Pair(b64uDecode(j['d'] as String), b64uDecode(j['x'] as String), b64uDecode(j['y'] as String));
        if (p.d.length == 32 && p.x.length == 32 && p.y.length == 32) return _pair = p;
      } catch (_) {}
      broken = true;
    }
    if (broken) {
      await _safe(() => kv.delete(_k)); // rusak → buat baru (lisensi lama tak terbuka; pengguna mengunduh ulang)
    }
    // Kunci baru → id perangkat lama (terikat kunci lama) tak berguna.
    String? oldId;
    try {
      oldId = await kv.read(deviceIdKey(userId));
    } catch (_) {
      broken = true;
    }
    await _safe(() => kv.delete(deviceIdKey(userId)));
    final fresh = generateP256();
    await kv.write(_k, jsonEncode({'d': b64uEncode(fresh.d), 'x': b64uEncode(fresh.x), 'y': b64uEncode(fresh.y)}));
    _pair = fresh;
    if (broken || oldId != null) await onRegenerated?.call();
    return fresh;
  }

  /// Titik publik mentah tak terkompresi 65 byte (0x04 ‖ X ‖ Y), base64url — format `public_key` di `POST /v1/me/devices`.
  Future<String> publicKeyB64u() async {
    final p = await pair();
    return b64uEncode([4, ...p.x, ...p.y]);
  }

  /// Hapus kunci (mis. perangkat hilang di server) agar pendaftaran berikutnya memakai kunci baru.
  Future<void> reset() async {
    _pair = null;
    await _safe(() => kv.delete(_k));
  }
}

Future<void> _safe(Future<void> Function() f) async {
  try {
    await f();
  } catch (_) {}
}
