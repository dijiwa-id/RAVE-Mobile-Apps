import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'ecdh.dart';
import 'license.dart';

/// Penyimpanan rahasia kecil (kunci perangkat, id perangkat). Produksi: Keystore Android; uji: memori.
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

/// Pasangan kunci ECDH P-256 perangkat (satu per instalasi). Kunci privat hanya di Keystore, tidak pernah dikirim.
class DeviceKey {
  DeviceKey(this.kv);
  final SecretKv kv;
  static const _k = 'ofl_device_key';
  P256Pair? _pair;

  Future<P256Pair> pair() async {
    final cached = _pair;
    if (cached != null) return cached;
    final saved = await kv.read(_k);
    if (saved != null) {
      try {
        final j = jsonDecode(saved) as Map<String, dynamic>;
        final p = P256Pair(b64uDecode(j['d'] as String), b64uDecode(j['x'] as String), b64uDecode(j['y'] as String));
        if (p.d.length == 32 && p.x.length == 32 && p.y.length == 32) return _pair = p;
      } catch (_) {}
      await kv.delete(_k); // rusak → buat baru (lisensi lama tak terbuka; pengguna mengunduh ulang)
    }
    final fresh = generateP256();
    await kv.write(_k, jsonEncode({'d': b64uEncode(fresh.d), 'x': b64uEncode(fresh.x), 'y': b64uEncode(fresh.y)}));
    return _pair = fresh;
  }

  /// Titik publik mentah tak terkompresi 65 byte (0x04 ‖ X ‖ Y), base64url — format `public_key` di `POST /v1/me/devices`.
  Future<String> publicKeyB64u() async {
    final p = await pair();
    return b64uEncode([4, ...p.x, ...p.y]);
  }

  /// Hapus kunci (mis. perangkat hilang di server) agar pendaftaran berikutnya memakai kunci baru.
  Future<void> reset() async {
    _pair = null;
    await kv.delete(_k);
  }
}
