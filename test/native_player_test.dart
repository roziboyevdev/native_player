import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/native_player.dart';

import 'fake_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlatform platform;

  setUp(() => platform = FakePlatform());
  tearDown(() => platform.dispose());

  const media = NativeMedia.network(
    'https://example.com/video.mp4',
    audioUrl: 'https://example.com/audio.m4a',
    headers: {'Authorization': 'Bearer token'},
    metadata: NativeMediaMetadata(title: 'Title', artist: 'Artist'),
  );

  group('creation', () {
    test('creates the native player with its settings', () async {
      final player = NativePlayer(
        backgroundPlayback: true,
        pictureInPicture: true,
        autoEnterPictureInPicture: false,
        systemControls: false,
      );
      await player.initialized;

      expect(platform.methods, ['init', 'create']);
      expect(platform.argumentsOf('create'), {
        'systemControls': false,
        'backgroundPlayback': true,
        'pictureInPicture': true,
        'autoEnterPictureInPicture': false,
      });
      expect(player.playerId, 1);
      expect(player.textureId, 42);
      expect(player.value.backgroundPlayback, isTrue);
      expect(player.value.pictureInPicture, isTrue);
      expect(player.value.autoEnterPictureInPicture, isFalse);
      await player.dispose();
    });

    test('starts with everything off and nothing open', () async {
      final player = NativePlayer();
      await player.initialized;

      expect(player.value, const NativePlayerValue());
      expect(player.value.status, NativePlayerStatus.idle);
      expect(player.value.backgroundPlayback, isFalse);
      expect(player.value.pictureInPicture, isFalse);
      expect(player.media, isNull);
      await player.dispose();
    });

    test('initializes the platform once for several players', () async {
      final first = NativePlayer();
      final second = NativePlayer();
      await Future.wait([first.initialized, second.initialized]);

      expect(platform.methods.where((m) => m == 'init'), hasLength(1));
      expect({first.playerId, second.playerId}, {1, 2});
      await first.dispose();
      await second.dispose();
    });

    test('commands sent before creation finished are not lost', () async {
      final player = NativePlayer();
      // Not awaiting `initialized` on purpose.
      await player.open(media);

      expect(platform.methods, ['init', 'create', 'open']);
      await player.dispose();
    });
  });

  group('media', () {
    test('open sends the media and shows it as loading at once', () async {
      final player = NativePlayer();
      final opening = player.open(
        media,
        startAt: const Duration(seconds: 12),
        autoPlay: false,
      );

      expect(player.value.status, NativePlayerStatus.loading);
      expect(player.value.position, const Duration(seconds: 12));
      expect(player.value.isPlaying, isFalse);
      expect(player.media, media);

      await opening;
      expect(platform.argumentsOf('open'), {
        'id': 1,
        'token': 1,
        'media': {
          'kind': 'network',
          'uri': 'https://example.com/video.mp4',
          'audioUrl': 'https://example.com/audio.m4a',
          'headers': {'Authorization': 'Bearer token'},
          'package': null,
          'metadata': {
            'title': 'Title',
            'artist': 'Artist',
            'album': null,
            'artworkUrl': null,
          },
        },
        'startMs': 12000,
        'autoPlay': false,
      });
      await player.dispose();
    });

    test('opening clears a previous error', () async {
      final player = NativePlayer();
      await player.open(media);
      platform.sendState(
        1,
        token: 1,
        status: 'error',
        errorCode: 'io',
        errorMessage: 'offline',
      );
      await pumpEventQueue();
      expect(player.value.hasError, isTrue);
      expect(player.value.hasMedia, isFalse);

      final opening = player.open(media);
      expect(player.value.error, isNull);
      expect(player.value.status, NativePlayerStatus.loading);
      await opening;
      await player.dispose();
    });

    test('retry opens the same media where it stopped', () async {
      final player = NativePlayer();
      await player.open(media);
      platform.sendState(1, token: 1, positionMs: 30000);
      await pumpEventQueue();

      await player.retry();
      final arguments = platform.argumentsOf('open');
      expect(arguments['startMs'], 30000);
      expect(arguments['token'], 2);
      await player.dispose();
    });

    test('retry does nothing when no media was opened', () async {
      final player = NativePlayer();
      await player.retry();

      expect(platform.methods, isNot(contains('open')));
      await player.dispose();
    });

    test('stop unloads the media', () async {
      final player = NativePlayer();
      await player.open(media);
      platform.sendState(1, token: 1, playing: true, positionMs: 5000);
      await pumpEventQueue();

      await player.stop();
      expect(player.value.status, NativePlayerStatus.idle);
      expect(player.value.isPlaying, isFalse);
      expect(player.value.position, Duration.zero);
      expect(player.value.size, isNull);
      expect(player.media, isNull);
      expect(platform.argumentsOf('stop'), {'id': 1, 'token': 2});
      await player.dispose();
    });

    test('updateMetadata forwards the new description', () async {
      final player = NativePlayer();
      await player.updateMetadata(
        const NativeMediaMetadata(title: 'New', artworkUrl: 'https://e.com/a'),
      );

      expect(platform.argumentsOf('setMetadata')['metadata'], {
        'title': 'New',
        'artist': null,
        'album': null,
        'artworkUrl': 'https://e.com/a',
      });
      await player.dispose();
    });
  });

  group('state', () {
    test('a snapshot from the platform becomes the value', () async {
      final player = NativePlayer(pictureInPicture: true);
      await player.open(media);
      var notified = 0;
      player.addListener(() => notified++);

      platform.sendState(
        1,
        token: 1,
        playing: true,
        buffering: true,
        positionMs: 1500,
        durationMs: 90000,
        bufferedMs: 20000,
        speed: 1.5,
        volume: 0.5,
        looping: true,
        width: 1280,
        height: 720,
        pipActive: true,
        pipAvailable: true,
      );
      await pumpEventQueue();

      final value = player.value;
      expect(notified, 1);
      expect(value.status, NativePlayerStatus.ready);
      expect(value.isPlaying, isTrue);
      expect(value.isBuffering, isTrue);
      expect(value.position, const Duration(milliseconds: 1500));
      expect(value.duration, const Duration(seconds: 90));
      expect(value.buffered, const Duration(seconds: 20));
      expect(value.speed, 1.5);
      expect(value.volume, 0.5);
      expect(value.isLooping, isTrue);
      expect(value.size, const Size(1280, 720));
      expect(value.aspectRatio, closeTo(16 / 9, 0.001));
      expect(value.isInPictureInPicture, isTrue);
      expect(value.isPictureInPictureAvailable, isTrue);
      // Settings are owned by Dart and survive snapshots.
      expect(value.pictureInPicture, isTrue);
      await player.dispose();
    });

    test('a snapshot of the previous media is ignored', () async {
      final player = NativePlayer();
      await player.open(media);
      await player.open(media, startAt: const Duration(seconds: 3));

      platform.sendState(1, token: 1, positionMs: 59000, status: 'completed');
      await pumpEventQueue();

      expect(player.value.status, NativePlayerStatus.loading);
      expect(player.value.position, const Duration(seconds: 3));

      platform.sendState(1, token: 2, positionMs: 3100, playing: true);
      await pumpEventQueue();
      expect(player.value.status, NativePlayerStatus.ready);
      expect(player.value.position, const Duration(milliseconds: 3100));
      await player.dispose();
    });

    test('events of another player are ignored', () async {
      final first = NativePlayer();
      final second = NativePlayer();
      await Future.wait([first.initialized, second.initialized]);

      platform.sendState(2, playing: true, positionMs: 700);
      await pumpEventQueue();

      expect(first.value.isPlaying, isFalse);
      expect(second.value.isPlaying, isTrue);
      await first.dispose();
      await second.dispose();
    });

    test('an error snapshot carries the error', () async {
      final player = NativePlayer();
      await player.initialized;
      platform.sendState(
        1,
        status: 'error',
        errorCode: 'ERROR_CODE_IO',
        errorMessage: 'Unable to connect',
      );
      await pumpEventQueue();

      expect(player.value.hasError, isTrue);
      expect(
        player.value.error,
        const NativePlayerError(
          code: 'ERROR_CODE_IO',
          message: 'Unable to connect',
        ),
      );
      await player.dispose();
    });

    test('a missing size means audio only', () async {
      final player = NativePlayer();
      await player.initialized;
      platform.sendState(1, width: 0, height: 0);
      await pumpEventQueue();

      expect(player.value.size, isNull);
      expect(player.value.aspectRatio, 16 / 9);
      await player.dispose();
    });

    test('the Android rotation arrives as quarter turns', () async {
      final player = NativePlayer();
      await player.initialized;
      platform.sendState(1, width: 720, height: 1280, rotation: 90);
      await pumpEventQueue();

      expect(player.value.rotationQuarterTurns, 1);
      expect(player.value.size, const Size(720, 1280));
      await player.dispose();
    });
  });

  group('events', () {
    test('one-off happenings arrive through the stream', () async {
      final player = NativePlayer();
      await player.initialized;
      final events = <NativePlayerEvent>[];
      player.events.listen(events.add);

      platform
        ..send(1, 'completed')
        ..send(1, 'error', {'code': 'io', 'message': 'offline'})
        ..send(1, 'skipToNext')
        ..send(1, 'skipToPrevious')
        ..send(1, 'pictureInPicture', {'change': 'entered'})
        ..send(1, 'pictureInPicture', {'change': 'restored'})
        ..send(1, 'pictureInPicture', {'change': 'dismissed'})
        ..send(1, 'somethingNew');
      await pumpEventQueue();

      expect(events, hasLength(7));
      expect(events[0], isA<NativePlayerCompletedEvent>());
      expect(
        (events[1] as NativePlayerErrorEvent).error,
        const NativePlayerError(code: 'io', message: 'offline'),
      );
      expect(events[2], isA<NativePlayerSkipToNextEvent>());
      expect(events[3], isA<NativePlayerSkipToPreviousEvent>());
      expect([
        for (final e in events.whereType<NativePlayerPictureInPictureEvent>())
          e.change,
      ], PictureInPictureChange.values);
      await player.dispose();
    });
  });

  group('transport', () {
    test('play, pause and playOrPause', () async {
      final player = NativePlayer();
      await player.play();
      await player.pause();
      await player.playOrPause();
      platform.sendState(1, playing: true);
      await pumpEventQueue();
      await player.playOrPause();

      expect(platform.methods.skip(2), ['play', 'pause', 'play', 'pause']);
      await player.dispose();
    });

    test('seek shows the target at once and clamps it to the media', () async {
      final player = NativePlayer();
      await player.initialized;
      platform.sendState(1, durationMs: 60000, positionMs: 10000);
      await pumpEventQueue();

      final seeking = player.seek(const Duration(seconds: 20));
      expect(player.value.position, const Duration(seconds: 20));
      await seeking;
      expect(platform.argumentsOf('seek')['positionMs'], 20000);

      await player.seek(const Duration(minutes: 5));
      expect(platform.argumentsOf('seek')['positionMs'], 60000);

      await player.seek(const Duration(seconds: -5));
      expect(platform.argumentsOf('seek')['positionMs'], 0);

      await player.seekBy(const Duration(seconds: 10));
      expect(platform.argumentsOf('seek')['positionMs'], 10000);
      await player.dispose();
    });

    test('speed, volume and looping', () async {
      final player = NativePlayer();
      await player.setSpeed(1.25);
      await player.setVolume(3);
      await player.setLooping(true);

      expect(player.value.speed, 1.25);
      expect(player.value.volume, 1);
      expect(player.value.isLooping, isTrue);
      expect(platform.argumentsOf('setSpeed')['speed'], 1.25);
      expect(platform.argumentsOf('setVolume')['volume'], 1.0);
      expect(platform.argumentsOf('setLooping')['looping'], isTrue);
      await player.dispose();
    });
  });

  group('background playback and picture-in-picture', () {
    test('background playback can be switched on and off', () async {
      final player = NativePlayer();
      await player.setBackgroundPlayback(true);
      expect(player.value.backgroundPlayback, isTrue);
      expect(platform.argumentsOf('setBackgroundPlayback')['enabled'], isTrue);

      await player.setBackgroundPlayback(false);
      expect(player.value.backgroundPlayback, isFalse);
      expect(platform.argumentsOf('setBackgroundPlayback')['enabled'], isFalse);
      await player.dispose();
    });

    test('picture-in-picture can be switched on and off', () async {
      final player = NativePlayer();
      await player.setPictureInPicture(true);
      expect(player.value.pictureInPicture, isTrue);
      expect(platform.argumentsOf('setPictureInPicture'), {
        'id': 1,
        'enabled': true,
        'autoEnter': true,
      });

      await player.setPictureInPicture(true, autoEnter: false);
      expect(player.value.autoEnterPictureInPicture, isFalse);

      // Leaving `autoEnter` out keeps the last choice.
      await player.setPictureInPicture(false);
      expect(player.value.pictureInPicture, isFalse);
      expect(platform.argumentsOf('setPictureInPicture'), {
        'id': 1,
        'enabled': false,
        'autoEnter': false,
      });
      await player.dispose();
    });

    test('entering reports whether the system accepted', () async {
      final player = NativePlayer(pictureInPicture: true);
      expect(await player.enterPictureInPicture(), isTrue);

      platform.acceptsPictureInPicture = false;
      expect(await player.enterPictureInPicture(), isFalse);

      await player.exitPictureInPicture();
      expect(platform.methods.last, 'exitPictureInPicture');
      await player.dispose();
    });

    test('skip controls', () async {
      final player = NativePlayer();
      await player.setSkipControls(next: true);

      expect(platform.argumentsOf('setSkipControls'), {
        'id': 1,
        'next': true,
        'previous': false,
      });
      await player.dispose();
    });

    test('asks the platform whether picture-in-picture is supported', () async {
      expect(await NativePlayer.isPictureInPictureSupported(), isTrue);
    });
  });

  group('dispose', () {
    test('releases the native player and ignores later calls', () async {
      final player = NativePlayer();
      await player.open(media);
      await player.dispose();

      expect(player.isDisposed, isTrue);
      expect(platform.methods.last, 'dispose');
      final count = platform.calls.length;

      await player.play();
      await player.seek(const Duration(seconds: 1));
      await player.setBackgroundPlayback(true);
      expect(await player.enterPictureInPicture(), isFalse);
      await player.dispose();
      expect(platform.calls, hasLength(count));
    });

    test('a player disposed while being created is still released', () async {
      final player = NativePlayer();
      final disposing = player.dispose();
      await disposing;
      await pumpEventQueue();

      expect(platform.methods, ['init', 'create', 'dispose']);
      expect(player.playerId, isNull);
    });

    test('events after dispose are ignored', () async {
      final player = NativePlayer();
      final other = NativePlayer();
      await Future.wait([player.initialized, other.initialized]);
      await player.dispose();

      platform.sendState(1, playing: true);
      await pumpEventQueue();
      expect(player.value.isPlaying, isFalse);
      await other.dispose();
    });
  });

  group('value objects', () {
    test('NativeMedia compares by content', () {
      expect(
        const NativeMedia.network('https://e.com/a', headers: {'a': 'b'}),
        const NativeMedia.network('https://e.com/a', headers: {'a': 'b'}),
      );
      expect(
        const NativeMedia.network('https://e.com/a'),
        isNot(const NativeMedia.network('https://e.com/b')),
      );
      expect(
        const NativeMedia.file('/a.mp4'),
        isNot(const NativeMedia.asset('/a.mp4')),
      );
      expect(const NativeMedia.asset('a.mp4', package: 'p').toMap(), {
        'kind': 'asset',
        'uri': 'a.mp4',
        'audioUrl': null,
        'headers': <String, String>{},
        'package': 'p',
        'metadata': null,
      });
      expect(const NativeMedia.file('/a.mp4').toMap()['kind'], 'file');
    });

    test('NativePlayerValue copyWith can clear size and error', () {
      const value = NativePlayerValue(
        size: Size(4, 3),
        error: NativePlayerError(code: 'c', message: 'm'),
      );
      expect(value.copyWith(), value);
      expect(value.copyWith().hashCode, value.hashCode);

      final cleared = value.copyWith(size: () => null, error: () => null);
      expect(cleared.size, isNull);
      expect(cleared.error, isNull);
      expect(
        value.copyWith(position: const Duration(seconds: 1)),
        isNot(value),
      );
    });

    test('NativePlayerValue derives its flags from the status', () {
      const idle = NativePlayerValue();
      expect(idle.hasMedia, isFalse);
      expect(idle.isCompleted, isFalse);
      expect(idle.hasError, isFalse);

      expect(
        const NativePlayerValue(status: NativePlayerStatus.ready).hasMedia,
        isTrue,
      );
      expect(
        const NativePlayerValue(status: NativePlayerStatus.completed)
            .isCompleted,
        isTrue,
      );
      expect(
        const NativePlayerValue(status: NativePlayerStatus.error).hasError,
        isTrue,
      );
      expect(
        const NativePlayerValue(size: Size(9, 16)).aspectRatio,
        closeTo(9 / 16, 0.0001),
      );
    });
  });
}
