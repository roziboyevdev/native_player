import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/native_player.dart';
import 'package:native_player/src/youtube/youtube_streams.dart';

import 'fake_youtube.dart';

void main() {
  late FakeYoutube youtube;

  setUp(() => youtube = FakeYoutube());

  group('video ids', () {
    test('are read from every kind of link', () {
      const id = 'aqz-KE-bpKQ';
      for (final video in [
        id,
        ' $id ',
        'https://youtu.be/$id',
        'https://youtu.be/$id?t=3',
        'https://www.youtube.com/watch?v=$id',
        'https://m.youtube.com/watch?feature=share&v=$id',
        'https://music.youtube.com/watch?v=$id&list=abc',
        'https://youtube.com/shorts/$id',
        'https://www.youtube.com/shorts/$id?feature=share',
        'https://www.youtube.com/embed/$id',
        'https://www.youtube-nocookie.com/embed/$id',
        'https://www.youtube.com/live/$id',
        'youtube.com/watch?v=$id',
        'youtu.be/$id',
      ]) {
        expect(NativeYoutube.videoId(video), id, reason: video);
      }
    });

    test('are not made up', () {
      for (final video in [
        '',
        'not a video',
        'https://vimeo.com/123456789',
        'https://www.youtube.com/',
        'https://www.youtube.com/@channel',
        'https://www.youtube.com/watch?v=short',
        'https://example.com/watch?v=aqz-KE-bpKQ',
        'https://notyoutube.com/watch?v=aqz-KE-bpKQ',
      ]) {
        expect(NativeYoutube.videoId(video), isNull, reason: video);
      }
    });
  });

  group('streams', () {
    test('the adaptive manifest and the files are both kept', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');
      final streams = lookup.streams!;

      expect(lookup.failure, isNull);
      expect(streams.client, 'IOS');
      expect(streams.hlsUrl, 'https://manifest.googlevideo.com/master.m3u8');
      expect(streams.routes, [YoutubeRoute.hls, YoutubeRoute.progressive]);
      expect(streams.title, 'A video');
      expect(streams.author, 'A channel');
      expect(streams.artworkUrl, 'https://i.ytimg.com/large.jpg');
      expect(streams.isLive, isFalse);
      // Asked twice at once; with the manifest, no file needs checking.
      expect(youtube.requests, ['IOS', 'IOS']);
    });

    test('files are H.264, one per height, without ciphered ones', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false);
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.hlsUrl, isNull);
      expect(streams.routes, [YoutubeRoute.progressive]);
      expect([for (final q in streams.qualities) q.height], [1080, 720, 360]);
      expect(streams.qualities.every((q) => !q.hasAudio), isTrue);
      // 30 frames a second before 60.
      expect(streams.qualities[1].url, endsWith('/136'));
      // The original AAC track at its best bitrate.
      expect(streams.audioUrl, endsWith('/140'));
    });

    test('a file with its own sound replaces the silent one', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false, muxed: true);
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      final low = streams.qualities.singleWhere((q) => q.height == 360);
      expect(low.hasAudio, isTrue);
      expect(low.url, endsWith('/18'));
      expect(streams.audioUrl, isNotNull);
    });

    test('the best file not above the wanted height is picked', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false);
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.pick(2160)!.height, 1080);
      expect(streams.pick(1080)!.height, 1080);
      expect(streams.pick(720)!.height, 720);
      expect(streams.pick(480)!.height, 360);
      // Nothing that small: the smallest there is.
      expect(streams.pick(144)!.height, 360);
    });

    test('the manifest is asked for again until it is offered', () async {
      // Without it only the beginning of the files is handed out.
      youtube
        ..answers['IOS'] = [
          FakeYoutube.playable(hls: false),
          FakeYoutube.playable(hls: false),
          FakeYoutube.playable(hls: false),
          FakeYoutube.playable(),
        ]
        ..fileRestStatus = HttpStatus.forbidden;
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.hlsUrl, isNotNull);
      expect(streams.isLimited, isFalse);
      expect(youtube.requests, ['IOS', 'IOS', 'file', 'file', 'IOS', 'IOS']);
    });

    test('files that are handed out whole need no manifest', () async {
      // A short video, for one.
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false);
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.isLimited, isFalse);
      expect(youtube.requests, ['IOS', 'IOS', 'file']);
    });

    test('files handed out only in part are the last resort', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileRestStatus = HttpStatus.forbidden;
      final resolver = youtube.resolver();
      final streams = (await resolver.lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.isLimited, isTrue);
      expect(streams.routes, [YoutubeRoute.progressive]);
      // Every round was tried, and the other clients, before settling.
      expect(youtube.requests.where((r) => r == 'IOS'), hasLength(6));
      expect(youtube.requests, containsAll(['ANDROID_VR', 'ANDROID']));

      // They are not kept: the next lookup may be luckier.
      youtube
        ..requests.clear()
        ..answers['IOS'] = FakeYoutube.playable();
      final next = (await resolver.lookup('aqz-KE-bpKQ')).streams!;
      expect(next.isLimited, isFalse);
      expect(next.hlsUrl, isNotNull);
    });

    test('files cut into fragments say where their list is', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      final best = streams.qualities.first;
      expect(best.index!.initEnd, 740);
      expect(best.index!.start, 741);
      expect(best.index!.end, 2248);
      expect(best.codecs, 'avc1.640028');
      expect((best.width, best.frameHeight, best.frameRate), (1920, 1080, 30));
      expect(streams.audioIndex!.end, 2248);
      expect(streams.audioCodecs, 'mp4a.40.2');
      expect(streams.audioBitrate, 128000);

      // What can be played as one adaptive stream.
      expect(streams.adaptive(720).map((q) => q.height), [720, 360]);
      expect(streams.adaptive(144).map((q) => q.height), [360]);
    });

    test('files in one piece cannot be played adaptively', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(indexed: false);
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.qualities.first.index, isNull);
      expect(streams.adaptive(1080), isEmpty);
    });

    test('a live broadcast has only its manifest', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(live: true);
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.isLive, isTrue);
      expect(streams.routes, [YoutubeRoute.hls]);
    });
  });

  group('clients', () {
    test('the next one is asked when one is taken for a bot', () async {
      youtube.answers['ANDROID_VR'] = FakeYoutube.playable(hls: false);
      final resolver = youtube.resolver();
      final lookup = await resolver.lookup('aqz-KE-bpKQ');

      expect(lookup.streams!.client, 'ANDROID_VR');
      // Its files were checked before they were handed out.
      expect(youtube.requests, ['IOS', 'IOS', 'ANDROID_VR', 'file']);

      // The one that answered is asked first from now on.
      youtube.requests.clear();
      await resolver.lookup('dQw4w9WgXcQ');
      expect(youtube.requests, ['ANDROID_VR', 'file']);
    });

    test('one whose files are refused does not count', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileStatus = HttpStatus.forbidden
        ..fileRestStatus = HttpStatus.forbidden;
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');

      expect(lookup.streams, isNull);
      expect(lookup.failure, YoutubeFailure.blocked);
      // Not a matter of luck: it was not asked again.
      expect(youtube.requests.where((r) => r == 'IOS'), hasLength(2));
    });

    test('one that is distrusted is asked last', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable()
        ..answers['ANDROID_VR'] = FakeYoutube.playable(hls: false);
      final resolver = youtube.resolver();
      expect((await resolver.lookup('aqz-KE-bpKQ')).streams!.client, 'IOS');

      resolver.forget('aqz-KE-bpKQ', distrust: true);
      final again = await resolver.lookup('aqz-KE-bpKQ');
      expect(again.streams!.client, 'ANDROID_VR');
    });
  });

  group('failures', () {
    test('a video that does not exist is unavailable', () async {
      for (final client in ['IOS', 'ANDROID_VR', 'ANDROID']) {
        youtube.answers[client] = FakeYoutube.refused(
          'This video is unavailable',
          status: 'ERROR',
        );
      }
      final resolver = youtube.resolver();
      final lookup = await resolver.lookup('aqz-KE-bpKQ');

      expect(lookup.failure, YoutubeFailure.unavailable);
      expect(lookup.reason, contains('This video is unavailable'));
      // That says nothing about YouTube refusing this device.
      await resolver.lookup('dQw4w9WgXcQ');
      await resolver.lookup('jNQXAC9IVRw');
      expect(resolver.available, isTrue);
    });

    test('a refusal of every client is a block', () async {
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');

      expect(lookup.failure, YoutubeFailure.blocked);
      expect(youtube.requests, ['IOS', 'IOS', 'ANDROID_VR', 'ANDROID']);
    });

    test('a dead network is not asked three times', () async {
      youtube.onLookup = () => throw const SocketException('offline');
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');

      expect(lookup.failure, YoutubeFailure.network);
      expect(youtube.requests, ['IOS', 'IOS']);
    });

    test(
      'after two blocked videos, lookups answer at once for a while',
      () async {
        var now = DateTime(2026, 12, 17, 12);
        final resolver = youtube.resolver(now: () => now);
        await resolver.lookup('aqz-KE-bpKQ');
        expect(resolver.available, isTrue);
        await resolver.lookup('dQw4w9WgXcQ');
        expect(resolver.available, isFalse);

        youtube.requests.clear();
        final refused = await resolver.lookup('jNQXAC9IVRw');
        expect(refused.failure, YoutubeFailure.blocked);
        expect(youtube.requests, isEmpty);

        // Later YouTube is asked again, and an answer ends the block.
        now = now.add(const Duration(minutes: 3));
        youtube.answers['IOS'] = FakeYoutube.playable();
        expect(resolver.available, isTrue);
        expect((await resolver.lookup('jNQXAC9IVRw')).streams, isNotNull);
      },
    );
  });

  group('memory', () {
    test('a video is looked up once while its URLs are good', () async {
      var now = DateTime(2026, 12, 17, 12);
      youtube.answers['IOS'] = FakeYoutube.playable(expiresInSeconds: 21540);
      final resolver = youtube.resolver(now: () => now);

      final first = await resolver.lookup('aqz-KE-bpKQ');
      final second = await resolver.lookup('aqz-KE-bpKQ');
      expect(second.streams, same(first.streams));
      expect(youtube.requests, ['IOS', 'IOS']);

      // Half an hour before the signature runs out they are not good enough.
      now = now.add(const Duration(seconds: 21540 - 1700));
      await resolver.lookup('aqz-KE-bpKQ');
      expect(youtube.requests, hasLength(4));
    });

    test('lookups that overlap share one request', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final resolver = youtube.resolver();

      final both = await Future.wait([
        resolver.lookup('aqz-KE-bpKQ'),
        resolver.lookup('aqz-KE-bpKQ'),
      ]);
      expect(both[0].streams, same(both[1].streams));
      expect(youtube.requests, ['IOS', 'IOS']);
    });

    test('a forgotten video is looked up again', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final resolver = youtube.resolver();
      await resolver.lookup('aqz-KE-bpKQ');
      resolver.forget('aqz-KE-bpKQ');
      await resolver.lookup('aqz-KE-bpKQ');

      expect(youtube.requests, hasLength(4));
    });
  });
}
