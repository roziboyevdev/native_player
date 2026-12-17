import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:native_player/native_player.dart';
import 'package:native_player/src/youtube/youtube_resolver.dart';

/// Plays real YouTube videos with the real platform players. Needs a network
/// that reaches YouTube:
///
///     flutter test integration_test/youtube_test.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Big Buck Bunny, ten minutes.
  const video = NativeMedia.youtube(
    'https://youtu.be/aqz-KE-bpKQ',
    maxHeight: 720,
  );

  late NativePlayer player;
  late List<NativePlayerEvent> events;

  /// YouTube answers the same request in two ways, at random: with the
  /// adaptive manifest and files that can be read whole, or without the
  /// manifest and with files of which only the beginning is handed out.
  /// One answer of each kind, as far as YouTube gave them.
  Map<String, dynamic>? whole;
  Map<String, dynamic>? limited;

  Future<void> collectAnswers() async {
    if (whole != null && limited != null) return;
    final resolver = YoutubeResolver(
      fetch: (method, url, {headers = const {}, body}) async {
        final response = await YoutubeResolver.send(
          method,
          url,
          headers: headers,
          body: body,
        );
        if (method == 'POST' && response.status == 200) {
          final json = jsonDecode(response.body) as Map<String, dynamic>;
          final streams = json['streamingData'];
          if (streams is Map && json['playabilityStatus']?['status'] == 'OK') {
            if (streams['hlsManifestUrl'] != null) {
              whole ??= json;
            } else if (streams['adaptiveFormats'] != null) {
              limited ??= json;
            }
          }
        }
        return response;
      },
    );
    for (var i = 0; i < 6 && (whole == null || limited == null); i++) {
      await resolver.lookup('aqz-KE-bpKQ');
      resolver.forget('aqz-KE-bpKQ');
    }
  }

  /// A copy of [answer] with its streams changed by [edit].
  Map<String, dynamic> edited(
    Map<String, dynamic> answer,
    void Function(Map<String, dynamic> streams) edit,
  ) {
    final copy = jsonDecode(jsonEncode(answer)) as Map<String, dynamic>;
    edit(copy['streamingData'] as Map<String, dynamic>);
    return copy;
  }

  /// A resolver whose lookups are answered with [answers], in turn (the
  /// last one again and again). The files themselves come from YouTube.
  YoutubeResolver answering(List<Map<String, dynamic>> answers) {
    var asked = 0;
    return YoutubeResolver(
      fetch: (method, url, {headers = const {}, body}) async {
        if (method != 'POST') {
          return YoutubeResolver.send(method, url, headers: headers);
        }
        final answer =
            answers[asked < answers.length ? asked : answers.length - 1];
        asked++;
        return (status: 200, body: jsonEncode(answer));
      },
    );
  }

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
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

  Future<void> until(
    WidgetTester tester,
    bool Function(NativePlayerValue value) test, {
    required String reason,
    Duration timeout = const Duration(seconds: 40),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!test(player.value)) {
      if (player.value.hasError) {
        fail('Failed while waiting for: $reason\n${player.value.error}');
      }
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for: $reason\n${player.value}');
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Opens [video] and checks that it plays, seeks and keeps playing.
  Future<void> plays(WidgetTester tester) async {
    await show(tester);
    final watch = Stopwatch()..start();
    await player.open(video);
    await until(
      tester,
      (v) => v.status == NativePlayerStatus.ready && v.size != null,
      reason: 'ready with a picture',
    );
    await until(
      tester,
      (v) => v.position > const Duration(seconds: 2),
      reason: 'position advances',
    );
    debugPrint(
      'YouTube: playing after ${watch.elapsedMilliseconds} ms, '
      '${player.value.size}, duration ${player.value.duration}',
    );
    expect(player.value.isPlaying, isTrue);
    expect(player.value.duration, greaterThan(const Duration(minutes: 9)));
    expect(player.value.aspectRatio, closeTo(16 / 9, 0.02));
    expect(player.value.size!.shortestSide, lessThanOrEqualTo(720));

    // Far into the video: well past what was loaded so far.
    await player.seek(const Duration(minutes: 6));
    await until(
      tester,
      (v) =>
          !v.isBuffering &&
          v.position > const Duration(minutes: 6, seconds: 2) &&
          v.position < const Duration(minutes: 7),
      reason: 'plays on after a seek',
    );
    expect(events.whereType<NativePlayerErrorEvent>(), isEmpty);
  }

  setUp(() {
    player = NativePlayer();
    events = [];
    player.events.listen(events.add);
  });

  tearDown(() async {
    await player.dispose();
    YoutubeResolver.instance = YoutubeResolver();
  });

  testWidgets('a video plays as YouTube hands it out', (tester) async {
    await plays(tester);
  });

  testWidgets('a video plays from its adaptive manifest', (tester) async {
    await collectAnswers();
    if (whole == null) return markTestSkipped('YouTube offered no manifest.');
    // Only the manifest: no files to fall back on.
    YoutubeResolver.instance = answering([
      edited(
        whole!,
        (s) => s
          ..remove('adaptiveFormats')
          ..remove('formats'),
      ),
    ]);
    await plays(tester);
  });

  testWidgets('a video plays from its files, in small ranges', (tester) async {
    await collectAnswers();
    if (whole == null) return markTestSkipped('YouTube offered no manifest.');
    // No manifest: only the files are left.
    YoutubeResolver.instance = answering([
      edited(whole!, (s) => s.remove('hlsManifestUrl')),
    ]);
    await plays(tester);
  });

  testWidgets('when the manifest is refused, the files take over', (
    tester,
  ) async {
    await collectAnswers();
    if (whole == null) return markTestSkipped('YouTube offered no manifest.');
    YoutubeResolver.instance = answering([
      edited(
        whole!,
        (s) => s['hlsManifestUrl'] = 'https://manifest.googlevideo.com/api/manifest/hls_variant/gone.m3u8',
      ),
    ]);
    await plays(tester);
  });

  testWidgets('files handed out only in part start the video, and the '
      'manifest takes over where they end', (tester) async {
    await collectAnswers();
    if (whole == null || limited == null) {
      return markTestSkipped('YouTube gave only one kind of answer.');
    }
    // Every round of the first lookup is answered without the manifest (and
    // so are the other clients); the lookup after that gets it.
    YoutubeResolver.instance = answering([
      for (var i = 0; i < 8; i++) limited!,
      whole!,
    ]);
    await plays(tester);
  });

  testWidgets('a video that does not exist fails as unavailable', (
    tester,
  ) async {
    await show(tester);
    await player.open(const NativeMedia.youtube('xxxxxxxxxxx'));
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!player.value.hasError && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(player.value.error?.code, NativePlayerError.youtubeUnavailable);
    expect(player.value.error!.isYoutube, isTrue);
    expect(
      events.whereType<NativePlayerErrorEvent>().single.error.code,
      NativePlayerError.youtubeUnavailable,
    );
  });
}
