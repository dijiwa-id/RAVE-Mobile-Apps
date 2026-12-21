import 'package:flutter/foundation.dart';

const _flag = bool.fromEnvironment('RAVE_OFFLINE');

/// Gerbang klien unduhan offline (ADR-0004, syarat keamanan C1a): seluruh UI unduhan dan jalur putar lokal mati kecuali
/// build memakai `--dart-define=RAVE_OFFLINE=true` (default mati). `download.enabled` di server bersifat global (dipakai juga
/// desktop), jadi bukan pengganti gerbang ini.
class OfflineGate {
  OfflineGate._();
  static bool _on = _flag;
  static bool get enabled => _on;

  /// Uji: paksa nyala/mati; kembalikan dengan [debugReset].
  @visibleForTesting
  static set debugEnabled(bool v) => _on = v;
  @visibleForTesting
  static void debugReset() => _on = _flag;
}
