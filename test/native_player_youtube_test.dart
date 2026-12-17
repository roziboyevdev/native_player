import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/native_player.dart';
import 'package:native_player/src/chunk_proxy.dart';
import 'package:native_player/src/youtube/youtube_resolver.dart';

import 'fake_platform.dart';
import 'fake_youtube.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakePlatform platform;
  late FakeYoutube youtube;

  const video = NativeMedia.youtube('https://youtu.be/aqz-KE-bpKQ');

  setUp(() {
    platform = FakePlatform();
    youtube = FakeYoutube();
    YoutubeResolver.instance = youtube.resolver();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    NativePlayer.youtubeRefusalPatience = const Duration(milliseconds: 40);
  });

  tearDown(() {
    NativePlayer.youtubeRefusalPatience = const Duration(milliseconds: 1200);
    NativePlayer.youtubeBetterAfter = const Duration(seconds: 12);
    debugDefaultTargetPlatformOverride = null;
    platform.dispose();
  });

  /// The media of the last `open` command.
  Map<Object?, Object?> opened() =>
      platform.argumentsOf('open')['media']! as Map<Object?, Object?>;

  int opens() => platform.methods.where((m) => m == 'open').length;

  /// Lets lookups and the commands that follow them finish.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  group('opening', () {
    test('the adaptive manifest is played as it is', () async {
      // Of a video whose files are in one piece each.
      youtube.answers['IOS'] = FakeYoutube.playable(indexed: false);
      final player = NativePlayer();
      await player.open(video);

      expect(platform.methods, ['init', 'create', 'open']);
      expect(platform.argumentsOf('open')['token'], 1);
      expect(platform.argumentsOf('open')['autoPlay'], isTrue);
      expect(opened()['kind'], 'network');
      expect(opened()['uri'], 'https://manifest.googlevideo.com/master.m3u8');
      expect(opened()['audioUrl'], isNull);
      expect(opened()['chunkSize'], isNull);
      // 1080p by default, by its long side.
      expect(opened()['maxResolution'], 1920);
      expect(player.media, video);
      expect(player.value.status, NativePlayerStatus.loading);
      await player.dispose();
    });

    test('the video is described by its own title and channel', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      await player.open(video);
      expect(opened()['metadata'], {
        'title': 'A video',
        'artist': 'A channel',
        'album': null,
        'artworkUrl': 'https://i.ytimg.com/large.jpg',
      });

      await player.open(
        const NativeMedia.youtube(
          'aqz-KE-bpKQ',
          metadata: NativeMediaMetadata(title: 'Mine'),
        ),
      );
      expect((opened()['metadata']! as Map)['title'], 'Mine');
      await player.dispose();
    });

    test('Android plays files cut into fragments as one adaptive stream, '
        'before the manifest', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      await player.open(
        const NativeMedia.youtube('aqz-KE-bpKQ', maxHeight: 720),
      );

      // A manifest made up on the spot: it starts sooner than YouTube's,
      // which names every fragment of every quality.
      expect(opened()['mimeType'], 'application/dash+xml');
      final manifest = Uri.parse(opened()['uri']! as String).data!;
      expect(manifest.mimeType, 'application/dash+xml');
      final text = manifest.contentAsString();
      expect(text, contains('mediaPresentationDuration="PT600S"'));
      // Every file up to the wanted height, and the sound.
      expect(text, isNot(contains('googlevideo.com/137<')));
      expect(text, contains('<BaseURL>https://files.googlevideo.com/136<'));
      expect(text, contains('<BaseURL>https://files.googlevideo.com/134<'));
      expect(text, contains('<BaseURL>https://files.googlevideo.com/140<'));
      expect(text, contains('codecs="avc1.4d401f" width="1280" height="720"'));
      expect(
        text,
        contains(
          '<SegmentBase indexRange="741-2248">'
          '<Initialization range="0-740"/></SegmentBase>',
        ),
      );
      expect(opened()['audioUrl'], isNull);
      // YouTube refuses large ranges: they are read in small ones.
      expect(opened()['chunkSize'], 1024 * 1024);
      expect(opened()['maxResolution'], 1280);
      await player.dispose();
    });

    test('Android reads files in one piece in small ranges itself', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false, indexed: false);
      final player = NativePlayer();
      await player.open(
        const NativeMedia.youtube('aqz-KE-bpKQ', maxHeight: 720),
      );

      expect(opened()['uri'], 'https://files.googlevideo.com/136');
      expect(opened()['audioUrl'], 'https://files.googlevideo.com/140');
      expect(opened()['mimeType'], isNull);
      expect(opened()['chunkSize'], 1024 * 1024);
      expect(opened()['maxResolution'], 1280);
      await player.dispose();
    });

    test('when the files fail, the manifest is played instead', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      await player.open(video);
      expect(opened()['mimeType'], 'application/dash+xml');
      platform.sendState(1, token: 1, playing: true, positionMs: 8000);
      await settle();
      platform.send(1, 'error', {'token': 1, 'code': 'http', 'message': '403'});
      await settle();
      await settle();

      expect(opens(), 2);
      expect(opened()['uri'], 'https://manifest.googlevideo.com/master.m3u8');
      expect(platform.argumentsOf('open')['startMs'], 8000);
      expect(player.value.hasError, isFalse);
      await player.dispose();
    });

    test('iOS plays files cut into fragments as one adaptive stream', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false);
      final player = NativePlayer();
      await player.open(video);

      // A playlist made up by the loopback proxy: picture and sound in one.
      final uri = Uri.parse(opened()['uri']! as String);
      expect(uri.scheme, 'http');
      expect(uri.host, '127.0.0.1');
      expect(uri.path, endsWith('.m3u8'));
      expect(opened()['audioUrl'], isNull);
      expect(opened()['chunkSize'], isNull);
      expect(opened()['maxResolution'], 1920);
      await player.dispose();
    });

    test('iOS reads other files through the loopback proxy', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false, indexed: false);
      final player = NativePlayer();
      await player.open(video);

      final uri = Uri.parse(opened()['uri']! as String);
      final audio = Uri.parse(opened()['audioUrl']! as String);
      expect(uri.scheme, 'http');
      expect(uri.host, '127.0.0.1');
      expect(uri.path, endsWith('.mp4'));
      expect(audio.host, '127.0.0.1');
      expect(audio.port, uri.port);
      expect(opened()['chunkSize'], isNull);
      await player.dispose();
    });

    test('a file with its own sound needs no second stream', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false, muxed: true);
      final player = NativePlayer();
      await player.open(
        const NativeMedia.youtube('aqz-KE-bpKQ', maxHeight: 360),
      );

      expect(opened()['uri'], 'https://files.googlevideo.com/18');
      expect(opened()['audioUrl'], isNull);
      await player.dispose();
    });

    test('what was asked during the lookup is not lost', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      await player.initialized;
      final opening = player.open(video, autoPlay: false);
      // The lookup is still on its way.
      await Future.wait([
        opening,
        player.play(),
        player.seek(const Duration(seconds: 30)),
      ]);

      expect(platform.argumentsOf('open')['autoPlay'], isTrue);
      expect(platform.argumentsOf('open')['startMs'], 30000);
      await player.dispose();
    });

    test('a newer media wins over a lookup that comes back late', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      await player.initialized;
      final first = player.open(video);
      final second = player.open(
        const NativeMedia.network('https://example.com/video.mp4'),
      );
      await Future.wait([first, second]);
      await settle();

      expect(opens(), 1);
      expect(opened()['uri'], 'https://example.com/video.mp4');
      await player.dispose();
    });
  });

  group('recovery', () {
    test('a refused file counts once the video stands still', () async {
      // AVPlayer does not fail on a refused part of an HLS stream: it waits
      // and asks again. But what it has read ahead still plays.
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileRestStatus = 403;
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(video);
      platform.sendState(1, token: 1, playing: true, positionMs: 40000);
      await settle();

      // Not a file of this video: nothing happens.
      ChunkProxyHost.instance.reportRefusal('https://elsewhere/file', 403);
      // The sound of this video, while the picture moves: nothing either.
      ChunkProxyHost.instance.reportRefusal(
        'https://files.googlevideo.com/140',
        403,
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(opens(), 1);

      // A moment of buffering for a reason of its own is no failure.
      platform.sendState(1, token: 1, buffering: true, positionMs: 41000);
      await settle();
      platform.sendState(1, token: 1, playing: true, positionMs: 41000);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(opens(), 1);

      // The end of what was read: the video stands still.
      youtube.answers['IOS'] = FakeYoutube.playable(indexed: false);
      platform.sendState(1, token: 1, buffering: true, positionMs: 52000);
      await Future<void>.delayed(const Duration(milliseconds: 120));

      // YouTube was asked again, and its manifest opened where the files
      // stopped.
      expect(errors, isEmpty);
      expect(opens(), 2);
      expect(opened()['uri'], 'https://manifest.googlevideo.com/master.m3u8');
      expect(platform.argumentsOf('open')['startMs'], 52000);
      await player.dispose();
    });

    test('where the refused part starts, it is taken care of', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      NativePlayer.youtubeRefusalPatience = const Duration(minutes: 1);
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileRestStatus = 403;
      final player = NativePlayer();
      await player.open(video);
      platform.sendState(1, token: 1, playing: true, positionMs: 2000);
      await settle();
      ChunkProxyHost.instance
        ..reportRefusal(
          'https://files.googlevideo.com/136',
          403,
          until: const Duration(seconds: 62),
        )
        ..reportRefusal(
          'https://files.googlevideo.com/140',
          403,
          until: const Duration(seconds: 60),
        );
      await settle();
      platform.sendState(1, token: 1, playing: true, positionMs: 50000);
      await settle();
      expect(opens(), 1);

      // No waiting for the player to run into it.
      youtube.answers['IOS'] = FakeYoutube.playable(indexed: false);
      platform.sendState(1, token: 1, playing: true, positionMs: 59700);
      await settle();
      await settle();
      expect(opens(), 2);
      expect(opened()['uri'], 'https://manifest.googlevideo.com/master.m3u8');
      expect(platform.argumentsOf('open')['startMs'], 59700);
      expect(player.value.hasError, isFalse);
      await player.dispose();
    });

    test('a video of which only the beginning is handed out fails there, '
        'as blocked', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileRestStatus = 403;
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(video);
      platform.sendState(1, token: 1, playing: true, positionMs: 2000);
      await settle();
      ChunkProxyHost.instance.reportRefusal(
        'https://files.googlevideo.com/140',
        403,
        until: const Duration(seconds: 60),
      );
      await settle();
      expect(errors, isEmpty);

      platform.sendState(1, token: 1, playing: true, positionMs: 59800);
      await settle();
      await settle();

      // YouTube was asked once more, and had nothing better.
      expect(opens(), 1);
      expect(platform.methods.last, 'stop');
      expect(errors.single.code, NativePlayerError.youtubeBlocked);
      // Where it stopped is kept, for whatever plays the rest.
      expect(player.value.position, const Duration(milliseconds: 59800));
      await player.dispose();
    });

    test('the rest is asked for while the beginning plays', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      NativePlayer.youtubeBetterAfter = const Duration(milliseconds: 30);
      youtube
        ..answers['IOS'] = [
          FakeYoutube.playable(hls: false),
          FakeYoutube.playable(hls: false),
          FakeYoutube.playable(indexed: false),
        ]
        ..fileRestStatus = 403;
      final player = NativePlayer();
      await player.open(video);
      platform.sendState(1, token: 1, playing: true, positionMs: 2000);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(youtube.requests.where((r) => r == 'IOS'), hasLength(4));
      // Nothing changes for the video that plays.
      expect(opens(), 1);

      // At the end of the beginning the answer is there already.
      youtube.requests.clear();
      ChunkProxyHost.instance.reportRefusal(
        'https://files.googlevideo.com/140',
        403,
        until: const Duration(seconds: 60),
      );
      platform.sendState(1, token: 1, playing: true, positionMs: 59900);
      await settle();
      await settle();
      expect(youtube.lookups, isEmpty);
      expect(opens(), 2);
      expect(opened()['uri'], 'https://manifest.googlevideo.com/master.m3u8');
      await player.dispose();
    });

    test('Android fails at the end of the beginning by itself', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileRestStatus = 403;
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(video);
      platform.sendState(1, token: 1, playing: true, positionMs: 58000);
      await settle();
      platform.send(1, 'error', {'token': 1, 'code': 'http', 'message': '403'});
      await settle();
      await settle();

      expect(opens(), 1);
      expect(errors.single.code, NativePlayerError.youtubeBlocked);
      await player.dispose();
    });

    test('streams of which nothing can be read are replaced at once', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(indexed: false)
        ..fileStatus = 403
        ..fileRestStatus = 403;
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(video);
      expect(opens(), 1);
      // Found out behind the back of the platform, which has not failed
      // yet; the next answer is a good one.
      youtube
        ..fileStatus = 206
        ..fileRestStatus = 206;
      await settle();
      await settle();
      await settle();

      expect(youtube.lookups, ['IOS', 'IOS', 'IOS', 'IOS']);
      expect(opens(), 2);
      expect(platform.argumentsOf('open')['token'], 2);
      expect(opened()['uri'], 'https://manifest.googlevideo.com/master.m3u8');
      expect(errors, isEmpty);
      await player.dispose();
    });

    test('when the manifest fails, the file is played instead', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(indexed: false);
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(video);
      platform.sendState(1, token: 1, playing: true, positionMs: 12000);
      await settle();
      expect(player.value.status, NativePlayerStatus.ready);

      // The platform gives up on the manifest half-way.
      platform
        ..send(1, 'error', {'token': 1, 'code': 'http', 'message': '403'})
        ..sendState(
          1,
          token: 1,
          status: 'error',
          positionMs: 12000,
          errorCode: 'http',
          errorMessage: '403',
        );
      await settle();
      await settle();

      // Nobody was told: the file is opened where the manifest stopped.
      expect(errors, isEmpty);
      expect(player.value.hasError, isFalse);
      expect(player.value.status, NativePlayerStatus.loading);
      expect(player.value.isPlaying, isTrue);
      expect(opens(), 2);
      expect(platform.argumentsOf('open')['token'], 2);
      expect(platform.argumentsOf('open')['startMs'], 12000);
      expect(platform.argumentsOf('open')['autoPlay'], isTrue);
      expect(opened()['uri'], 'https://files.googlevideo.com/137');
      expect(opened()['chunkSize'], isNotNull);
      // The same answer of YouTube: it was not asked again.
      expect(youtube.lookups, ['IOS', 'IOS']);

      platform.sendState(1, token: 2, playing: true, positionMs: 12500);
      await settle();
      expect(player.value.status, NativePlayerStatus.ready);
      expect(player.value.position, const Duration(milliseconds: 12500));
      await player.dispose();
    });

    test('a paused video is recovered paused', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      await player.open(video, autoPlay: false);
      platform
        ..sendState(1, token: 1)
        ..send(1, 'error', {'token': 1, 'code': 'http', 'message': '403'});
      await settle();
      await settle();

      expect(opens(), 2);
      expect(platform.argumentsOf('open')['autoPlay'], isFalse);
      expect(player.value.isPlaying, isFalse);
      await player.dispose();
    });

    test('when the file fails too, YouTube is asked again', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable()
        ..answers['ANDROID_VR'] = FakeYoutube.playable(hls: false, muxed: true);
      final player = NativePlayer();
      await player.open(video);
      platform.send(1, 'error', {'token': 1, 'code': 'http', 'message': '403'});
      await settle();
      await settle();
      platform.send(1, 'error', {'token': 2, 'code': 'http', 'message': '403'});
      await settle();
      await settle();

      // Another client first: the one whose streams failed is distrusted.
      expect(youtube.lookups, ['IOS', 'IOS', 'ANDROID', 'ANDROID_VR']);
      expect(opens(), 3);
      expect(platform.argumentsOf('open')['token'], 3);
      expect(opened()['chunkSize'], isNotNull);
      expect(player.value.hasError, isFalse);
      await player.dispose();
    });

    test('a failure that is reported twice is recovered once', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      await player.open(video);
      // In its state first, then as an event.
      platform
        ..sendState(1, token: 1, status: 'error', errorCode: 'http')
        ..send(1, 'error', {'token': 1, 'code': 'http', 'message': '403'});
      await settle();
      await settle();

      expect(opens(), 2);
      expect(player.value.hasError, isFalse);
      await player.dispose();
    });

    test('when nothing plays, the failure is reported as YouTube\'s', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(video);

      // Manifest, file, manifest again, file again.
      for (var token = 1; token <= 4; token++) {
        platform.send(1, 'error', {
          'token': token,
          'code': 'http',
          'message': '403',
        });
        await settle();
        await settle();
        expect(errors, token < 4 ? isEmpty : hasLength(1));
      }
      platform.sendState(
        1,
        token: 4,
        status: 'error',
        errorCode: 'http',
        errorMessage: '403',
      );
      await settle();

      expect(opens(), 4);
      expect(errors.single.code, NativePlayerError.youtubeBlocked);
      expect(errors.single.isYoutube, isTrue);
      expect(errors.single.message, contains('403'));
      expect(player.value.hasError, isTrue);
      expect(player.value.error!.code, NativePlayerError.youtubeBlocked);

      // A press on "try again" starts over with a fresh answer.
      youtube.requests.clear();
      await player.retry();
      expect(youtube.lookups, isNotEmpty);
      expect(opens(), 5);
      expect(player.value.status, NativePlayerStatus.loading);
      await player.dispose();
    });

    test('play after a failure looks the video up again', () async {
      final player = NativePlayer();
      await player.open(video);
      await settle();
      expect(player.value.hasError, isTrue);

      youtube.answers['IOS'] = FakeYoutube.playable();
      YoutubeResolver.instance = youtube.resolver();
      await player.play();

      expect(opens(), 1);
      expect(player.value.status, NativePlayerStatus.loading);
      await player.dispose();
    });

    test('other media fail as they always did', () async {
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(
        const NativeMedia.network('https://example.com/video.mp4'),
      );
      platform
        ..send(1, 'error', {'token': 1, 'code': 'http', 'message': '404'})
        ..sendState(
          1,
          token: 1,
          status: 'error',
          errorCode: 'http',
          errorMessage: '404',
        );
      await settle();

      expect(opens(), 1);
      expect(errors.single.code, 'http');
      expect(errors.single.isYoutube, isFalse);
      expect(player.value.error!.code, 'http');
      await player.dispose();
    });
  });

  group('refusals', () {
    Future<(NativePlayer, List<NativePlayerError>)> open(
      NativeMedia media,
    ) async {
      final player = NativePlayer();
      final errors = <NativePlayerError>[];
      player.events.listen((event) {
        if (event is NativePlayerErrorEvent) errors.add(event.error);
      });
      await player.open(media);
      await settle();
      return (player, errors);
    }

    test('a video YouTube will not hand out fails as blocked', () async {
      final (player, errors) = await open(video);

      expect(errors.single.code, NativePlayerError.youtubeBlocked);
      expect(player.value.status, NativePlayerStatus.error);
      expect(player.value.isPlaying, isFalse);
      expect(player.value.isBuffering, isFalse);
      // Nothing was handed to the platform; what it played before is
      // unloaded.
      expect(opens(), 0);
      expect(platform.methods.last, 'stop');

      // The platform reports a player with nothing open: still a failure.
      platform.sendState(1, token: 1, status: 'idle');
      await settle();
      expect(player.value.hasError, isTrue);
      expect(player.value.error!.code, NativePlayerError.youtubeBlocked);
      await player.dispose();
    });

    test('a video that does not exist fails as unavailable', () async {
      for (final client in ['IOS', 'ANDROID_VR', 'ANDROID']) {
        youtube.answers[client] = FakeYoutube.refused(
          'This video is unavailable',
          status: 'ERROR',
        );
      }
      final (player, errors) = await open(video);

      expect(errors.single.code, NativePlayerError.youtubeUnavailable);
      expect(errors.single.message, contains('This video is unavailable'));
      await player.dispose();
    });

    test('something that is no YouTube video fails without a lookup', () async {
      final (player, errors) = await open(
        const NativeMedia.youtube('https://vimeo.com/123'),
      );

      expect(errors.single.code, NativePlayerError.youtubeUnavailable);
      expect(youtube.lookups, isEmpty);
      await player.dispose();
    });

    test('the next media clears the failure', () async {
      final (player, _) = await open(video);
      await player.open(
        const NativeMedia.network('https://example.com/video.mp4'),
      );
      platform.sendState(1, token: 2, playing: true);
      await settle();

      expect(player.value.hasError, isFalse);
      expect(player.value.status, NativePlayerStatus.ready);
      await player.dispose();
    });
  });

  test('a video can be looked up ahead of time', () async {
    youtube.answers['IOS'] = FakeYoutube.playable();
    expect(
      await NativeYoutube.prefetch('https://youtu.be/aqz-KE-bpKQ'),
      isTrue,
    );
    expect(await NativeYoutube.prefetch('not a video'), isFalse);
    expect(NativeYoutube.isAvailable, isTrue);

    final player = NativePlayer();
    await player.open(video);
    // Known already: YouTube was not asked again.
    expect(youtube.lookups, ['IOS', 'IOS']);
    await player.dispose();
  });

  test('YouTube is connected to ahead of the first video', () async {
    await NativeYoutube.warmUp();
    // As many connections as a lookup uses at once.
    expect(youtube.requests, ['hello', 'hello']);

    // A dead network is the first video's to report.
    youtube.onLookup = () => throw const SocketException('offline');
    await NativeYoutube.warmUp();
  });
}
