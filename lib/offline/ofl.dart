import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Galat berkas unduhan (rusak, terpotong, diubah, kunci salah). Pesan hanya untuk log — UI memakai teks umum.
class OflException implements Exception {
  const OflException(this.message);
  final String message;
  @override
  String toString() => 'OflException: $message';
}

/// Header berkas `RAVEOFL1` (ADR-0004 §Skema kripto 3): 32 byte = magic ‖ versi ‖ 3 nol ‖ chunk u32 ‖ plain u64 ‖ nonce 8.
class OflHeader {
  const OflHeader._(this.bytes, this.chunk, this.plainSize, this.noncePrefix);
  final Uint8List bytes;
  final int chunk, plainSize;
  final Uint8List noncePrefix;

  static const headerBytes = 32;
  static const chunkSize = 64 * 1024;
  static const tag = 16;
  static const _magic = [0x52, 0x41, 0x56, 0x45, 0x4f, 0x46, 0x4c, 0x31]; // "RAVEOFL1"

  /// Tolak magic/versi/cadangan/ukuran potongan yang tak dikenal (nilai header tidak dipakai untuk alokasi tanpa batas).
  factory OflHeader.parse(List<int> raw) {
    if (raw.length < headerBytes) throw const OflException('header terpotong');
    final b = Uint8List.fromList(raw.sublist(0, headerBytes));
    for (var i = 0; i < 8; i++) {
      if (b[i] != _magic[i]) throw const OflException('bukan berkas RAVEOFL1');
    }
    if (b[8] != 1) throw const OflException('versi tidak didukung');
    if (b[9] != 0 || b[10] != 0 || b[11] != 0) throw const OflException('bidang cadangan tidak nol');
    final d = ByteData.sublistView(b);
    final chunk = d.getUint32(12);
    if (chunk != chunkSize) throw const OflException('ukuran potongan tidak didukung');
    final plain = d.getUint64(16);
    if (plain < 0 || plain > (1 << 40)) throw const OflException('ukuran tidak masuk akal');
    return OflHeader._(b, chunk, plain, Uint8List.fromList(b.sublist(24, 32)));
  }

  int get chunks => plainSize == 0 ? 1 : (plainSize + chunk - 1) ~/ chunk;

  /// Ukuran berkas terenkripsi yang wajib: `32 + plain_size + n·16`.
  int get fileSize => headerBytes + plainSize + chunks * tag;

  int chunkPlainLen(int i) => i == chunks - 1 ? plainSize - i * chunk : chunk;
  int chunkOffset(int i) => headerBytes + i * (chunk + tag);

  Uint8List nonce(int i) {
    final n = Uint8List(12)..setRange(0, 8, noncePrefix);
    ByteData.sublistView(n).setUint32(8, i);
    return n;
  }

  /// AAD potongan: header(32) ‖ i u32 BE ‖ final u8.
  Uint8List aad(int i) {
    final a = Uint8List(headerBytes + 5)..setRange(0, headerBytes, bytes);
    ByteData.sublistView(a).setUint32(headerBytes, i);
    a[headerBytes + 4] = i == chunks - 1 ? 1 : 0;
    return a;
  }
}

/// Pembaca berkas `RAVEOFL1` dengan seek: hanya potongan yang dibutuhkan yang didekripsi (memori ≈ 64 KiB per potongan).
class OflReader {
  OflReader._(this._file, this.header, this._cek);
  final File _file;
  final OflHeader header;
  final SecretKey _cek;
  static final _aes = AesGcm.with256bits();

  int get plainSize => header.plainSize;

  static Future<OflReader> open(File file, List<int> cek) async {
    if (cek.length != 32) throw const OflException('CEK harus 32 byte');
    final raf = await file.open();
    try {
      final head = OflHeader.parse(await raf.read(OflHeader.headerBytes));
      if (await raf.length() != head.fileSize) throw const OflException('ukuran berkas tidak cocok (terpotong?)');
      return OflReader._(file, head, SecretKey(List<int>.of(cek)));
    } finally {
      await raf.close();
    }
  }

  Future<Uint8List> _chunk(RandomAccessFile raf, int i) async {
    final len = header.chunkPlainLen(i);
    await raf.setPosition(header.chunkOffset(i));
    final data = await raf.read(len + OflHeader.tag);
    if (data.length != len + OflHeader.tag) throw const OflException('potongan terpotong');
    final box = SecretBox(data.sublist(0, len), nonce: header.nonce(i), mac: Mac(data.sublist(len)));
    try {
      return Uint8List.fromList(await _aes.decrypt(box, secretKey: _cek, aad: header.aad(i)));
    } on SecretBoxAuthenticationError {
      throw const OflException('potongan gagal diautentikasi (kunci salah atau berkas diubah)');
    }
  }

  /// Plaintext [start, end) — `end` null = sampai akhir. Menghasilkan satu potongan per elemen (aliran lazy).
  Stream<List<int>> read([int start = 0, int? end]) async* {
    final stop = (end ?? plainSize).clamp(0, plainSize);
    if (start < 0 || start > stop) throw const OflException('rentang tidak valid');
    if (start == stop) return;
    final raf = await _file.open();
    try {
      for (var i = start ~/ header.chunk; i * header.chunk < stop; i++) {
        final plain = await _chunk(raf, i);
        final base = i * header.chunk;
        final from = start > base ? start - base : 0;
        final to = stop < base + plain.length ? stop - base : plain.length;
        yield from == 0 && to == plain.length ? plain : plain.sublist(from, to);
      }
    } finally {
      await raf.close();
    }
  }

  /// Seluruh plaintext (untuk uji; pemutar memakai [read]).
  Future<Uint8List> readAll() async {
    final out = BytesBuilder(copy: false);
    await for (final c in read()) {
      out.add(c);
    }
    return out.takeBytes();
  }
}

/// SHA-256 heksa sebuah berkas, dibaca per aliran (tanpa memuat seluruh berkas).
Future<String> sha256OfFile(File f) async {
  final sink = Sha256().newHashSink();
  await for (final c in f.openRead()) {
    sink.add(c);
  }
  sink.close();
  return hex((await sink.hash()).bytes);
}

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
