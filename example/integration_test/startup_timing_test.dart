import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:native_player/native_player.dart';
import 'package:native_player/src/chunk_proxy.dart';

/// Measures how long real YouTube videos take to start with the real
/// platform players. Needs a network that reaches YouTube:
///
///     flutter test integration_test/startup_timing_test.dart -d <device>
///
/// Three cases, each timed several times:
///
/// - cold: `open` of a video that was never looked up, once per video;
/// - prefetched: `open` of a video that was looked up before;
/// - paused: opened with `autoPlay: false`, left alone for three seconds,
///   then `play`.
///
/// For every sample two moments are taken: when the player first reports
/// that it plays (ready, playing, not buffering), and when the position
/// first moves. The summary is printed as one `STARTUP_TIMING` line of JSON.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Blender's open films: public, long, and with adaptive streams.
  const videos = [
    'aqz-KE-bpKQ', // Big Buck Bunny
    'eRsGyueVLvQ', // Sintel
    'R6MlUcmOul8', // Tears of Steel
    'WhWc3b3KhnY', // Spring
  ];
  const samples = int.fromEnvironment('SAMPLES', defaultValue: 6);

  /// Added to every request the iOS proxy makes upstream, in milliseconds:
  /// `--dart-define=UPSTREAM_DELAY=100` stands in for a mobile network.
  const upstreamDelay = int.fromEnvironment('UPSTREAM_DELAY');

  late NativePlayer player;

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: NativePlayerView(player: player),
          ),
        ),
      ),
    ),
  );

  /// Keeps frames coming until [done] completes, or fails after [timeout].
  Future<T> pumpUntil<T>(
    WidgetTester tester,
    Future<T> done, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    T? result;
    var finished = false;
    Object? error;
    unawaited(
      done.then(
        (value) {
          result = value;
          finished = true;
        },
        onError: (Object e) {
          error = e;
          finished = true;
        },
      ),
    );
    final deadline = DateTime.now().add(timeout);
    while (!finished) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('${player.value}', timeout);
      }
      // Not `tester.pump`: that waits for a frame, which never comes while
      // the app is hidden.
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
    if (error != null) throw error!;
    return result as T;
  }

  /// The milliseconds of [watch] when [test] first holds for the player.
  Future<int> mark(
    Stopwatch watch,
    bool Function(NativePlayerValue value) test,
  ) {
    final completer = Completer<int>();
    void check() {
      if (completer.isCompleted) return;
      final value = player.value;
      if (value.hasError) {
        completer.completeError(StateError('${value.error}'));
      } else if (test(value)) {
        completer.complete(watch.elapsedMilliseconds);
      }
    }

    player.addListener(check);
    check();
    return completer.future.whenComplete(() => player.removeListener(check));
  }

  bool playing(NativePlayerValue v) =>
      v.status == NativePlayerStatus.ready && v.isPlaying && !v.isBuffering;
  bool moved(NativePlayerValue v) =>
      v.status == NativePlayerStatus.ready && v.position > Duration.zero;

  /// One sample: what [start] does, timed from its call to playback.
  Future<({int playing, int moved})> timed(
    WidgetTester tester,
    Future<void> Function() start,
  ) async {
    final watch = Stopwatch();
    final atPlaying = mark(watch, playing);
    final atMoved = mark(watch, moved);
    watch.start();
    final result = await pumpUntil(
      tester,
      start().then((_) => Future.wait([atPlaying, atMoved])),
    );
    return (playing: result[0], moved: result[1]);
  }

  int median(List<int> values) {
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2];
  }

  final results = <String, List<({int playing, int moved})>>{};

  void record(String name, ({int playing, int moved}) sample) {
    (results[name] ??= []).add(sample);
    debugPrint(
      'startup $name: playing ${sample.playing} ms, '
      'moved ${sample.moved} ms',
    );
  }

  tearDown(() async {
    await player.dispose();
  });

  testWidgets('YouTube start-up', (tester) async {
    ChunkProxyHost.debugUpstreamDelay = const Duration(
      milliseconds: upstreamDelay,
    );
    await NativeYoutube.warmUp();
    // YouTube asks a client that looks videos up again and again to sign
    // in: every video is looked up once, by its cold open, and the other
    // samples open it with what that lookup found.
    for (final id in videos) {
      player = NativePlayer(systemControls: false);
      await show(tester);
      record(
        'cold',
        await timed(
          tester,
          () => player.open(NativeMedia.youtube(id, maxHeight: 720)),
        ),
      );
      await player.dispose();
    }
    for (var i = 0; i < samples; i++) {
      final id = videos[i % videos.length];

      // Prefetched: looked up before, then opened.
      expect(await pumpUntil(tester, NativeYoutube.prefetch(id)), isTrue);
      player = NativePlayer(systemControls: false);
      await show(tester);
      record(
        'prefetched',
        await timed(
          tester,
          () => player.open(NativeMedia.youtube(id, maxHeight: 720)),
        ),
      );
      await player.dispose();

      // Paused: opened without playing, played three seconds later.
      player = NativePlayer(systemControls: false);
      await show(tester);
      await player.open(
        NativeMedia.youtube(id, maxHeight: 720),
        autoPlay: false,
      );
      await pumpUntil(
        tester,
        mark(Stopwatch(), (v) => v.status == NativePlayerStatus.ready),
      );
      await pumpUntil(tester, Future<void>.delayed(const Duration(seconds: 3)));
      record('paused', await timed(tester, player.play));
      await player.dispose();
    }
    player = NativePlayer(systemControls: false);

    final summary = {
      'upstreamDelayMs': upstreamDelay,
      for (final MapEntry(:key, :value) in results.entries)
        key: {
          'playingMs': median([for (final s in value) s.playing]),
          'movedMs': median([for (final s in value) s.moved]),
          'firstMovedMs': value.first.moved,
          'samples': [for (final s in value) s.moved],
        },
    };
    debugPrint('STARTUP_TIMING ${jsonEncode(summary)}');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
