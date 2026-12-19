import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/native_player.dart';
import 'package:native_player/src/subtitles.dart';
import 'package:native_player/src/youtube/youtube_chapters.dart';
import 'package:native_player/src/youtube/youtube_resolver.dart';

import 'fake_platform.dart';
import 'fake_youtube.dart';

const _vtt = '''
WEBVTT
Kind: captions

00:00:01.000 --> 00:00:04.000 align:start
<c.yellow>Hello</c> &amp; <b>welcome</b>

2
00:00:05.500 --> 00:00:08.000
Second line
goes on
''';

const _chapters = [
  NativePlayerChapter(start: Duration.zero, title: 'Intro'),
  NativePlayerChapter(start: Duration(seconds: 20), title: 'Middle'),
  NativePlayerChapter(start: Duration(seconds: 40), title: 'End'),
];

void main() {
  late FakePlatform platform;

  /// What the stream of the opened media is said to offer.
  Future<void> tracks(
    WidgetTester tester, {
    List<int> heights = const [360, 1080, 720],
    String? quality,
    List<Map<String, Object?>> subtitles = const [],
    String? subtitle,
  }) async {
    platform.send(1, 'tracks', {
      'token': 1,
      'qualities': [
        for (final height in heights)
          {
            'id': '$height',
            'height': height,
            'width': height * 16 ~/ 9,
            'bitrate': height * 1000,
            'frameRate': 30.0,
          },
      ],
      'quality': quality,
      'subtitles': subtitles,
      'subtitle': subtitle,
    });
    await tester.pump();
    await tester.pump();
  }

  Future<void> state(
    WidgetTester tester, {
    int positionMs = 0,
    int durationMs = 60000,
    bool playing = false,
  }) async {
    platform.sendState(
      1,
      token: 1,
      positionMs: positionMs,
      durationMs: durationMs,
      playing: playing,
    );
    await tester.pump();
    await tester.pump();
  }

  Future<NativePlayer> open(
    WidgetTester tester,
    NativeMedia media, {
    Widget Function(NativePlayer player)? over,
  }) async {
    platform = FakePlatform();
    addTearDown(platform.dispose);
    final player = NativePlayer();
    await player.initialized;
    await player.open(media);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 180,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NativePlayerView(player: player),
                  (over ?? (p) => NativePlayerControls(player: p))(player),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return player;
  }

  const plain = NativeMedia.network('https://example.com/video.m3u8');

  group('chapters', () {
    test('are read from the description of a YouTube video', () {
      final chapters = youtubeChapters('''
A course about things.

⭐️ Contents ⭐
⌨️ (0:00) Introduction
⌨️ (1:45) Installing Python & PyCharm
10:23 - Drawing a Shape
Lists 1:03:10
See you at 0:30 tomorrow
''');
      expect(chapters.map((c) => c.title), [
        'Introduction',
        'Installing Python & PyCharm',
        'Drawing a Shape',
        'Lists',
      ]);
      expect(chapters.map((c) => c.start), const [
        Duration.zero,
        Duration(minutes: 1, seconds: 45),
        Duration(minutes: 10, seconds: 23),
        Duration(hours: 1, minutes: 3, seconds: 10),
      ]);
    });

    test('need a list that starts at the beginning', () {
      expect(youtubeChapters('1:00 One\n2:00 Two\n3:00 Three'), isEmpty);
      expect(youtubeChapters('0:00 One\n2:00 Two'), isEmpty);
      expect(youtubeChapters('Nothing here, see 12:30.'), isEmpty);
      // Past the end of the video.
      expect(
        youtubeChapters(
          '0:00 One\n1:00 Two\n2:00 Three\n9:00 Four',
          duration: const Duration(minutes: 5),
        ).length,
        3,
      );
    });

    testWidgets('of the media are told, named and listed', (tester) async {
      final player = await open(
        tester,
        const NativeMedia.network(
          'https://example.com/video.mp4',
          chapters: _chapters,
        ),
      );
      await state(tester, positionMs: 25000);

      expect(player.value.chapters, _chapters);
      expect(player.value.chapter?.title, 'Middle');
      expect(find.text('Middle'), findsOneWidget);

      await tester.tap(find.text('Middle'));
      await tester.pumpAndSettle();
      expect(find.text('Chapters'), findsOneWidget);
      expect(find.text('0:40'), findsOneWidget);
      await tester.tap(find.text('End'));
      await tester.pumpAndSettle();

      expect(platform.argumentsOf('seek')['positionMs'], 40000);
      expect(find.text('Chapters'), findsNothing);

      await player.stop();
      expect(player.value.chapters, isEmpty);
      await player.dispose();
    });

    testWidgets('are listed where the app wants them', (tester) async {
      var asked = 0;
      final player = await open(
        tester,
        const NativeMedia.network(
          'https://example.com/video.mp4',
          chapters: _chapters,
        ),
        over: (player) =>
            NativePlayerControls(player: player, onChapters: () => asked++),
      );
      await state(tester);

      await tester.tap(find.text('Intro'));
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(find.text('Chapters'), findsNothing);
      await player.dispose();
    });
  });

  group('subtitle files', () {
    test('WebVTT, SubRip and the XML of YouTube are read', () {
      final vtt = parseSubtitles(_vtt);
      expect(vtt.length, 2);
      expect(vtt.first.text, 'Hello & welcome');
      expect(vtt.first.start, const Duration(seconds: 1));
      expect(vtt.last.text, 'Second line\ngoes on');

      final srt = parseSubtitles(
        '1\r\n00:00:02,500 --> 00:00:03,000\r\n{\\an8}<i>Hi</i>\r\n\r\n'
        '2\r\n01:00:00,000 --> 01:00:01,000\r\nLate\r\n',
      );
      expect(srt.map((c) => c.text), ['Hi', 'Late']);
      expect(srt.first.start, const Duration(milliseconds: 2500));
      expect(srt.last.start, const Duration(hours: 1));

      final xml = parseSubtitles(
        '<?xml version="1.0"?><transcript>'
        '<text start="1.5" dur="2">it&amp;#39;s here</text>'
        '<text start="4" dur="1">next</text></transcript>',
      );
      expect(xml.map((c) => c.text), ["it's here", 'next']);
      expect(xml.first.end, const Duration(milliseconds: 3500));

      expect(parseSubtitles('<html>not found</html>'), isEmpty);
    });

    test('say what is on at a time', () {
      final cues = parseSubtitles(_vtt);
      expect(subtitleTextAt(cues, Duration.zero), isNull);
      expect(
        subtitleTextAt(cues, const Duration(seconds: 2)),
        'Hello & welcome',
      );
      expect(subtitleTextAt(cues, const Duration(seconds: 4)), isNull);
      expect(
        subtitleTextAt(cues, const Duration(seconds: 6)),
        'Second line\ngoes on',
      );
      expect(subtitleTextAt(cues, const Duration(seconds: 9)), isNull);
    });

    testWidgets('are offered, fetched when chosen, and drawn', (tester) async {
      final fetched = <Uri>[];
      NativePlayer.subtitleFetch = (url, headers) async {
        fetched.add(url);
        return _vtt;
      };
      addTearDown(() => NativePlayer.subtitleFetch = _refuse);

      final player = await open(
        tester,
        const NativeMedia.network(
          'https://example.com/video.mp4',
          subtitles: [
            NativeSubtitle('https://example.com/en.vtt', language: 'en'),
            NativeSubtitle(
              'https://example.com/uz.vtt',
              language: 'uz',
              label: "O'zbekcha",
            ),
          ],
        ),
      );
      await state(tester, positionMs: 2000);

      expect(player.value.subtitleTracks.map((t) => t.name), [
        'en',
        "O'zbekcha",
      ]);
      expect(player.value.subtitleTrack, isNull);
      expect(fetched, isEmpty);

      // The button of the controls turns the first ones on.
      await tester.tap(find.byIcon(Icons.closed_caption_off));
      await tester.pump();
      await tester.pump();
      expect(fetched.single.path, '/en.vtt');
      expect(player.value.subtitleTrack?.language, 'en');
      expect(player.value.subtitleText, 'Hello & welcome');
      expect(find.text('Hello & welcome'), findsOneWidget);

      // The text follows the media.
      await state(tester, positionMs: 4500);
      await tester.pump(const Duration(milliseconds: 150));
      expect(player.value.subtitleText, isNull);
      await state(tester, positionMs: 6000);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Second line\ngoes on'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.closed_caption));
      await tester.pump();
      expect(player.value.subtitleTrack, isNull);
      expect(player.value.subtitleText, isNull);
      // Nothing of this is the platform's business.
      expect(platform.methods, isNot(contains('setSubtitle')));
      await player.dispose();
    });

    testWidgets('stay on, in their language, for the next media', (
      tester,
    ) async {
      NativePlayer.subtitleFetch = (url, headers) async => _vtt;
      addTearDown(() => NativePlayer.subtitleFetch = _refuse);
      const first = NativeMedia.network(
        'https://example.com/1.mp4',
        subtitles: [
          NativeSubtitle('https://example.com/1.vtt', language: 'uz'),
        ],
      );
      const second = NativeMedia.network(
        'https://example.com/2.mp4',
        subtitles: [
          NativeSubtitle('https://example.com/2.en.vtt', language: 'en'),
          NativeSubtitle('https://example.com/2.uz.vtt', language: 'uz'),
        ],
      );
      final player = await open(tester, first);
      await player.setSubtitleTrack(player.value.subtitleTracks.single);

      await player.open(second);
      await tester.pump();
      expect(player.value.subtitleTrack?.id, 'file:1');

      // Turned off, they stay off.
      await player.setSubtitleTrack(null);
      await player.open(first);
      await tester.pump();
      expect(player.value.subtitleTrack, isNull);
      await player.dispose();
    });
  });

  group('what the stream offers', () {
    testWidgets('its resolutions, best first, and the one to play', (
      tester,
    ) async {
      final player = await open(tester, plain);
      await state(tester);
      expect(player.value.qualities, isEmpty);

      await tracks(tester);
      expect(player.value.qualities.map((q) => q.label), [
        '1080p',
        '720p',
        '360p',
      ]);
      expect(player.value.quality, isNull);

      await player.setQuality(player.value.qualities[1]);
      expect(platform.argumentsOf('setQuality')['quality'], '720');
      // The command still names the player it is for.
      expect(platform.argumentsOf('setQuality')['id'], 1);
      expect(player.value.quality?.height, 720);
      await tracks(tester, quality: '720');
      expect(player.value.quality?.height, 720);

      await player.setQuality(null);
      expect(platform.argumentsOf('setQuality')['quality'], isNull);
      expect(player.value.quality, isNull);
      await player.dispose();
    });

    testWidgets('one resolution is no choice', (tester) async {
      final player = await open(tester, plain);
      await tracks(tester, heights: [720]);
      expect(player.value.qualities, isEmpty);
      await player.dispose();
    });

    testWidgets('a chosen resolution outlives a reopened stream', (
      tester,
    ) async {
      final player = await open(tester, plain);
      await tracks(tester);
      await player.setQuality(player.value.qualities.last);
      platform.calls.clear();

      // The platform starts over, as it does when a stream is opened again.
      await tracks(tester);
      expect(platform.argumentsOf('setQuality')['quality'], '360');
      expect(player.value.quality?.height, 360);
      await player.dispose();
    });

    testWidgets('its subtitles, shown as the platform reads them', (
      tester,
    ) async {
      final player = await open(tester, plain);
      await state(tester);
      await tracks(
        tester,
        subtitles: [
          {'id': '0:0', 'language': 'en', 'label': 'English'},
          {'id': '0:1', 'language': 'ru', 'label': null},
        ],
      );
      expect(player.value.subtitleTracks.map((t) => t.name), ['English', 'ru']);

      // Not chosen: whatever the platform says is not shown.
      platform.send(1, 'cues', {'token': 1, 'text': 'Unasked'});
      await tester.pump();
      expect(player.value.subtitleText, isNull);

      await player.setSubtitleTrack(player.value.subtitleTracks.last);
      expect(platform.argumentsOf('setSubtitle')['subtitle'], '0:1');
      expect(platform.argumentsOf('setSubtitle')['id'], 1);
      platform.send(1, 'cues', {'token': 1, 'text': 'Привет'});
      await tester.pump();
      await tester.pump();
      expect(player.value.subtitleText, 'Привет');
      expect(find.text('Привет'), findsOneWidget);

      platform.send(1, 'cues', {'token': 1, 'text': ''});
      await tester.pump();
      expect(player.value.subtitleText, isNull);

      await player.setSubtitleTrack(null);
      expect(platform.argumentsOf('setSubtitle')['subtitle'], isNull);
      await player.dispose();
    });
  });

  group('the menu', () {
    testWidgets('lists what there is to choose and sets it', (tester) async {
      final player = await open(tester, plain);
      await state(tester);
      await tracks(
        tester,
        subtitles: [
          {'id': '0:0', 'language': 'en', 'label': 'English'},
        ],
      );

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Quality'), findsOneWidget);
      expect(find.text('Auto (1080p)'), findsOneWidget);
      expect(find.text('Subtitles'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Loop'), findsOneWidget);

      await tester.tap(find.text('Loop'));
      await tester.pump();
      expect(platform.argumentsOf('setLooping')['looping'], isTrue);

      await tester.tap(find.text('Quality'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('720p'));
      await tester.pumpAndSettle();
      expect(platform.argumentsOf('setQuality')['quality'], '720');
      // Closed with the choice.
      expect(find.text('Quality'), findsNothing);
      await player.dispose();
    });

    testWidgets('speaks the language it is given, where the app puts it', (
      tester,
    ) async {
      var asked = 0;
      const labels = NativePlayerLabels(
        quality: 'Sifat',
        speed: 'Tezlik',
        normal: 'Oddiy',
        loop: 'Takrorlash',
      );
      late NativePlayer player;
      player = await open(
        tester,
        plain,
        over: (p) => Builder(
          builder: (context) => NativePlayerControls(
            player: p,
            labels: labels,
            onSettings: () {
              asked++;
              showDialog<void>(
                context: context,
                builder: (context) => Dialog(
                  child: NativePlayerSettings(
                    player: p,
                    labels: labels,
                    settings: const [
                      NativePlayerSetting.speed,
                      NativePlayerSetting.quality,
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
      await state(tester);
      await tracks(tester);

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Sifat'), findsOneWidget);
      expect(find.text('Oddiy'), findsOneWidget);
      expect(find.text('Takrorlash'), findsNothing);

      // Without `onDone`, a choice leads back to the first page.
      await tester.tap(find.text('Tezlik'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2×'));
      await tester.pumpAndSettle();
      expect(platform.argumentsOf('setSpeed')['speed'], 2);
      expect(find.text('Sifat'), findsOneWidget);
      await player.dispose();
    });

    testWidgets('has its lists as widgets of their own', (tester) async {
      final chosen = <Object?>[];
      final player = await open(
        tester,
        plain,
        over: (p) => const SizedBox.shrink(),
      );
      await tracks(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: NativePlayerQualityPicker(
                    player: player,
                    onSelected: chosen.add,
                  ),
                ),
                Expanded(
                  child: NativePlayerSpeedPicker(
                    player: player,
                    speeds: const [1, 3],
                    onSelected: chosen.add,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('360p'));
      await tester.tap(find.text('3×'));
      await tester.pump();
      expect(platform.argumentsOf('setQuality')['quality'], '360');
      expect(platform.argumentsOf('setSpeed')['speed'], 3);
      expect(chosen, [player.value.qualities.last, 3.0]);
      await player.dispose();
    });
  });

  group('the seek bar', () {
    testWidgets('works on its own, in the colors it is given', (tester) async {
      Duration? ended;
      final player = await open(
        tester,
        plain,
        over: (p) => Align(
          alignment: Alignment.bottomCenter,
          child: NativePlayerSeekBar(
            player: p,
            style: const NativePlayerSeekBarStyle(
              playedColor: Colors.amber,
              height: 30,
            ),
            onScrubEnd: (target) => ended = target,
          ),
        ),
      );
      await state(tester);

      final bar = find.byType(NativePlayerSeekBar);
      expect(tester.getSize(bar), const Size(320, 30));
      await tester.tap(bar);
      await tester.pump();

      final target = platform.argumentsOf('seek')['positionMs']! as int;
      expect(target, closeTo(30000, 1000));
      expect(ended?.inMilliseconds, target);
      await player.dispose();
    });

    testWidgets('of the controls can be the app\'s own', (tester) async {
      late NativePlayerSeekBarDetails details;
      final player = await open(
        tester,
        const NativeMedia.network(
          'https://example.com/video.mp4',
          chapters: _chapters,
        ),
        over: (p) => NativePlayerControls(
          player: p,
          seekBarBuilder: (context, bar) {
            details = bar;
            return const ColoredBox(color: Colors.green);
          },
        ),
      );
      await state(tester, positionMs: 15000);

      expect(find.byType(NativePlayerSeekBarTrack), findsNothing);
      expect(details.progress, 0.25);
      expect(details.chapters, _chapters);
      expect(details.isScrubbing, isFalse);

      // While it is dragged, the controls show where to.
      details.scrub(const Duration(seconds: 45));
      await tester.pump();
      expect(details.isScrubbing, isTrue);
      expect(find.text('0:45'), findsOneWidget);
      expect(find.text('End'), findsWidgets);
      expect(platform.methods, isNot(contains('seek')));

      details.scrubEnd();
      await tester.pump();
      expect(platform.argumentsOf('seek')['positionMs'], 45000);
      expect(details.isScrubbing, isFalse);
      await player.dispose();
    });
  });

  group('a YouTube video', () {
    late FakeYoutube youtube;

    setUp(() {
      platform = FakePlatform();
      youtube = FakeYoutube();
      YoutubeResolver.instance = youtube.resolver();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      platform.dispose();
    });

    Map<String, Object?> answer() {
      final answer = FakeYoutube.playable(indexed: false);
      (answer['videoDetails']! as Map<String, Object?>)['shortDescription'] =
          'A film.\n\n0:00 Opening\n2:10 The chase\n(5:00) Credits\n';
      answer['captions'] = {
        'playerCaptionsTracklistRenderer': {
          'captionTracks': [
            {
              'baseUrl': 'https://www.youtube.com/api/timedtext?v=x&lang=en',
              'languageCode': 'en',
              'kind': 'asr',
              'name': {
                'runs': [
                  {'text': 'English (auto-generated)'},
                ],
              },
            },
            {
              'baseUrl': 'https://www.youtube.com/api/timedtext?v=x&lang=uz',
              'languageCode': 'uz',
              'name': {'simpleText': 'Uzbek'},
            },
          ],
        },
      };
      return answer;
    }

    test('brings its chapters and its captions', () async {
      youtube.answers['IOS'] = answer();
      final fetched = <Uri>[];
      NativePlayer.subtitleFetch = (url, headers) async {
        fetched.add(url);
        return '<transcript><text start="0" dur="5">Salom</text></transcript>';
      };
      addTearDown(() => NativePlayer.subtitleFetch = _refuse);

      final player = NativePlayer();
      await player.open(const NativeMedia.youtube('aqz-KE-bpKQ'));

      expect(player.value.chapters.map((c) => c.title), [
        'Opening',
        'The chase',
        'Credits',
      ]);
      expect(player.value.chapters[1].start, const Duration(seconds: 130));
      final tracks = player.value.subtitleTracks;
      expect(tracks.map((t) => t.language), ['en', 'uz']);
      expect(tracks.map((t) => t.isAutoGenerated), [true, false]);
      expect(
        const NativePlayerLabels().subtitleName(tracks.first),
        'English (auto-generated)',
      );

      await player.setSubtitleTrack(tracks.last);
      await Future<void>.delayed(Duration.zero);
      expect(fetched.single.queryParameters['lang'], 'uz');
      expect(player.value.subtitleText, 'Salom');
      await player.dispose();
    });

    test('keeps the chapters the app gave it', () async {
      youtube.answers['IOS'] = answer();
      final player = NativePlayer();
      await player.open(
        const NativeMedia.youtube('aqz-KE-bpKQ', chapters: _chapters),
      );
      expect(player.value.chapters, _chapters);
      await player.dispose();
    });
  });
}

Future<String> _refuse(Uri url, Map<String, String> headers) =>
    throw StateError('no network in tests');
