import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/native_player.dart';

import 'fake_platform.dart';

void main() {
  late FakePlatform platform;

  Future<NativePlayer> pump(
    WidgetTester tester,
    Widget Function(NativePlayer player) controls,
  ) async {
    platform = FakePlatform();
    addTearDown(platform.dispose);
    final player = NativePlayer();
    await player.initialized;
    await player.open(
      const NativeMedia.network('https://example.com/reel.mp4'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 640,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NativePlayerView(player: player, fit: BoxFit.cover),
                  controls(player),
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

  Future<void> state(
    WidgetTester tester, {
    bool playing = true,
    String status = 'ready',
    int positionMs = 1000,
    double speed = 1,
  }) async {
    platform.sendState(
      1,
      token: 1,
      status: status,
      playing: playing,
      positionMs: positionMs,
      durationMs: 20000,
      speed: speed,
    );
    await tester.pump();
    await tester.pump();
  }

  int count(String method) => platform.methods.where((m) => m == method).length;

  group('NativePlayerControls with parts switched off', () {
    testWidgets('can be play / pause alone', (tester) async {
      final player = await pump(
        tester,
        (p) => NativePlayerControls(
          player: p,
          showSkipButtons: false,
          showTime: false,
          showChapterTitle: false,
          showSeekBar: false,
          showSettingsButton: false,
          showSubtitleButton: false,
          showPictureInPictureButton: false,
          showFullscreenButton: false,
          doubleTapToSkip: false,
        ),
      );
      await state(tester, playing: false);

      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byIcon(Icons.replay_10), findsNothing);
      expect(find.byIcon(Icons.forward_10), findsNothing);
      expect(find.byIcon(Icons.settings_outlined), findsNothing);
      expect(find.byIcon(Icons.open_in_full), findsNothing);
      expect(find.text('0:01 / 0:20'), findsNothing);
      expect(find.byType(NativePlayerSeekBarTrack), findsNothing);

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump();
      expect(count('play'), 1);

      // Two taps on a side are two taps, not a skip.
      final view = tester.getRect(find.byType(NativePlayerView));
      await tester.tapAt(view.centerRight - const Offset(20, 0));
      await tester.tapAt(view.centerRight - const Offset(20, 0));
      await tester.pump();
      expect(count('seek'), 0);
      await player.dispose();
    });
  });

  group('NativePlayerControls in full screen', () {
    BoxFit fullscreenFit(WidgetTester tester) => tester
        .widgetList<NativePlayerView>(find.byType(NativePlayerView))
        .last
        .fit;

    Future<void> pinch(WidgetTester tester, {required bool spread}) async {
      final center = tester.getCenter(find.byType(NativePlayerView).last);
      final near = spread ? 40.0 : 200.0;
      final far = spread ? 200.0 : 40.0;
      final a = await tester.startGesture(center - Offset(near, 0));
      final b = await tester.startGesture(center + Offset(near, 0));
      for (var i = 1; i <= 5; i++) {
        final x = near + (far - near) * i / 5;
        await a.moveTo(center - Offset(x, 0));
        await b.moveTo(center + Offset(x, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pump();
    }

    testWidgets('opens contained, and a pinch fills the screen and back', (
      tester,
    ) async {
      final player = await pump(tester, (p) => NativePlayerControls(player: p));
      await state(tester);
      await tester.tap(find.byIcon(Icons.open_in_full));
      await tester.pumpAndSettle();
      expect(fullscreenFit(tester), BoxFit.contain);

      await pinch(tester, spread: true);
      expect(fullscreenFit(tester), BoxFit.cover);
      expect(find.text('Zoomed to fill'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));

      await pinch(tester, spread: false);
      expect(fullscreenFit(tester), BoxFit.contain);
      expect(find.text('Original'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));

      // The controls hid themselves meanwhile: a tap shows them.
      await tester.tapAt(tester.getCenter(find.byType(NativePlayerView).last));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close_fullscreen));
      await tester.pumpAndSettle();
      // The page's own picture keeps the fit it was given.
      expect(fullscreenFit(tester), BoxFit.cover);
      await player.dispose();
    });

    testWidgets('opens with fullscreenFit, and pinchToZoom can be off', (
      tester,
    ) async {
      final player = await pump(
        tester,
        (p) => NativePlayerControls(
          player: p,
          fullscreenFit: BoxFit.cover,
          pinchToZoom: false,
        ),
      );
      await state(tester);
      await tester.tap(find.byIcon(Icons.open_in_full));
      await tester.pumpAndSettle();
      expect(fullscreenFit(tester), BoxFit.cover);

      await pinch(tester, spread: false);
      expect(fullscreenFit(tester), BoxFit.cover);
      await tester.pump(const Duration(seconds: 2));
      // The controls hid themselves meanwhile: a tap shows them.
      await tester.tapAt(tester.getCenter(find.byType(NativePlayerView).last));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close_fullscreen));
      await tester.pumpAndSettle();
      await player.dispose();
    });
  });

  group('NativePlayerReelControls', () {
    testWidgets('a tap pauses, and the play sign stays while paused', (
      tester,
    ) async {
      final player = await pump(
        tester,
        (p) => NativePlayerReelControls(player: p),
      );
      await state(tester);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);

      await tester.tap(find.byType(NativePlayerReelControls));
      await tester.pump();
      // No double tap to wait for: at once.
      expect(count('pause'), 1);

      await state(tester, playing: false);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

      await tester.tap(find.byType(NativePlayerReelControls));
      await tester.pump();
      expect(count('play'), 1);
      await player.dispose();
    });

    testWidgets('a double tap likes and pops a heart, a single one waits', (
      tester,
    ) async {
      final liked = <Offset>[];
      final player = await pump(
        tester,
        (p) => NativePlayerReelControls(player: p, onDoubleTap: liked.add),
      );
      await state(tester);
      final center = tester.getCenter(find.byType(NativePlayerReelControls));

      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(center);
      await tester.pump();
      expect(liked, hasLength(1));
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(count('pause'), 0);

      await tester.pump(const Duration(seconds: 1));
      expect(find.byIcon(Icons.favorite), findsNothing);
      expect(count('pause'), 0);

      // One tap: playback stops once no second one came.
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 100));
      expect(count('pause'), 0);
      await tester.pump(const Duration(milliseconds: 300));
      expect(count('pause'), 1);
      await player.dispose();
    });

    testWidgets('a finger that rests on it plays faster until lifted', (
      tester,
    ) async {
      final player = await pump(
        tester,
        (p) => NativePlayerReelControls(player: p),
      );
      await state(tester, speed: 1.25);
      final center = tester.getCenter(find.byType(NativePlayerReelControls));

      final finger = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      expect(platform.argumentsOf('setSpeed')['speed'], 2);
      expect(find.text('2×'), findsOneWidget);

      await finger.up();
      await tester.pump();
      expect(platform.argumentsOf('setSpeed')['speed'], 1.25);
      expect(find.text('2×'), findsNothing);
      // Not a tap as well.
      expect(count('pause'), 0);
      await player.dispose();
    });

    testWidgets('the progress line along the bottom moves the video', (
      tester,
    ) async {
      final player = await pump(
        tester,
        (p) => NativePlayerReelControls(player: p),
      );
      await state(tester);

      final bar = find.byType(NativePlayerSeekBar);
      final rect = tester.getRect(bar);
      expect(rect.bottom, tester.getRect(find.byType(NativePlayerView)).bottom);
      await tester.tapAt(rect.center);
      await tester.pump();
      expect(platform.argumentsOf('seek')['positionMs'], closeTo(10000, 200));
      await player.dispose();
    });

    testWidgets('everything but play / pause can be switched off', (
      tester,
    ) async {
      final player = await pump(
        tester,
        (p) => NativePlayerReelControls(
          player: p,
          holdSpeed: null,
          showProgress: false,
        ),
      );
      await state(tester);
      expect(find.byType(NativePlayerSeekBar), findsNothing);

      final center = tester.getCenter(find.byType(NativePlayerReelControls));
      final finger = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      await finger.up();
      await tester.pump();
      expect(count('setSpeed'), 0);
      await player.dispose();
    });

    testWidgets('shows a spinner while waiting and a retry after a failure', (
      tester,
    ) async {
      final player = await pump(
        tester,
        (p) => NativePlayerReelControls(player: p),
      );
      await state(tester, status: 'loading');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      platform.sendState(1, token: 1, status: 'error', errorCode: 'io');
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      expect(count('open'), 2);
      await player.dispose();
    });
  });
}
