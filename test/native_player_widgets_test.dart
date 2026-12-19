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

    testWidgets('skips by a double tap on a side of the picture', (
      tester,
    ) async {
      final player = await pumpPlayer(tester);
      await state(tester, playing: true, positionMs: 30000);
      final view = tester.getRect(find.byType(NativePlayerView));
      final left = view.centerLeft + const Offset(30, -40);
      final right = view.centerRight + const Offset(-30, -40);

      await tester.tapAt(right);
      await tester.pump(const Duration(milliseconds: 100));
      expect(platform.methods, isNot(contains('seek')));
      await tester.tapAt(right);
      await tester.pump();
      expect(platform.argumentsOf('seek')['positionMs'], 40000);
      expect(find.text('+10'), findsOneWidget);

      // A third tap goes on from there.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(right);
      await tester.pump();
      expect(platform.argumentsOf('seek')['positionMs'], 50000);
      expect(find.text('+20'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await state(tester, playing: true, positionMs: 50000);
      await tester.tapAt(left);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(left);
      await tester.pump();
      expect(platform.argumentsOf('seek')['positionMs'], 40000);
      expect(find.text('−10'), findsOneWidget);

      // The mark fades out once the taps stop.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('−10'), findsNothing);
      await player.dispose();
    });

    testWidgets('offers previous and next when the app has them', (
      tester,
    ) async {
      platform = FakePlatform();
      addTearDown(platform.dispose);
      final player = NativePlayer();
      await player.initialized;
      await player.open(media);
      var next = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 180,
              child: NativePlayerControls(player: player, onNext: () => next++),
            ),
          ),
        ),
      );
      await state(tester);
      expect(find.byIcon(Icons.forward_10), findsNothing);

      await tester.tap(find.byIcon(Icons.skip_next));
      expect(next, 1);

      // Nothing to go back to: dimmed, and a tap does nothing.
      await tester.tap(find.byIcon(Icons.skip_previous));
      expect(platform.methods, isNot(contains('seek')));
      await player.dispose();
    });

    testWidgets('names the chapter that plays', (tester) async {
      platform = FakePlatform();
      addTearDown(platform.dispose);
      final player = NativePlayer();
      await player.initialized;
      await player.open(media);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 180,
              child: NativePlayerControls(
                player: player,
                chapters: const [
                  NativePlayerChapter(start: Duration.zero, title: 'Intro'),
                  NativePlayerChapter(
                    start: Duration(seconds: 20),
                    title: 'Setup',
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await state(tester, positionMs: 5000);
      expect(find.text('Intro'), findsOneWidget);

      await state(tester, positionMs: 20000);
      expect(find.text('Setup'), findsOneWidget);
      expect(find.text('Intro'), findsNothing);
      await player.dispose();
    });

    testWidgets('sets the speed from its menu', (tester) async {
      final player = await pumpPlayer(tester);
      await state(tester);

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      // One resolution and no subtitles: nothing to choose there.
      expect(find.text('Quality'), findsNothing);
      expect(find.text('Subtitles'), findsNothing);
      expect(find.text('Normal'), findsOneWidget);
      await tester.tap(find.text('Playback speed'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5×'));
      await tester.pumpAndSettle();

      expect(platform.argumentsOf('setSpeed')['speed'], 1.5);
      expect(find.text('1.5×'), findsNothing);
      await player.dispose();
    });

    testWidgets('opens full screen and gives the picture back after it', (
      tester,
    ) async {
      // An upright phone, whose screen turns the way the app asks.
      tester.view.physicalSize = const Size(1080, 1920);
      addTearDown(tester.view.resetPhysicalSize);
      final chrome = <MethodCall>[];
      // Whether full screen was still on the screen when the device was
      // asked to stand upright again.
      bool? uprightUnderFullscreen;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          chrome.add(call);
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            final ways = (call.arguments as List).cast<String>();
            if (ways.length == 1 && ways.single.contains('portraitUp')) {
              uprightUnderFullscreen = find
                  .byIcon(Icons.close_fullscreen)
                  .evaluate()
                  .isNotEmpty;
            }
            if (ways.every((way) => way.contains('landscape'))) {
              tester.view.physicalSize = const Size(1920, 1080);
            } else if (ways.every((way) => way.contains('portrait'))) {
              tester.view.physicalSize = const Size(1080, 1920);
            }
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      List<List<String>> turns() => [
        for (final call in chrome)
          if (call.method == 'SystemChrome.setPreferredOrientations')
            (call.arguments as List).cast<String>(),
      ];

      final player = await pumpPlayer(tester);
      await state(tester);
      final inline = platform.argumentsOf('setViewRect')['rect'];

      await tester.tap(find.byIcon(Icons.open_in_full));
      await tester.pumpAndSettle();

      // The page covers the screen, turned on its side, and shows the same
      // player.
      final screen = tester.view.physicalSize;
      expect(screen, const Size(1920, 1080));
      final full = (platform.argumentsOf('setViewRect')['rect']! as List)
          .cast<int>();
      expect(full[2] - full[0], screen.width);
      expect(full[3] - full[1], screen.height);
      expect(find.byIcon(Icons.open_in_full), findsNothing);

      await tester.tap(find.byIcon(Icons.close_fullscreen));
      await tester.pump();
      // The device is turned back while full screen is still there, so the
      // page under it is never drawn on its side.
      expect(uprightUnderFullscreen, isTrue);

      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close_fullscreen), findsNothing);
      expect(find.byIcon(Icons.open_in_full), findsOneWidget);
      expect(platform.argumentsOf('setViewRect')['rect'], inline);

      // Every orientation is let back once the phone is upright too.
      expect(platform.argumentsOf('waitDeviceTurn')['lying'], false);
      expect(turns(), [
        ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
        ['DeviceOrientation.portraitUp'],
        [for (final way in DeviceOrientation.values) '$way'],
      ]);
      await player.dispose();
    });

    testWidgets('seeks to where the bar is touched', (tester) async {
      final player = await pumpPlayer(tester);
      await state(tester);

      final bar = find.byType(NativePlayerSeekBarTrack);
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
