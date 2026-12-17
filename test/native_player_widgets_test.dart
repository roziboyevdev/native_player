import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/native_player.dart';

import 'fake_platform.dart';

void main() {
  // Created inside each test: the fake's event stream has to live in the
  // test's own (fake) clock to be delivered by `pump`.
  late FakePlatform platform;

  const media = NativeMedia.network('https://example.com/video.mp4');

  /// Opens [media] in a new player and shows it in a 320 x 180 view.
  Future<NativePlayer> pumpPlayer(
    WidgetTester tester, {
    bool pictureInPicture = false,
    bool controls = true,
    BoxFit fit = BoxFit.contain,
  }) async {
    platform = FakePlatform();
    addTearDown(platform.dispose);
    final player = NativePlayer(pictureInPicture: pictureInPicture);
    await player.initialized;
    await player.open(media);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 180,
              child: NativePlayerView(
                player: player,
                controls: controls,
                fit: fit,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return player;
  }

  /// Sends a state of the opened media and lets the widgets rebuild.
  Future<void> state(
    WidgetTester tester, {
    String status = 'ready',
    bool playing = false,
    int positionMs = 0,
    int durationMs = 60000,
    int width = 1920,
    int height = 1080,
    int rotation = 0,
    String? errorCode,
    bool pipActive = false,
    bool pipAvailable = false,
  }) async {
    platform.sendState(
      1,
      token: 1,
      status: status,
      playing: playing,
      positionMs: positionMs,
      durationMs: durationMs,
      width: width,
      height: height,
      rotation: rotation,
      errorCode: errorCode,
      pipActive: pipActive,
      pipAvailable: pipAvailable,
    );
    await tester.pump();
    await tester.pump();
  }

  group('NativePlayerView on Android', () {
    testWidgets('draws the texture once the size of the video is known', (
      tester,
    ) async {
      final player = await pumpPlayer(tester, controls: false);
      expect(find.byType(Texture), findsNothing);

      await state(tester);

      final texture = tester.widget<Texture>(find.byType(Texture));
      expect(texture.textureId, 42);
      expect(find.byType(RotatedBox), findsNothing);
      await player.dispose();
    });

    testWidgets('turns a video that is stored rotated', (tester) async {
      final player = await pumpPlayer(tester, controls: false);

      await state(tester, width: 1080, height: 1920, rotation: 90);

      final box = tester.widget<RotatedBox>(find.byType(RotatedBox));
      expect(box.quarterTurns, 1);
      // The frames are stored lying down.
      final stored = tester.getSize(find.byType(Texture));
      expect(stored.width, greaterThan(stored.height));
      await player.dispose();
    });

    testWidgets('tells the platform where the view is and when it goes', (
      tester,
    ) async {
      final player = await pumpPlayer(tester, controls: false);
      await state(tester);

      // Left, top, right and bottom in physical pixels.
      final shown = platform.argumentsOf('setViewRect');
      final rect = (shown['rect']! as List<Object?>).cast<int>();
      final ratio = tester.view.devicePixelRatio;
      expect(shown['id'], 1);
      expect(rect[2] - rect[0], 320 * ratio);
      expect(rect[3] - rect[1], 180 * ratio);

      await tester.pumpWidget(const SizedBox.shrink());

      final gone = platform.argumentsOf('setViewRect');
      expect(gone['id'], 1);
      expect(gone['rect'], isNull);
      await player.dispose();
    });

    testWidgets('covers the picture-in-picture window with the picture', (
      tester,
    ) async {
      final player = await pumpPlayer(tester, pictureInPicture: true);
      await state(tester, playing: true);
      expect(find.byType(Texture), findsOneWidget);
      expect(find.byIcon(Icons.pause), findsOneWidget);

      await state(tester, playing: true, pipActive: true);

      // The view itself and the cover over the whole window.
      expect(find.byType(Texture), findsNWidgets(2));
      expect(find.byIcon(Icons.pause), findsNothing);

      await state(tester, playing: true);

      expect(find.byType(Texture), findsOneWidget);
      expect(find.byIcon(Icons.pause), findsOneWidget);
      await player.dispose();
    });
  });

  group('NativePlayerView on iOS', () {
    testWidgets(
      'shows the native view of the player and keeps its fit up to date',
      (tester) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          (call) async => null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform_views,
            null,
          ),
        );

        final player = await pumpPlayer(tester, controls: false);
        await state(tester);

        final view = tester.widget<UiKitView>(find.byType(UiKitView));
        expect(view.viewType, 'native_player/view');
        expect(view.creationParams, {'id': 1, 'fit': 'contain'});
        expect(find.byType(Texture), findsNothing);
        expect(platform.methods, isNot(contains('setViewRect')));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  height: 180,
                  child: NativePlayerView(player: player, fit: BoxFit.cover),
                ),
              ),
            ),
          ),
        );

        expect(platform.argumentsOf('setFit')['fit'], 'cover');
        await tester.pumpWidget(const SizedBox.shrink());
        await player.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });

  group('NativePlayerControls', () {
    testWidgets('pauses and plays', (tester) async {
      final player = await pumpPlayer(tester);
      await state(tester, playing: true);

      await tester.tap(find.byIcon(Icons.pause));
      expect(platform.methods.last, 'pause');

      await state(tester);
      await tester.tap(find.byIcon(Icons.play_arrow));
      expect(platform.methods.last, 'play');
      await player.dispose();
    });

    testWidgets('offers to start over after the end', (tester) async {
      final player = await pumpPlayer(tester);
      await state(tester, status: 'completed', positionMs: 60000);

      await tester.tap(find.byIcon(Icons.replay));

      expect(platform.methods.last, 'play');
      await player.dispose();
    });

    testWidgets('skips back and forward', (tester) async {
      final player = await pumpPlayer(tester);
      await state(tester, positionMs: 30000);

      await tester.tap(find.byIcon(Icons.forward_10));
      expect(platform.argumentsOf('seek')['positionMs'], 40000);

      await state(tester, positionMs: 4000);
      await tester.tap(find.byIcon(Icons.replay_10));
      expect(platform.argumentsOf('seek')['positionMs'], 0);
      await player.dispose();
    });

    testWidgets('seeks to where the bar is touched', (tester) async {
      final player = await pumpPlayer(tester);
      await state(tester);

      final bar = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_SeekBar',
      );
      await tester.tap(bar);
      await tester.pump();

      final target = platform.argumentsOf('seek')['positionMs']! as int;
      expect(target, closeTo(30000, 1000));
      await player.dispose();
    });

    testWidgets('shows the time, with hours for long media', (tester) async {
      final player = await pumpPlayer(tester);

      await state(tester, positionMs: 65000, durationMs: 600000);
      expect(find.text('1:05 / 10:00'), findsOneWidget);

      await state(tester, positionMs: 3725000, durationMs: 7200000);
      expect(find.text('1:02:05 / 2:00:00'), findsOneWidget);
      await player.dispose();
    });

    testWidgets('hides while playing and comes back on a tap', (tester) async {
      final player = await pumpPlayer(tester);
      double opacity() =>
          tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;

      await state(tester, playing: true);
      expect(opacity(), 1);

      await tester.pump(const Duration(seconds: 4));
      expect(opacity(), 0);

      await tester.tapAt(tester.getCenter(find.byType(NativePlayerView)));
      await tester.pump();
      expect(opacity(), 1);

      // Paused: the controls stay.
      await state(tester);
      await tester.pump(const Duration(seconds: 10));
      expect(opacity(), 1);
      await player.dispose();
    });

    testWidgets('offers to try again after a failure', (tester) async {
      final player = await pumpPlayer(tester);
      await state(
        tester,
        status: 'error',
        errorCode: 'network',
        positionMs: 12000,
      );
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow), findsNothing);

      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();

      expect(platform.methods.where((method) => method == 'open').length, 2);
      expect(platform.argumentsOf('open')['startMs'], 12000);
      await player.dispose();
    });

    testWidgets(
      'shows the picture-in-picture button only when it can be used',
      (tester) async {
        final player = await pumpPlayer(tester, pictureInPicture: true);
        final button = find.byIcon(Icons.picture_in_picture_alt);

        await state(tester, playing: true);
        expect(button, findsNothing);

        await state(tester, playing: true, pipAvailable: true);
        await tester.tap(button);
        expect(platform.methods.last, 'enterPictureInPicture');

        await player.setPictureInPicture(false);
        await tester.pump();
        expect(button, findsNothing);
        await player.dispose();
      },
    );
  });
}
