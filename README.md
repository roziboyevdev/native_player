# native_player

A Flutter video player that uses the platform's own engine — **AVPlayer** on
iOS, **Media3 ExoPlayer** on Android — with **picture-in-picture** and
**background playback** that you can each switch on and off at any time.

One native player does everything. The same player keeps running when the
video moves into the picture-in-picture window, when the app goes to the
background and when it comes back, so there is no second "shadow" player, no
handoff, and no pause, reload or jump at any of those points.

## Features

- Picture-in-picture on iOS and Android, entered automatically when the user
  leaves the app or on request, switchable at runtime.
- Background playback (Home, another app, a locked screen), switchable at
  runtime.
- Lock screen, Control Center, Android media notification, headset and
  Bluetooth controls, with title, artist and artwork, and optional
  next / previous buttons.
- Network (MP4, HLS; DASH and WebM on Android), file and Flutter asset media,
  with HTTP headers.
- A video-only stream joined with a separate audio stream, played in sync.
- Speed, volume, looping, seeking, buffered range, live streams, rotated
  video.
- Ready-made controls, or build your own from a single `ValueListenable`.
- Several players at once.

|                         | Android            | iOS    |
| ----------------------- | ------------------ | ------ |
| Minimum version         | 7.0 (API 24)       | 15.0   |
| Picture-in-picture      | 8.0 (API 26)       | yes¹   |
| Enters PiP on its own   | yes                | yes    |
| Background playback     | yes                | yes    |

¹ iPhone simulators have no picture-in-picture; use an iPad simulator or a
real device.

## Setup

### iOS

Add the `audio` background mode to `ios/Runner/Info.plist`. It is needed for
background playback **and** for picture-in-picture:

```xml
<key>UIBackgroundModes</key>
<array>
  <string>audio</string>
</array>
```

### Android

For picture-in-picture, mark the activity in
`android/app/src/main/AndroidManifest.xml`:

```xml
<activity
    android:name=".MainActivity"
    android:supportsPictureInPicture="true"
    ...>
```

Keep the `android:configChanges` that the Flutter template puts there
(`screenSize|smallestScreenSize|screenLayout|orientation`), so the activity is
not recreated when it shrinks into the window.

Nothing else is needed. The plugin's own manifest adds the `INTERNET`,
`WAKE_LOCK`, `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_MEDIA_PLAYBACK`
permissions and the media playback service used for background playback. When
you publish to Google Play, declare the *media playback* foreground service
type in the Play Console.

The media notification uses Media3's default small icon. To use your own, add
a drawable named `media3_notification_small_icon` to your app.

## Quick start

```dart
import 'package:flutter/material.dart';
import 'package:native_player/native_player.dart';

class VideoScreen extends StatefulWidget {
  const VideoScreen({super.key});

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  final player = NativePlayer(
    pictureInPicture: true,
    backgroundPlayback: true,
  );

  @override
  void initState() {
    super.initState();
    player.open(
      const NativeMedia.network(
        'https://example.com/video.m3u8',
        metadata: NativeMediaMetadata(title: 'My video', artist: 'Me'),
      ),
    );
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: player,
      builder: (context, value, child) =>
          AspectRatio(aspectRatio: value.aspectRatio, child: child),
      child: NativePlayerView(player: player, controls: true),
    );
  }
}
```

## Picture-in-picture and background playback

Both are off unless you turn them on, in the constructor or later:

```dart
await player.setBackgroundPlayback(true);
await player.setPictureInPicture(true);                    // enters on its own
await player.setPictureInPicture(true, autoEnter: false);  // only on request
await player.setPictureInPicture(false);

await player.enterPictureInPicture();
await player.exitPictureInPicture();
```

What happens when the user leaves the app while a video plays:

| `pictureInPicture` | `backgroundPlayback` | Result                                                        |
| ------------------ | -------------------- | ------------------------------------------------------------- |
| on                 | on                   | Continues in the PiP window                     |
| on                 | off                  | Continues in the PiP window                     |
| off                | on                   | The sound continues, with system media controls |
| off                | off                  | Pauses                                          |

Coming back to the app continues inline, without a pause. Closing the PiP
window with its ✕ button pauses the player. With `autoEnter` off, leaving the
app follows the two lower rows until you call `enterPictureInPicture()`.

`player.value.isPictureInPictureAvailable` says whether the window can be
opened right now (a video is loaded, the device supports it, the app is set
up for it), and `player.value.isInPictureInPicture` whether it is open.
`NativePlayer.isPictureInPictureSupported()` answers for the device and app
as a whole.

## State and events

`NativePlayer` is a `ValueListenable<NativePlayerValue>`:

```dart
ValueListenableBuilder(
  valueListenable: player,
  builder: (context, value, _) => Text(
    '${value.position} / ${value.duration}'
    '${value.isBuffering ? ' (buffering)' : ''}',
  ),
);
```

