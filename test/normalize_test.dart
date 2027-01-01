import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/offline/gate.dart';
import 'package:rave_mobile/offline/manager.dart';
import 'package:rave_mobile/offline/ofl.dart';
import 'package:rave_mobile/offline/play_log.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _loud = Playable(id: 't1', kind: 'track', title: 'Lagu Keras', subtitle: 'Uji', durationMs: 180000);
const _local = Playable(id: 't2', kind: 'track', title: 'Lagu Unduhan', subtitle: 'Uji', durationMs: 180000);

class _Reader extends Fake implements OflReader {}

class _Playback extends Fake implements OflPlayback {
  @override
  OflReader get reader => _Reader();
}

/// Semua konten dianggap terunduh.
class _Offline extends Fake implements OfflineManager {
  @override
  bool has(String kind, String id) => true;
  @override
  Future<OflPlayback?> open(String kind, String id) async => _Playback();
  @override
  Future<LocalPlayTracker?> beginPlay(OflPlayback pb) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  MockStreamHandlerEventSink? events;
  final calls = <(String, Map<Object?, Object?>)>[];
  late Player p;
  var online = true;
  double gainDb = -6;

  void mock(String name) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        final args = (call.arguments as Map?) ?? const {};
        if (call.method == 'init') {
          final id = args['id'] as String;
          for (final kind in ['events', 'data']) {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockStreamHandler(EventChannel('com.ryanheise.just_audio.$kind.$id'), MockStreamHandler.inline(onListen: (_, sink) {
              if (kind == 'events') events = sink;
            }));
          }
          mock('com.ryanheise.just_audio.methods.$id');
        }
        calls.add((call.method, args));
        if (call.method == 'androidEqualizerGetParameters') {
          return {'parameters': {'minDecibels': -15.0, 'maxDecibels': 15.0, 'bands': <Object>[]}};
        }
        if (call.method != 'load') return <String, Object?>{};
        events?.success(<String, Object?>{
          'processingState': 3, // ready
          'updateTime': DateTime.now().millisecondsSinceEpoch,
          'updatePosition': 0,
          'bufferedPosition': 0,
          'duration': 180000000,
          'currentIndex': 0,
        });
        return <String, Object?>{'duration': 180000000};
      });

  Future<void> start(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues({'locale': 'id', ...prefs});
    calls.clear();
    online = true;
    mock('com.ryanheise.just_audio.methods');
    final settings = await Settings.load();
    p = http.runWithClient(
      () => Player(Api(settings), settings),
      () => MockClient((r) async {
        if (!online) throw http.ClientException('offline');
        return r.url.path == '/v1/playback/sessions'
            ? http.Response(jsonEncode({'session_id': 's1', 'stream_url': '/v1/catalog/media/x.m4a', 'loudness_gain_db': gainDb}), 201)
            : http.Response('{}', 200);
      }),
    )..debugWire();
  }

  Future<void> play(Playable item) async {
    await p.playQueue([item]);
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }

  double volume() => calls.lastWhere((c) => c.$1 == 'setVolume').$2['volume'] as double;

  test('belum pernah diatur → menyala: lagu keras dipelankan sesuai gain server', () async {
    gainDb = -6;
    await start({});
    expect(p.settings.normalizeVolume, isTrue);
    await play(_loud);
    expect(p.audio.volume, closeTo(0.501, 0.001));
    expect(volume(), closeTo(0.501, 0.001));
  });

  test('pernah dimatikan pengguna → tetap mati', () async {
    gainDb = -6;
    await start({'normalize': false});
    expect(p.settings.normalizeVolume, isFalse);
    await play(_loud);
    expect(p.audio.volume, 1.0);
  });

  test('lagu unduhan tidak mewarisi gain lagu sebelumnya', () async {
    gainDb = -6;
    await start({});
    OfflineGate.debugEnabled = true;
    addTearDown(OfflineGate.debugReset);
    p.offline = _Offline();
    await play(_loud);
    expect(p.audio.volume, closeTo(0.501, 0.001));
    online = false;
    await play(_local);
    expect(p.localPlayback, isTrue);
    expect(p.audio.volume, 1.0);
  });
}
