import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Pasangan kunci ECDH P-256 perangkat: `d` (privat, 32 byte) dan titik publik `x`,`y` (32 byte masing-masing).
/// `cryptography` (Dart murni) belum mengimplementasikan ECDH P-256, jadi bagian ini memakai pointycastle;
/// AES-GCM/HKDF/Ed25519/SHA-256 tetap dari `cryptography`.
class P256Pair {
  const P256Pair(this.d, this.x, this.y);
  final Uint8List d, x, y;
}

final _curve = ECCurve_secp256r1();
final _p = BigInt.parse('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff', radix: 16);
final _b = BigInt.parse('5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b', radix: 16);

Uint8List _fixed(BigInt v, int len) {
  final out = Uint8List(len);
  var n = v;
  for (var i = len - 1; i >= 0; i--) {
    out[i] = (n & BigInt.from(0xff)).toInt();
    n >>= 8;
  }
  return out;
}

BigInt _big(List<int> b) => b.fold(BigInt.zero, (a, x) => (a << 8) | BigInt.from(x));

/// Kunci baru dengan acak kriptografis OS ([Random.secure]); [random] hanya untuk uji deterministik.
P256Pair generateP256([Random? random]) {
  final rnd = random ?? Random.secure();
  final fortuna = FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List<int>.generate(32, (_) => rnd.nextInt(256)))));
  final gen = ECKeyGenerator()..init(ParametersWithRandom(ECKeyGeneratorParameters(_curve), fortuna));
  final pair = gen.generateKeyPair();
  final priv = pair.privateKey, pub = pair.publicKey;
  return P256Pair(_fixed(priv.d!, 32), _fixed(pub.Q!.x!.toBigInteger()!, 32), _fixed(pub.Q!.y!.toBigInteger()!, 32));
}

/// Rahasia bersama ECDH = koordinat-x (32 byte). [remote] = titik mentah tak terkompresi 65 byte; titik di luar kurva ditolak.
Uint8List ecdhP256(Uint8List d, List<int> remote) {
  if (remote.length != 65 || remote[0] != 4) throw const FormatException('titik publik harus 65 byte tak terkompresi');
  // Titik harus di kurva (y² = x³ − 3x + b mod p) — cegah serangan titik tidak valid.
  final px = _big(remote.sublist(1, 33)), py = _big(remote.sublist(33));
  if (px >= _p || py >= _p || (py * py - (px * px * px - BigInt.from(3) * px + _b)) % _p != BigInt.zero) throw const FormatException('titik publik tidak valid');
  final q = _curve.curve.decodePoint(remote);
  if (q == null) throw const FormatException('titik publik tidak valid');
  final agree = ECDHBasicAgreement()..init(ECPrivateKey(_big(d), _curve));
  return _fixed(agree.calculateAgreement(ECPublicKey(q, _curve)), 32);
}