| Field                                         | Meaning                                              |
| --------------------------------------------- | ---------------------------------------------------- |
| `status`                                      | `idle`, `loading`, `ready`, `completed`, `error`     |
| `isPlaying`                                   | Playback is wanted (true while buffering too)        |
| `isBuffering`                                 | Waiting for data                                     |
| `position`, `duration`, `buffered`            | Timeline                                             |
| `speed`, `volume`, `isLooping`, `isLive`      | Playback settings and kind of media                  |
| `size`, `aspectRatio`, `rotationQuarterTurns` | The picture                                          |
| `error`                                       | Set while `status` is `error`                        |
| `backgroundPlayback`, `pictureInPicture`, `autoEnterPictureInPicture` | Your settings                |
| `isPictureInPictureAvailable`, `isInPictureInPicture` | The PiP window                               |

Things that happen once arrive through `player.events`:

```dart
player.events.listen((event) {
  switch (event) {
    case NativePlayerCompletedEvent():
      playNext();
    case NativePlayerErrorEvent(:final error):
      debugPrint('${error.code}: ${error.message}');
    case NativePlayerSkipToNextEvent():
      playNext();
    case NativePlayerSkipToPreviousEvent():
      playPrevious();
    case NativePlayerPictureInPictureEvent(:final change):
      // entered, restored (back in the app) or dismissed (closed, paused)
      debugPrint(change.name);
  }
});
```

## Controlling playback

```dart
await player.open(media, startAt: const Duration(seconds: 30), autoPlay: false);
await player.play();
await player.pause();
await player.playOrPause();
await player.seek(const Duration(minutes: 1));
await player.seekBy(const Duration(seconds: -10));
await player.setSpeed(1.5);
await player.setVolume(0.5);
await player.setLooping(true);
await player.retry();   // after an error, at the same position
await player.stop();    // unloads the media; the player can open another
await player.dispose();
```

Calling `open` again replaces the media in place — also while the video is in
the PiP window or playing in the background, which is how a playlist advances
there.

## Media

```dart
// Network, with headers and what the system controls show.
const NativeMedia.network(
  'https://example.com/video.mp4',
  headers: {'Authorization': 'Bearer …'},
  metadata: NativeMediaMetadata(
    title: 'Title',
    artist: 'Artist',
    album: 'Album',
    artworkUrl: 'https://example.com/cover.jpg',
  ),
);

// A video-only stream with its audio in a separate stream.
const NativeMedia.network(
  'https://example.com/video_only.mp4',
  audioUrl: 'https://example.com/audio.m4a',
);

// A file on the device, and an asset of the app.
const NativeMedia.file('/path/to/clip.mp4');
const NativeMedia.asset('assets/intro.mp4');
```

## System media controls

A playing player appears on the lock screen, in Control Center, in the Android
media notification and answers headset buttons. Add next / previous buttons
for a playlist and update the description whenever you like:

```dart
await player.setSkipControls(next: true, previous: true);
await player.updateMetadata(const NativeMediaMetadata(title: 'Episode 2'));
```

With several players, the one that started playing last owns the controls.

If another package (for example `audio_service`) already owns your app's media
session, create the player with `NativePlayer(systemControls: false)`. On
Android the plugin then starts no foreground service either, so keeping the
process alive in the background is up to that package.

## Your own controls

`NativePlayerView(controls: true)` draws the bundled `NativePlayerControls`.
For your own design leave `controls` off and stack widgets over the view:

```dart
Stack(
  children: [
    NativePlayerView(player: player),
    ValueListenableBuilder(
      valueListenable: player,
      builder: (context, value, _) => value.isInPictureInPicture
          ? const SizedBox.shrink()
          : IconButton(
              onPressed: player.playOrPause,
              icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
            ),
    ),
  ],
);
```

## Platform notes

- **Android picture-in-picture is the whole activity.** The system shrinks
  your app's window; `NativePlayerView` covers it with the picture for as long
  as it lasts, so the rest of your interface never shows in it. Set
  `fillWindowInPictureInPicture: false` to lay the window out yourself.
- On Android the app cannot close the system's window;
  `exitPictureInPicture()` brings the app back to the foreground instead.
- On Android the video enters picture-in-picture on its own only while a
  `NativePlayerView` shows it.
- On iOS the view is a platform view; `fit` supports `contain`, `cover` and
  `fill`.
- A player is shown by one `NativePlayerView` at a time.
- Not included yet: subtitles, audio / quality track selection, DRM, and
  playback caching.

## Example

The [example](example) app has a playlist, the bundled controls and switches
for every mode. Its `integration_test` folder runs the player on a device or
simulator:

```sh
cd example
flutter test integration_test
```
