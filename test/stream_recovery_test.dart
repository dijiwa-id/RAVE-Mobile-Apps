import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _track = Playable(id: 't1', kind: 'track', title: 'Lagu Uji', subtitle: 'Uji', durationMs: 1200000);

/// Sisi native just_audio tiruan lewat kanal platformnya, sehingga jalur galat asli (`errorStream`) ikut teruji.
class _Native {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final sinks = <String, MockStreamHandlerEventSink>{};
  final loads = <int>[]; // posisi awal (dtk) tiap pemuatan
  String id = '';
  int failLoads = 0; // jumlah pemuatan berikutnya yang gagal

  _Native() {
    m.setMockMethodCallHandler(const MethodChannel('com.ryanheise.just_audio.methods'), (call) async {
      if (call.method == 'init') _open((call.arguments as Map)['id'] as String);
      return <String, Object?>{};
    });
  }

  void _open(String i) {
    id = i;
    for (final kind in ['events', 'data']) {
      m.setMockStreamHandler(
        EventChannel('com.ryanheise.just_audio.$kind.$i'),
        MockStreamHandler.inline(onListen: (_, sink) {
          if (kind == 'events') sinks[i] = sink;
        }),
      );
    }
    m.setMockMethodCallHandler(MethodChannel('com.ryanheise.just_audio.methods.$i'), (call) async {
      if (call.method == 'androidEqualizerGetParameters') {
        return {'parameters': {'minDecibels': -15.0, 'maxDecibels': 15.0, 'bands': <Object>[]}};
      }
      if (call.method != 'load') return <String, Object?>{};
      final us = (call.arguments as Map)['initialPosition'] as int? ?? 0;
      loads.add(us ~/ 1000000);
      if (failLoads-- > 0) {
        emit(0, us, error: 0);
        throw PlatformException(code: '0', message: 'Source error');
      }
      emit(3, us);
      return <String, Object?>{'duration': 1200000000};
    });
  }

  void emit(int state, int us, {int? error}) => sinks[id]?.success(<String, Object?>{
        'processingState': state,
        'updateTime': DateTime.now().millisecondsSinceEpoch,
        'updatePosition': us,
        'bufferedPosition': us,
        'duration': 1200000000,
        'currentIndex': 0,
        'errorCode': error,
        'errorMessage': error == null ? null : 'Source error',
      });
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Native native;
  late Player p;
  late int sessions;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'locale': 'id'});
    native = _Native();
    sessions = 0;
    final settings = await Settings.load();
    p = http.runWithClient(
      () => Player(Api(settings), settings),
      () => MockClient((r) async => r.url.path == '/v1/playback/sessions'
          ? http.Response(jsonEncode({'session_id': 's${++sessions}', 'stream_url': '/v1/catalog/media/x.m4a'}), 201)
          : http.Response('{}', 200)),
    )..debugWire();
    await p.playQueue([_track]);
    await _settle();
    expect(sessions, 1);
    expect(native.loads, [0]);
  });

  test('galat di tengah lagu → sesi baru, lanjut di posisi yang sama', () async {
    native.emit(0, 1000 * 1000000, error: 0);
    await _settle();
    expect(p.session?.sessionId, 's2');
    expect(native.loads, [0, 1000]);
    expect(p.error, isNull);
  });

  test('galat terus di detik 0 → berhenti setelah 2 percobaan dengan pesan, coba ulang manual jalan lagi', () async {
    for (var i = 0; i < 5; i++) {
      native.emit(0, 0, error: 0);
      await _settle();
    }
    expect(sessions, 3);
    expect(p.error, isNotNull);
    await p.retry();
    await _settle();
    expect(sessions, 4);
    expect(p.error, isNull);
  });

  test('gagal saat memuat → sesi baru dan tetap diputar', () async {
    native.failLoads = 1;
    await p.playQueue([_track]);
    await _settle();
    expect(sessions, 3);
    expect(p.playing, isTrue);
    expect(p.error, isNull);
  });

  test('gagal memuat terus → berhenti setelah 2 percobaan dengan pesan', () async {
    native.failLoads = 99;
    await p.playQueue([_track]);
    await _settle();
    expect(sessions, 4);
    expect(p.error, isNotNull);
  });
}
