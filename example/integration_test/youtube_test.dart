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

  /// YouTube answers in two ways: with the adaptive manifest and files that
  /// can be read whole, when the streams are asked for the way the player
  /// asks; or without the manifest and with files of which only the first
  /// minute is handed out, when they are asked for plainly. One answer of
  /// each kind, as far as YouTube gave them.
  Map<String, dynamic>? whole;
  Map<String, dynamic>? limited;

  Future<void> collectAnswers() async {
    if (whole != null && limited != null) return;
    YoutubeResolver collecting({required bool plainly}) => YoutubeResolver(
      fetch: (method, url, {headers = const {}, body}) async {
        var sent = body;
        if (plainly && method == 'POST') {
          final request = jsonDecode(body!) as Map<String, dynamic>
            ..remove('params');
          sent = jsonEncode(request);
        }
        final response = await YoutubeResolver.send(
          method,
          url,
          headers: headers,
          body: sent,
        );
        if (method == 'POST' && response.status == 200) {
          final json = jsonDecode(response.body) as Map<String, dynamic>;
          final streams = json['streamingData'];
          if (streams is Map && json['playabilityStatus']?['status'] == 'OK') {
            if (streams['hlsManifestUrl'] != null) {
              whole ??= json;
            } else if (streams['adaptiveFormats'] != null && plainly) {
              limited ??= json;
            }
          }
        }
        return response;
      },
    );
    for (var i = 0; i < 3 && whole == null; i++) {
      final resolver = collecting(plainly: false);
      await resolver.lookup('aqz-KE-bpKQ');
    }
    for (var i = 0; i < 3 && limited == null; i++) {
      final resolver = collecting(plainly: true);
      await resolver.lookup('aqz-KE-bpKQ');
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
    // No manifest: only the files are left. On iOS they are played through
    // the loopback proxy, on Android with a manifest made up on the spot.
    YoutubeResolver.instance = answering([
      edited(whole!, (s) => s.remove('hlsManifestUrl')),
    ]);
    await plays(tester);
  });

  testWidgets('streams that cannot be read are replaced by a new answer', (
    tester,
  ) async {
    await collectAnswers();
    if (whole == null) return markTestSkipped('YouTube offered no manifest.');
    // Now and then YouTube hands out files that it then refuses. The first
    // answer is such a one, for each of the two requests of a lookup.
    final refused = edited(whole!, (s) {
      for (final format in s['adaptiveFormats'] as List) {
        final url = (format as Map<String, dynamic>)['url'];
        if (url is String) {
          format['url'] = url.replaceFirst(RegExp('([?&]sig=)[^&]+'), r'$1AA');
        }
      }
    });
    YoutubeResolver.instance = answering([refused, refused, whole!]);
    await plays(tester);
  });

  testWidgets('files handed out only in part start the video, and a better '
      'answer takes over where they end', (tester) async {
    await collectAnswers();
    if (whole == null || limited == null) {
      return markTestSkipped('YouTube gave only one kind of answer.');
    }
    // The two requests of the first lookup are answered with files of which
    // only the first minute can be read; the lookup at the end of that
    // minute (the seek, here) gets the other kind.
    YoutubeResolver.instance = answering([limited!, limited!, whole!]);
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
