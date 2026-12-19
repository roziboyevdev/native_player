# native_player

A Flutter video player that uses the platform's own engine — **AVPlayer** on
iOS, **Media3 ExoPlayer** on Android — with **picture-in-picture** and
**background playback** that you can each switch on and off at any time.

One native player does everything. The same player keeps running when the
video moves into the picture-in-picture window, when the app goes to the
background and when it comes back, so there is no second "shadow" player, no
handoff, and no pause, reload or jump at any of those points.

<p align="center">
  <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/hero.png" width="100%"
       alt="The player in full screen, in a page with its controls, its list of chapters, and a feed of short videos">
</p>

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
- YouTube videos played by the same native player, not in a web view — with
  picture-in-picture, background playback and system controls like any other
  video.
- Speed, volume, looping, seeking, buffered range, live streams, rotated
  video.
- Quality selection for adaptive streams, subtitles (tracks of the stream,
  YouTube captions, your own WebVTT / SubRip files) and chapters (yours, or
  the ones of a YouTube video).
- Ready-made controls whose every part can be restyled or replaced, the
  parts as widgets of their own (seek bar, settings menu, pickers, chapter
  list, subtitles), or your own controls from a single `ValueListenable`.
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

To play YouTube videos, also allow connections to the device itself:
AVPlayer reads YouTube's files through a small server inside the app (see
[YouTube](#youtube)):

```xml
<key>NSAppTransportSecurity</key>
<dict>
  <key>NSAllowsLocalNetworking</key>
  <true/>
</dict>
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

## YouTube

```dart
// A link of any kind (watch, youtu.be, shorts, embed, live) or a bare id.
await player.open(const NativeMedia.youtube('https://youtu.be/aqz-KE-bpKQ'));

// At most 720p, and your own description instead of YouTube's.
await player.open(
  const NativeMedia.youtube(
    'aqz-KE-bpKQ',
    maxHeight: 720,
    metadata: NativeMediaMetadata(title: 'Big Buck Bunny'),
  ),
);
```

The video is played by the native player itself, so everything above works
with it: picture-in-picture, background playback, system controls, your own
controls. Without `metadata`, the system controls show the video's own title,
channel and thumbnail. Nothing needs to be set up on Android; on iOS see
[Setup](#ios).

What happens when a YouTube video is opened:

1. The package asks YouTube for the video's streams (a few hundred
   milliseconds; the answer is kept until its links expire). It asks twice
   at once and takes the first good answer, so one slow connection does not
   hold the video up.
2. The video's **files** are played as one adaptive stream that switches the
   quality with the connection, up to `maxHeight`. They start soonest: a
   list of a kilobyte or two and the first fragments are all that is read
   before the first picture. YouTube refuses a file that is asked for in one
   piece, so it is fetched in small ranges: inside ExoPlayer on Android, and
   on iOS through a server on the device's loopback interface that presents
   the files to AVPlayer as an HLS stream.
3. YouTube's own **adaptive stream** (HLS) is the second way, and the only
   one for live broadcasts.
4. When a way of playing fails half-way (links expire during a long pause,
   YouTube withdraws a stream), the player silently takes the next one, or
   asks YouTube again, and continues at the same position. `value.status`
   goes back to `loading` for that moment; no error is reported.

For a feed, look the next video up ahead of time, so that opening it starts
without the first step, and connect to YouTube before the first video is
on screen:

```dart
// When the page with the videos opens.
unawaited(NativeYoutube.warmUp());

// For the video that comes next.
await NativeYoutube.prefetch('https://youtu.be/aqz-KE-bpKQ');
```

### When YouTube says no

YouTube decides per device and network what it hands out, and it changes its
mind without notice. When nothing can be played, the player ends in
`NativePlayerStatus.error` with one of these codes:

| `error.code`          | Meaning                                              |
| --------------------- | ---------------------------------------------------- |
| `youtube_unavailable` | The video does not exist, is private, or cannot be played outside YouTube. |
| `youtube_blocked`     | YouTube refused this device or network, or what it handed out could not be played. |
| `youtube_network`     | YouTube could not be reached.                        |

`error.isYoutube` is true for all three. That is the moment — and the only
one — to fall back to YouTube's own embedded player in a web view. The
package does not bundle one, so that apps which never need it do not carry a
web view; with
[`youtube_player_iframe`](https://pub.dev/packages/youtube_player_iframe) it
is a few lines:

```dart
ValueListenableBuilder(
  valueListenable: player,
  builder: (context, value, _) {
    final error = value.error;
    final id = NativeYoutube.videoId(link);
    if (error != null &&
        error.isYoutube &&
        error.code != NativePlayerError.youtubeNetwork &&
        id != null) {
      // The last resort: no picture-in-picture, no background playback.
      return YoutubeEmbed(videoId: id);
    }
    return NativePlayerView(player: player, controls: true);
  },
);
```

Now and then YouTube hands out only the beginning of a video (about a
minute). The player does not wait to find out: it plays that beginning at
once and asks for the rest meanwhile. If the rest cannot be had, the player
stops where the beginning ends with `youtube_blocked`, and `value.position`
stays there, so the embedded player can go on from the same second:

```dart
YoutubeEmbed(videoId: id, startAt: player.value.position);
```

`YoutubeEmbed` is in the example app
([youtube_embed.dart](example/lib/youtube_embed.dart)). After several videos
in a row were refused, `NativeYoutube.isAvailable` is false for a couple of
minutes and a YouTube video fails at once instead of making the user wait;
check it to go straight to the embedded player.

Playing YouTube videos outside its own player is subject to YouTube's terms
of service; whether your use is allowed is yours to check.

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

## Controls

`NativePlayerView(controls: true)` draws the bundled `NativePlayerControls`
over the picture, laid out the way the big video apps do it:

- play / pause in the middle, between skip back and forward;
- the time in a pill at the bottom left, full screen at the bottom right;
- a seek bar along the bottom edge of the picture, split into chapters, that
  stays as a thin line while the rest is hidden and grows while it is dragged;
- picture-in-picture, a subtitles button and a menu of quality, speed,
  subtitles and loop at the top right;
- the subtitles that are turned on, drawn over the picture;
- a double tap on the left or right side skips back or forward.

Each part, and the setting that changes it or switches it off:

<p align="center">
  <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/controls_map.png" width="100%"
       alt="The parts of NativePlayerControls with the names of their settings">
</p>

To set them up, leave `controls` off and stack them over the view:

```dart
Stack(
  fit: StackFit.expand,
  children: [
    NativePlayerView(player: player),
    NativePlayerControls(
      player: player,
      title: 'Big Buck Bunny',            // shown in full screen
      subtitle: 'Blender Foundation',
      onPrevious: playPrevious,           // "previous" / "next" instead of
      onNext: playNext,                   // the skip buttons
      onBack: () => Navigator.pop(context),
      actions: [IconButton(onPressed: share, icon: const Icon(Icons.share))],
      accentColor: Colors.red,
    ),
  ],
);
```

Full screen opens a page of its own, turns the device to the shape of the
video and hides the system bars. An app that is locked to an orientation
names it in `orientationsAfterFullscreen`. The menus and full screen need a
`Navigator` above the controls; `showSettingsButton`, `showSubtitleButton`,
`showFullscreenButton` and `showPictureInPictureButton` switch each button
off.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/fullscreen.png" width="400" alt="The controls in full screen">
      <br><sub>Full screen: the title on top, the chapter under the time</sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/fullscreen_settings.png" width="400" alt="The settings menu in full screen">
      <br><sub>The menu lists only what the video has; <code>onSettings</code> opens your own</sub>
    </td>
  </tr>
</table>

### Only what you need

Every part of the controls can be switched off. Play / pause alone:

```dart
NativePlayerControls(
  player: player,
  showSkipButtons: false,        // previous / next or skip back / forward
  showTime: false,
  showChapterTitle: false,
  showSeekBar: false,
  showSettingsButton: false,
  showSubtitleButton: false,
  showPictureInPictureButton: false,
  showFullscreenButton: false,
  doubleTapToSkip: false,
);
```

### Contain or cover

`NativePlayerView(fit: …)` decides how the picture fills its box:
`BoxFit.contain` (the default) shows all of it with black bars,
`BoxFit.cover` fills the box and crops the edges, `BoxFit.fill` stretches it.
Change it at any time with `setState`; the video goes on playing.

Full screen opens with `fullscreenFit` (`BoxFit.contain` unless you say
otherwise). There, spreading two fingers fills the screen and pinching them
together shows the whole picture again, with a short "Zoomed to fill" /
"Original" note (`labels.zoomedToFill`, `labels.original`). Turn it off with
`pinchToZoom: false`.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/fullscreen_contain.png" width="400" alt="The whole picture, with black bars">
      <br><sub><code>BoxFit.contain</code>, the default: the whole picture</sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/fullscreen_zoom.png" width="400" alt="The picture filling the screen after spreading two fingers">
      <br><sub>Two fingers spread apart: the screen is filled</sub>
    </td>
  </tr>
</table>

```dart
NativePlayerControls(
  player: player,
  fullscreenFit: BoxFit.contain, // the default
  pinchToZoom: true,             // the default
);
```

### Reels and shorts

A feed of short videos wants the picture alone. `NativePlayerReelControls`
does it the way the big apps do:

- a tap pauses and plays, with a play sign in the middle while paused;
- a finger resting on the picture plays at 2× until it is lifted
  (`holdSpeed`);
- a double tap calls `onDoubleTap` (a like) and pops a heart where it was;
- a thin progress line on the bottom edge that can be dragged;
- a spinner while it waits, a retry button when it fails.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/reels.png" width="240" alt="A heart after a double tap on a short video">
      <br><sub>A double tap: <code>onDoubleTap</code> and a heart</sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/reels_speed.png" width="240" alt="The 2× badge while a finger rests on the video">
      <br><sub>A finger resting on it: 2× (<code>holdSpeed</code>)</sub>
    </td>
  </tr>
</table>

```dart
final player = NativePlayer()..setLooping(true);

Stack(
  fit: StackFit.expand,
  children: [
    // Contained by default; `fit: BoxFit.cover` fills the screen
    // (good for upright videos, crops wide ones).
    NativePlayerView(player: player),
    NativePlayerReelControls(
      player: player,
      onDoubleTap: (_) => like(video),
    ),
    // Your own like / comment / share buttons and caption over it.
  ],
);
```

With `holdSpeed: null`, no `onDoubleTap` and `showProgress: false`, a tap
that plays and pauses is all there is. In a vertical `PageView` give each
page a player of its own and play only the one on screen; the example app
has such a feed.

### Make every part yours

| Part | How |
| --- | --- |
| Seek bar colors, thickness, thumb, gaps | `seekBarStyle: NativePlayerSeekBarStyle(...)` |
| A seek bar drawn by you | `seekBarBuilder: (context, bar) => ...` |
| Where the menu opens (dialog, side panel…) | `onSettings: () => ...` |
| What the menu lists | `settings: [NativePlayerSetting.quality, ...]`, `speeds: [...]` |
| Where the list of chapters opens | `onChapters: () => ...` |
| How subtitles look | `subtitleStyle`, `subtitleBuilder`, or `showSubtitles: false` |
| The words (translations) | `labels: NativePlayerLabels(quality: 'Sifat', ...)` |

```dart
NativePlayerControls(
  player: player,
  seekBarStyle: const NativePlayerSeekBarStyle(
    playedColor: Colors.amber,
    thumbColor: Colors.white,
    thickness: 4,
    barRadius: 2,
    chapterGap: 3,
  ),
  subtitleStyle: const TextStyle(color: Colors.yellow),
  labels: const NativePlayerLabels(quality: 'Sifat', speed: 'Tezlik'),
  // The menu in a dialog instead of the bundled bottom sheet.
  onSettings: () => showDialog(
    context: context,
    builder: (context) => Dialog(
      child: NativePlayerSettings(
        player: player,
        onDone: () => Navigator.pop(context),
      ),
    ),
  ),
);
```

A seek bar of your own gets everything it needs and reports drags back, so
the rest of the controls (the time under the finger, hiding) keeps working:

```dart
seekBarBuilder: (context, bar) => Slider(
  value: bar.progress,
  onChanged: (part) => bar.scrub(bar.duration * part),
  onChangeEnd: (_) => bar.scrubEnd(),
),
```

## Chapters, quality, subtitles, speed, loop

The player tells what the media offers and takes the choice; where and how
it is shown is up to you.

| | Read | Choose |
| --- | --- | --- |
| Chapters | `value.chapters`, `value.chapter`, `value.chapterAt(position)` | `player.seekToChapter(chapter)` |
| Quality | `value.qualities` (best first), `value.quality` (null: auto) | `player.setQuality(quality)` / `setQuality(null)` |
| Subtitles | `value.subtitleTracks`, `value.subtitleTrack`, `value.subtitleText` | `player.setSubtitleTrack(track)` / `setSubtitleTrack(null)` |
| Speed | `value.speed` | `player.setSpeed(1.5)` |
| Loop | `value.isLooping` | `player.setLooping(true)` |

<table>
  <tr>
    <td align="center" valign="top" width="33%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/chapters.png" width="240" alt="The list of chapters in a bottom sheet">
      <br><sub><code>NativePlayerChapterList</code>, opened by a tap on the chapter's name</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/quality.png" width="240" alt="The resolutions of an HLS stream">
      <br><sub><code>NativePlayerQualityPicker</code>, from a button of the page</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="https://raw.githubusercontent.com/roziboyevdev/native_player/main/doc/screenshots/subtitles.png" width="240" alt="A subtitle drawn over the picture">
      <br><sub>Subtitles of the stream, drawn by Flutter</sub>
    </td>
  </tr>
</table>

**Chapters** come with the media, or from YouTube: the timestamps in the
description of a video become its chapters by themselves.

```dart
NativeMedia.network(
  'https://example.com/movie.m3u8',
  chapters: const [
    NativePlayerChapter(start: Duration.zero, title: 'Opening'),
    NativePlayerChapter(start: Duration(minutes: 4), title: 'The plan'),
  ],
);
```

**Qualities** are the resolutions of an adaptive stream (HLS, DASH on
Android, YouTube), never above the media's `maxHeight`. A media that comes
in one resolution has none. On Android the chosen one is played whatever the
connection; on iOS it is the best one allowed, since AVPlayer still goes
lower when the connection cannot keep up.

**Subtitles** are the tracks of the stream itself, the captions of a YouTube
video, and files you give with the media (WebVTT or SubRip):

```dart
NativeMedia.network(
  'https://example.com/movie.mp4',
  subtitles: const [
    NativeSubtitle('https://example.com/movie.en.vtt', language: 'en'),
    NativeSubtitle('https://example.com/movie.uz.srt',
        language: 'uz', label: "O'zbekcha"),
  ],
);
```

The text is drawn by Flutter (`NativePlayerControls` does it, or
`NativePlayerSubtitles` in your own controls), so it looks the way your app
wants. The language that was chosen stays on for the next media that has it.

### Ready-made pieces, placed where you want

Every list is a plain widget that listens to the player. Put it in a bottom
sheet, a dialog, a drawer, next to the picture — or call its `show`, which
opens it in a bottom sheet that closes with the choice.

| Widget | What it is |
| --- | --- |
| `NativePlayerSettings` | Quality, speed, subtitles and loop in one menu |
| `NativePlayerQualityPicker` | The resolutions and "Auto" |
| `NativePlayerSpeedPicker` | The playback speeds |
| `NativePlayerSubtitlePicker` | The subtitle tracks and "Off" |
| `NativePlayerChapterList` | The chapters with their times; a tap goes there |
| `NativePlayerSeekBar` | The seek bar, on its own |
| `NativePlayerSubtitles` | The subtitle text over the picture |

```dart
// One line: the whole menu in a bottom sheet.
IconButton(
  icon: const Icon(Icons.settings),
  onPressed: () => NativePlayerSettings.show(context, player),
);

// Or a single list, wherever you like.
showModalBottomSheet(
  context: context,
  builder: (context) => NativePlayerQualityPicker(
    player: player,
    onSelected: (_) => Navigator.pop(context),
  ),
);

// The chapters as a panel under the picture.
Expanded(child: NativePlayerChapterList(player: player, shrinkWrap: false));
```

Or build the list yourself from the value:

```dart
ValueListenableBuilder(
  valueListenable: player,
  builder: (context, value, _) => Wrap(
    children: [
      ChoiceChip(
        label: const Text('Auto'),
        selected: value.quality == null,
        onSelected: (_) => player.setQuality(null),
      ),
      for (final quality in value.qualities)
        ChoiceChip(
          label: Text(quality.label),           // 1080p, 720p60…
          selected: value.quality == quality,
          onSelected: (_) => player.setQuality(quality),
        ),
    ],
  ),
);
```

## Your own controls

For your own design stack your widgets over the view instead, with as many
of the ready-made pieces as you want:

```dart
Stack(
  fit: StackFit.expand,
  children: [
    NativePlayerView(player: player),
    NativePlayerSubtitles(player: player),
    ValueListenableBuilder(
      valueListenable: player,
      builder: (context, value, _) => value.isInPictureInPicture
          ? const SizedBox.shrink()
          : Center(
              child: IconButton(
                onPressed: player.playOrPause,
                icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
              ),
            ),
    ),
    Align(
      alignment: Alignment.bottomCenter,
      child: NativePlayerSeekBar(
        player: player,
        style: const NativePlayerSeekBarStyle(playedColor: Colors.amber),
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
- A player is shown by one `NativePlayerView` at a time: the one built last.
  When it goes, the picture returns to the view before it.
- YouTube live broadcasts play from their adaptive stream only; videos that
  need a signed-in account (age-restricted, members-only) are reported as
  `youtube_unavailable`.
- Not included yet: audio track selection, DRM, and playback caching.

## Example

The [example](example) app has a playlist (YouTube videos among it), the
bundled controls, the quality, speed and subtitle pickers and the chapter
list on buttons of its own, switches for every mode, the embedded-player
fallback and a feed of short videos ("Reels" at the top). Every picture in
this README is taken from it.

Its `integration_test` folder runs the player on a device or simulator;
`youtube_test.dart` plays a real YouTube video in each of the ways above:

```sh
cd example
flutter test integration_test
```

<sub>The videos in the pictures: *Big Buck Bunny* © Blender Foundation,
[peach.blender.org](https://peach.blender.org), CC BY 3.0; Apple's "Bip-Bop"
HLS test stream; the butterfly from Flutter's
[sample videos](https://github.com/flutter/assets-for-api-docs).</sub>
