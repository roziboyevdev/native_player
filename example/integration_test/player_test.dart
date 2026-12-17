import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:native_player/native_player.dart';

/// Runs against the real platform players, on a device or simulator:
///
///     flutter test integration_test
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const clip = NativeMedia.asset('assets/clip.mp4');

  late NativePlayer player;
  late List<NativePlayerEvent> events;

  Future<void> show(WidgetTester tester, NativePlayer player) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: NativePlayerView(player: player),
              ),
            ),
          ),
        ),
      );

  /// Pumps frames until [test] holds for the player's value.
  Future<void> until(
    WidgetTester tester,
    bool Function(NativePlayerValue value) test, {
    String? reason,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!test(player.value)) {
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'Timed out waiting for: ${reason ?? 'condition'}\n${player.value}',
        );
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Copies a bundled asset to a real file and returns its path.
  Future<String> fileOf(String asset) async {
    final data = await rootBundle.load(asset);
    final file = File(
      '${Directory.systemTemp.path}/native_player_${asset.split('/').last}',
    );
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return file.path;
  }

  setUp(() {
    player = NativePlayer();
    events = [];
    player.events.listen(events.add);
  });

  tearDown(() => player.dispose());

  testWidgets('opens an asset and plays it', (tester) async {
    await show(tester, player);
    expect(player.value.status, NativePlayerStatus.idle);

    await player.open(clip);
    expect(player.value.status, NativePlayerStatus.loading);
    await until(
      tester,
      (v) => v.status == NativePlayerStatus.ready,
      reason: 'ready',
    );
    await until(
      tester,
      (v) => v.position > const Duration(milliseconds: 800),
      reason: 'position advances',
    );

    final value = player.value;
    expect(value.isPlaying, isTrue);
    expect(value.size, const Size(320, 180));
    expect(value.aspectRatio, closeTo(16 / 9, 0.01));
    expect(value.duration.inMilliseconds, closeTo(6000, 150));
    expect(value.error, isNull);
    expect(value.isLive, isFalse);
  });

  testWidgets('does not start when autoPlay is false', (tester) async {
    await show(tester, player);
    await player.open(clip, autoPlay: false);
    await until(tester, (v) => v.status == NativePlayerStatus.ready);
    await tester.pump(const Duration(milliseconds: 700));

    expect(player.value.isPlaying, isFalse);
    expect(player.value.position, lessThan(const Duration(milliseconds: 100)));
  });

  testWidgets('pauses, resumes and seeks', (tester) async {
    await show(tester, player);
    await player.open(clip);
    await until(tester, (v) => v.position > const Duration(milliseconds: 500));

    await player.pause();
    await until(tester, (v) => !v.isPlaying, reason: 'paused');
    final pausedAt = player.value.position;
    await tester.pump(const Duration(milliseconds: 800));
    expect(
      (player.value.position - pausedAt).inMilliseconds.abs(),
      lessThan(120),
      reason: 'the position must not move while paused',
    );

    await player.seek(const Duration(seconds: 4));
    // Shown at once, before the engine confirms.
    expect(player.value.position, const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 800));
    expect(player.value.position.inMilliseconds, closeTo(4000, 150));
    expect(player.value.isPlaying, isFalse, reason: 'a seek keeps the pause');

    await player.play();
    await until(
      tester,
      (v) => v.isPlaying && v.position > const Duration(milliseconds: 4400),
      reason: 'resumed after the seek',
    );
  });

  testWidgets('starts at the requested position', (tester) async {
    await show(tester, player);
    await player.open(
      clip,
      startAt: const Duration(seconds: 3),
      autoPlay: false,
    );
    await until(tester, (v) => v.status == NativePlayerStatus.ready);
    await tester.pump(const Duration(milliseconds: 500));

    expect(player.value.position.inMilliseconds, closeTo(3000, 150));
  });

  testWidgets('reports the end and starts over on play', (tester) async {
    await show(tester, player);
    await player.open(clip, startAt: const Duration(seconds: 4));
    await until(tester, (v) => v.isCompleted, reason: 'completed');

    expect(player.value.isPlaying, isFalse);
    expect(events.whereType<NativePlayerCompletedEvent>(), hasLength(1));

    await player.play();
    await until(
      tester,
      (v) =>
          v.status == NativePlayerStatus.ready &&
          v.isPlaying &&
          v.position > const Duration(milliseconds: 300) &&
          v.position < const Duration(seconds: 3),
      reason: 'restarted from the beginning',
    );
  });

  testWidgets('loops without reporting the end', (tester) async {
    await show(tester, player);
    await player.setLooping(true);
    await player.open(clip, startAt: const Duration(milliseconds: 4800));
    await until(tester, (v) => v.position > const Duration(seconds: 5));
    await until(
      tester,
      (v) => v.position < const Duration(seconds: 2) && v.isPlaying,
      reason: 'wrapped around',
    );

    expect(player.value.isLooping, isTrue);
    expect(events.whereType<NativePlayerCompletedEvent>(), isEmpty);
  });

  testWidgets('applies speed and volume', (tester) async {
    await show(tester, player);
    await player.setSpeed(2);
    await player.setVolume(0.25);
    await player.open(clip);
    await until(tester, (v) => v.position > const Duration(milliseconds: 200));

    final from = player.value.position;
    final clock = Stopwatch()..start();
    await tester.pump(const Duration(seconds: 1));
    final played = player.value.position - from;
    final rate = played.inMilliseconds / clock.elapsedMilliseconds;

    expect(rate, closeTo(2, 0.4), reason: 'twice as fast as the clock');
    expect(player.value.speed, 2);
    expect(player.value.volume, closeTo(0.25, 0.001));
  });

  testWidgets('plays a file', (tester) async {
    await show(tester, player);
    await player.open(NativeMedia.file(await fileOf('assets/clip.mp4')));
    await until(
      tester,
      (v) => v.status == NativePlayerStatus.ready && v.position > Duration.zero,
      reason: 'file plays',
    );
    expect(player.value.size, const Size(320, 180));
  });

  testWidgets('joins a video-only stream with its audio stream', (
    tester,
  ) async {
    await show(tester, player);
    final video = Uri.file(await fileOf('assets/video_only.mp4'));
    final audio = Uri.file(await fileOf('assets/audio_only.m4a'));
    await player.open(
      NativeMedia.network(video.toString(), audioUrl: audio.toString()),
    );
    await until(
      tester,
      (v) =>
          v.status == NativePlayerStatus.ready &&
          v.position > const Duration(milliseconds: 800),
      reason: 'merged media plays',
    );

    expect(player.value.size, const Size(320, 180));
    expect(player.value.duration.inMilliseconds, closeTo(6000, 200));
    expect(player.value.error, isNull);
  });

  /// Plays the two fragmented streams from [video] and [audio] and checks
  /// that they end when they should.
  Future<void> expectFragmentedStreamsPlay(
    WidgetTester tester,
    Uri video,
    Uri audio,
  ) async {
    await show(tester, player);
    await player.open(
      NativeMedia.network(video.toString(), audioUrl: audio.toString()),
    );
    await until(
      tester,
      (v) =>
          v.status == NativePlayerStatus.ready &&
          v.position > const Duration(milliseconds: 500),
      reason: 'fragmented streams play',
    );
    // Both files state their 6 seconds up front and then carry them in
    // fragments, which AVFoundation on its own counts twice.
    expect(player.value.duration.inMilliseconds, closeTo(6000, 200));

    await player.seek(const Duration(milliseconds: 4500));
    await until(
      tester,
      (v) => v.isCompleted,
      reason: 'ends after 6 seconds, not after 12',
      timeout: const Duration(seconds: 6),
    );
    expect(player.value.error, isNull);
  }

  testWidgets('fragmented streams are as long as they say', (tester) async {
    await expectFragmentedStreamsPlay(
      tester,
      Uri.file(await fileOf('assets/fragmented_video.mp4')),
      Uri.file(await fileOf('assets/fragmented_audio.m4a')),
    );
  });

  testWidgets(
    'fragmented streams are as long as they say over HTTP',
    (tester) async {
      final files = {
        '/video': File(await fileOf('assets/fragmented_video.mp4')),
        '/audio': File(await fileOf('assets/fragmented_audio.m4a')),
      };
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final response = request.response;
        try {
          final bytes = await files[request.uri.path]!.readAsBytes();
          final range = RegExp(r'bytes=(\d+)-(\d*)')
              .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
          final start = range == null ? 0 : int.parse(range.group(1)!);
          final last = int.tryParse(range?.group(2) ?? '') ?? bytes.length - 1;
          final end = last.clamp(start, bytes.length - 1);
          response
            ..statusCode = range == null
                ? HttpStatus.ok
                : HttpStatus.partialContent
            ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..headers.contentType = ContentType.parse(
              request.uri.path == '/video' ? 'video/mp4' : 'audio/mp4',
            )
            ..contentLength = end - start + 1;
          if (range != null) {
            response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${bytes.length}',
            );
          }
          response.add(bytes.sublist(start, end + 1));
          await response.close();
        } on Object {
          // The player dropped the connection (a seek, the end).
        }
      });

      final base = 'http://${server.address.address}:${server.port}';
      await expectFragmentedStreamsPlay(
        tester,
        Uri.parse('$base/video'),
        Uri.parse('$base/audio'),
      );
    },
    // The example app does not allow plain HTTP on Android.
    skip: !Platform.isIOS,
  );

  testWidgets('reports a rotated video in its displayed shape', (tester) async {
    await show(tester, player);
    await player.open(const NativeMedia.asset('assets/rotated.mp4'));
    await until(
      tester,
      (v) => v.size != null && v.position > Duration.zero,
      reason: 'rotated video plays',
    );

    expect(player.value.size, const Size(180, 320));
    expect(player.value.aspectRatio, lessThan(1));
  });

  testWidgets('opens another media over the current one', (tester) async {
    await show(tester, player);
    await player.open(clip);
    await until(tester, (v) => v.position > const Duration(milliseconds: 500));

    await player.open(
      const NativeMedia.asset('assets/rotated.mp4'),
      startAt: const Duration(seconds: 2),
    );
    await until(
      tester,
      (v) =>
          v.status == NativePlayerStatus.ready &&
          v.size == const Size(180, 320) &&
          v.position > const Duration(milliseconds: 2200),
      reason: 'the second media plays from its start position',
    );
  });

  testWidgets('reports a missing media as an error and recovers', (
    tester,
  ) async {
    await show(tester, player);
    await player.open(
      NativeMedia.file(
        '${Directory.systemTemp.path}/native_player_missing.mp4',
      ),
    );
    await until(tester, (v) => v.hasError, reason: 'error state');

    expect(player.value.error, isNotNull);
    expect(player.value.isPlaying, isFalse);
    expect(events.whereType<NativePlayerErrorEvent>(), isNotEmpty);

    await player.open(clip);
    await until(
      tester,
      (v) =>
          v.status == NativePlayerStatus.ready &&
          v.error == null &&
          v.position > Duration.zero,
      reason: 'plays again after a failure',
    );
  });

  testWidgets('stop unloads the media', (tester) async {
    await show(tester, player);
    await player.open(clip);
    await until(tester, (v) => v.position > const Duration(milliseconds: 300));

    await player.stop();
    await tester.pump(const Duration(milliseconds: 500));

    final value = player.value;
    expect(value.status, NativePlayerStatus.idle);
    expect(value.isPlaying, isFalse);
    expect(value.position, Duration.zero);
    expect(value.size, isNull);
    expect(player.media, isNull);
  });

  testWidgets('two players play at the same time', (tester) async {
    final second = NativePlayer();
    addTearDown(second.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(child: NativePlayerView(player: player)),
              Expanded(child: NativePlayerView(player: second)),
            ],
          ),
        ),
      ),
    );
    await player.open(clip);
    await second.open(const NativeMedia.asset('assets/rotated.mp4'));
    await until(tester, (v) => v.position > const Duration(milliseconds: 500));
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (second.value.position < const Duration(milliseconds: 500)) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'second plays');
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(player.value.size, const Size(320, 180));
    expect(second.value.size, const Size(180, 320));
  });

  testWidgets('settings can be switched at any time', (tester) async {
    await show(tester, player);
    expect(player.value.backgroundPlayback, isFalse);
    expect(player.value.pictureInPicture, isFalse);

    await player.open(clip);
    await until(tester, (v) => v.position > const Duration(milliseconds: 300));

    await player.setBackgroundPlayback(true);
    await player.setPictureInPicture(true, autoEnter: false);
    await player.setSkipControls(next: true, previous: true);
    await player.updateMetadata(
      const NativeMediaMetadata(title: 'Clip', artist: 'native_player'),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(player.value.backgroundPlayback, isTrue);
    expect(player.value.pictureInPicture, isTrue);
    expect(player.value.autoEnterPictureInPicture, isFalse);
    expect(player.value.isPlaying, isTrue, reason: 'playback is not disturbed');

    await player.setBackgroundPlayback(false);
    await player.setPictureInPicture(false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(player.value.backgroundPlayback, isFalse);
    expect(player.value.pictureInPicture, isFalse);
    expect(player.value.isPictureInPictureAvailable, isFalse);
    expect(player.value.isInPictureInPicture, isFalse);
    expect(player.value.isPlaying, isTrue);
  });

  testWidgets('switching settings back and forth quickly is safe', (
    tester,
  ) async {
    await show(tester, player);
    await player.open(clip);
    await player.setLooping(true);
    await until(tester, (v) => v.position > const Duration(milliseconds: 300));

    // No pause between the calls: on Android the playback service of the
    // previous round is still shutting down when the next one starts.
    for (var round = 0; round < 12; round++) {
      await player.setBackgroundPlayback(true);
      await player.setPictureInPicture(true);
      await player.setBackgroundPlayback(false);
      await player.setPictureInPicture(false);
      if (round.isEven) await tester.pump(const Duration(milliseconds: 60));
    }
    await player.setBackgroundPlayback(true);
    await tester.pump(const Duration(milliseconds: 500));

    expect(player.value.backgroundPlayback, isTrue);
    expect(player.value.pictureInPicture, isFalse);
    expect(player.value.hasError, isFalse);
    expect(player.value.isPlaying, isTrue, reason: 'playback is not disturbed');
    final before = player.value.position;
    await tester.pump(const Duration(milliseconds: 600));
    expect(player.value.position, isNot(before));
  });

  testWidgets('a disposed player ignores further calls', (tester) async {
    final extra = NativePlayer();
    await show(tester, extra);
    await extra.open(clip);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox());
    await extra.dispose();

    await extra.play();
    await extra.seek(const Duration(seconds: 1));
    await extra.dispose();
    expect(extra.isDisposed, isTrue);
  });
}
