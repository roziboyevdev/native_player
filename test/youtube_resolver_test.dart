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
      expect(youtube.lookups, ['IOS', 'IOS']);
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

    test('the manifest is asked for twice at once: one may be lucky', () async {
      youtube.answers['IOS'] = [
        FakeYoutube.playable(hls: false),
        FakeYoutube.playable(),
      ];
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.hlsUrl, isNotNull);
      expect(streams.isLimited, isFalse);
      expect(youtube.lookups, ['IOS', 'IOS']);
    });

    test('the streams are asked for as for a video played in place', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      await youtube.resolver().lookup('aqz-KE-bpKQ');
      // Without it YouTube hands out only the first minute of a video.
      expect(youtube.params, ['2AMB', '2AMB']);
    });

    test('streams of which nothing can be read are forgotten', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable()
        ..fileStatus = HttpStatus.forbidden
        ..fileRestStatus = HttpStatus.forbidden;
      final resolver = youtube.resolver();
      final dead = <YoutubeStreams>[];
      resolver.dead.listen(dead.add);
      final streams = (await resolver.lookup('aqz-KE-bpKQ')).streams!;
      await pumpEventQueue();
      expect(dead.single, same(streams));

      // A bad answer of a good client: it is asked again, first.
      youtube
        ..requests.clear()
        ..fileStatus = HttpStatus.partialContent
        ..fileRestStatus = HttpStatus.partialContent;
      final next = (await resolver.lookup('aqz-KE-bpKQ')).streams!;
      expect(next, isNot(same(streams)));
      expect(youtube.lookups, ['IOS', 'IOS']);
      await pumpEventQueue();
      expect(dead, hasLength(1));
    });

    test('a connection that fails says nothing about the streams', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final resolver = youtube.resolver();
      final dead = <YoutubeStreams>[];
      resolver.dead.listen(dead.add);
      youtube.fileStatus = -1;
      final streams = (await resolver.lookup('aqz-KE-bpKQ')).streams!;
      await pumpEventQueue();

      expect(dead, isEmpty);
      expect((await resolver.lookup('aqz-KE-bpKQ')).streams, same(streams));
    });

    test('files without the manifest are handed over at once', () async {
      // Of such files, as good as always only the beginning is handed out.
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileRestStatus = HttpStatus.forbidden;
      var now = DateTime(2026);
      final resolver = youtube.resolver(now: () => now);
      final streams = (await resolver.lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.isLimited, isTrue);
      expect(streams.routes, [YoutubeRoute.progressive]);
      // No other client was asked: they are handed the same. The files are
      // read only to find out, behind the back of the video.
      expect(youtube.requests, ['IOS', 'IOS', 'file', 'file']);
      await pumpEventQueue();

      // Kept for what was looked up ahead of time to be opened...
      youtube.requests.clear();
      now = now.add(const Duration(minutes: 1));
      expect((await resolver.lookup('aqz-KE-bpKQ')).streams, same(streams));
      expect(youtube.lookups, isEmpty);

      // ...and not for long: the next answer may be of the other kind.
      now = now.add(const Duration(minutes: 2));
      youtube.answers['IOS'] = FakeYoutube.playable();
      final next = (await resolver.lookup('aqz-KE-bpKQ')).streams!;
      expect(next.isLimited, isFalse);
      expect(next.hlsUrl, isNotNull);
    });

    test('a better answer than the beginning is asked for on demand', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..fileRestStatus = HttpStatus.forbidden;
      final resolver = youtube.resolver();
      final limited = (await resolver.lookup('aqz-KE-bpKQ')).streams!;
      expect(limited.isLimited, isTrue);
      await pumpEventQueue();

      youtube
        ..requests.clear()
        ..answers['IOS'] = FakeYoutube.playable();
      final better = await resolver.lookup('aqz-KE-bpKQ', better: true);
      expect(better.streams!.hlsUrl, isNotNull);
      expect(youtube.lookups, ['IOS', 'IOS']);

      // Good streams are good enough.
      youtube.requests.clear();
      final again = await resolver.lookup('aqz-KE-bpKQ', better: true);
      expect(again.streams, same(better.streams));
      expect(youtube.lookups, isEmpty);
    });

    test('files that turn out to be whole are remembered as such', () async {
      youtube.answers['IOS'] = FakeYoutube.playable(hls: false);
      final resolver = youtube.resolver();
      expect((await resolver.lookup('aqz-KE-bpKQ')).streams!.isLimited, isTrue);
      await pumpEventQueue();

      youtube.requests.clear();
      final streams = (await resolver.lookup('aqz-KE-bpKQ')).streams!;
      expect(streams.isLimited, isFalse);
      expect(streams.duration, const Duration(minutes: 10));
      expect(youtube.lookups, isEmpty);
    });

    test('the files of a short video are whole in any case', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false, seconds: 30)
        ..fileRestStatus = HttpStatus.forbidden;
      final streams = (await youtube.resolver().lookup('aqz-KE-bpKQ')).streams!;

      expect(streams.isLimited, isFalse);
      expect(youtube.lookups, ['IOS', 'IOS']);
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
      expect(youtube.lookups, ['IOS', 'IOS', 'ANDROID', 'ANDROID_VR']);
      await pumpEventQueue();

      // The one that answered is asked first from now on.
      youtube.requests.clear();
      await resolver.lookup('dQw4w9WgXcQ');
      expect(youtube.lookups, ['ANDROID_VR']);
    });

    test('one whose files cannot be read at all is asked last', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..answers['ANDROID_VR'] = FakeYoutube.playable(hls: false)
        ..fileStatus = HttpStatus.forbidden
        ..fileRestStatus = HttpStatus.forbidden;
      final resolver = youtube.resolver();
      expect((await resolver.lookup('aqz-KE-bpKQ')).streams!.client, 'IOS');
      await pumpEventQueue();

      // Found out behind the back of the video: forgotten, and distrusted.
      final next = await resolver.lookup('aqz-KE-bpKQ');
      expect(next.streams!.client, 'ANDROID_VR');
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
      expect(youtube.lookups, ['IOS', 'IOS', 'ANDROID', 'ANDROID_VR']);
    });

    test('a dead network is asked once more, and no other client', () async {
      youtube.onLookup = () => throw const SocketException('offline');
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');

      expect(lookup.failure, YoutubeFailure.network);
      expect(youtube.lookups, ['IOS', 'IOS', 'IOS']);
    });

    test('a connection that has just come up is given a second try', () async {
      var dead = 2;
      youtube
        ..answers['IOS'] = FakeYoutube.playable()
        ..onLookup = () {
          if (dead-- > 0) throw const SocketException('no route');
        };
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');

      expect(lookup.streams, isNotNull);
      expect(youtube.lookups, ['IOS', 'IOS', 'IOS']);
    });

    test('a connection that hangs is not waited for', () async {
      // Both requests hang; the one sent meanwhile is answered.
      youtube
        ..answers['IOS'] = FakeYoutube.playable()
        ..delays.addAll(const [Duration(seconds: 3), Duration(seconds: 3)]);
      final watch = Stopwatch()..start();
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');

      expect(lookup.streams, isNotNull);
      expect(youtube.lookups, ['IOS', 'IOS', 'IOS']);
      expect(watch.elapsedMilliseconds, lessThan(1000));
    });

    test('one slow answer does not hold the other up for long', () async {
      youtube
        ..answers['IOS'] = FakeYoutube.playable(hls: false)
        ..delays.addAll(const [Duration.zero, Duration(seconds: 3)]);
      final watch = Stopwatch()..start();
      final lookup = await youtube.resolver().lookup('aqz-KE-bpKQ');

      expect(lookup.streams, isNotNull);
      expect(watch.elapsedMilliseconds, lessThan(1000));
    });

    test('a dead network is forgiven sooner than a refusal', () async {
      var now = DateTime(2026, 12, 17, 12);
      youtube.onLookup = () => throw const SocketException('offline');
      final resolver = youtube.resolver(now: () => now);
      await resolver.lookup('aqz-KE-bpKQ');
      await resolver.lookup('dQw4w9WgXcQ');
      expect(resolver.available, isFalse);

      now = now.add(const Duration(seconds: 30));
      expect(resolver.available, isTrue);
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
        expect(youtube.lookups, isEmpty);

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
      expect(youtube.lookups, ['IOS', 'IOS']);

      // Half an hour before the signature runs out they are not good enough.
      now = now.add(const Duration(seconds: 21540 - 1700));
      await resolver.lookup('aqz-KE-bpKQ');
      expect(youtube.lookups, hasLength(4));
    });

    test('lookups that overlap share one request', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final resolver = youtube.resolver();

      final both = await Future.wait([
        resolver.lookup('aqz-KE-bpKQ'),
        resolver.lookup('aqz-KE-bpKQ'),
      ]);
      expect(both[0].streams, same(both[1].streams));
      expect(youtube.lookups, ['IOS', 'IOS']);
    });

    test('a forgotten video is looked up again', () async {
      youtube.answers['IOS'] = FakeYoutube.playable();
      final resolver = youtube.resolver();
      await resolver.lookup('aqz-KE-bpKQ');
      resolver.forget('aqz-KE-bpKQ');
      await resolver.lookup('aqz-KE-bpKQ');

      expect(youtube.lookups, hasLength(4));
    });
  });
}
