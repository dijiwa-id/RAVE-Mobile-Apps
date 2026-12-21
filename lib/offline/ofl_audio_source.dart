import 'package:just_audio/just_audio.dart';

import 'ofl.dart';

// ignore_for_file: experimental_member_use
// StreamAudioSource ditandai eksperimental oleh just_audio, tetapi satu-satunya jalur resmi untuk sumber kustom
// (sumber terdekripsi per rentang). Versi just_audio dikunci di pubspec.lock.

/// Sumber audio just_audio dari berkas `RAVEOFL1`: mendekripsi potongan 64 KiB sesuai rentang yang diminta (seek tanpa
/// mendekripsi seluruh berkas). Plaintext tidak pernah ditulis ke disk; hanya lewat proxy loopback just_audio.
class OflAudioSource extends StreamAudioSource {
  OflAudioSource(this.reader, {super.tag});
  final OflReader reader;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final from = start ?? 0, to = end ?? reader.plainSize;
    return StreamAudioResponse(
      sourceLength: reader.plainSize,
      contentLength: to - from,
      offset: from,
      stream: reader.read(from, to),
      contentType: 'audio/mp4',
    );
  }
}
