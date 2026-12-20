## 0.4.4

YouTube videos start sooner.

* iOS: the loopback proxy reads ahead of AVPlayer. The header and the list
  of fragments of a file now come in one request instead of two, and the
  first ten seconds of the sound and of the first video are read as soon as
  the stream is opened, from where it starts. AVPlayer's requests for them,
  which it makes one after the other, are answered from memory instead of
  waiting for a round trip upstream each. At most 2 MB a file is read
  ahead, and 24 MB for all of them; what could not be read ahead is read
  when the player asks for it, as before.
* iOS: `NativeYoutube.prefetch` also reads the first few kilobytes of the
  files the video will be played from, which connects to their server
  ahead of time. It takes the `maxHeight` the video will be opened with,
  for one below 480.
* iOS: the proxy keeps its connections to YouTube for a minute instead of
  fifteen seconds; the next video usually comes from the same server.
* iOS: an adaptive stream starts with the light resolution it lists first
  (`startsOnFirstEligibleVariant`), not with one guessed from the network.
* iOS: the position is reported as soon as the picture moves after playback
  starts, instead of up to a quarter of a second later, at the next of the
  four reports a second.
* Android: playback starts once one second of the media has been read
  instead of two and a half. After a stall it still waits for five
  seconds, as before, so a slow network does not stop it again and again.
* The example has a start-up timing harness:
  `integration_test/startup_timing_test.dart`.

## 0.4.3

* Keeps `package:flutter/material.dart`, which the latest Flutter marks
  deprecated in favour of `package:material_ui`: the widgets of the new
  package are other classes, and the controls would no longer see the theme
  and localizations of the apps that have not moved yet. The deprecation
  notice is silenced until they have.

## 0.4.2

* README: the pictures are linked by their full address, so pub.dev shows
  them too.

## 0.4.1

* README: pictures of the player — every part of the controls with the name
  of its setting, full screen, contain and cover, the reels controls, the
  chapters, quality and subtitles — and the same pictures on pub.dev.
* Full screen: the "Zoomed to fill" / "Original" note shows at the top, clear
  of the play button.

## 0.4.0

New controls, laid out the way the big video apps do it.

* `NativePlayerControls` has a new look: round buttons on dark discs, the
  time in a pill, and a seek bar along the bottom edge of the picture that
  stays as a thin line while the rest is hidden and grows while it is
  dragged, with the time (and the chapter) shown above it.
* Full screen: a button at the bottom right opens the picture on a page of
  its own, turned to the shape of the video, with the system bars hidden.
  `showFullscreenButton`, `orientationsAfterFullscreen`.
* A double tap on the left or right side skips by `skipDuration`; more taps
  go on from there.
* `chapters`: the seek bar is split where they begin and the one that plays
  is named next to the time.
* `onPrevious` / `onNext` turn the buttons around play / pause into
  "previous" and "next"; `onBack` adds an arrow at the top left; `actions`
  adds your own buttons at the top right; `title` / `subtitle` are shown in
  full screen.
* A menu of quality, speed, subtitles and loop behind a button at the top
  right (`showSettingsButton`, `settings`, `speeds`). The picture-in-picture
  button moved there too.
* A tap hides the controls while the video is paused as well.

Chapters, quality and subtitles, and a player whose every part can be yours.

* Chapters: `NativeMedia(chapters: …)`, `value.chapters`, `value.chapter`,
  `player.seekToChapter`. A YouTube video brings its own, read from the
  timestamps of its description.
* Quality: `value.qualities` lists the resolutions of an adaptive stream
  (HLS, DASH, YouTube), `player.setQuality` plays one of them, or the one
  that suits the connection again with null. On iOS the chosen resolution is
  the best one allowed, not a fixed one.
* Subtitles: `value.subtitleTracks`, `player.setSubtitleTrack`,
  `value.subtitleText`. They are the tracks of the stream itself, the
  captions of a YouTube video, and WebVTT / SubRip files given with
  `NativeMedia(subtitles: [NativeSubtitle(…)])`. The text is drawn by
  Flutter: by the controls, or by the new `NativePlayerSubtitles`. The
  chosen language stays on for the next media.
* The seek bar is a widget of its own, `NativePlayerSeekBar`, with a
  `NativePlayerSeekBarStyle` (colors, thickness, thumb, gaps, roundness).
  The controls take `seekBarStyle`, or a `seekBarBuilder` that draws a bar
  of your own.
* The menus are widgets too, to put in a bottom sheet, a dialog or anywhere
  else: `NativePlayerSettings`, `NativePlayerQualityPicker`,
  `NativePlayerSpeedPicker`, `NativePlayerSubtitlePicker`,
  `NativePlayerChapterList`. Each has a `show` that opens it in a bottom
  sheet. `onSettings` and `onChapters` on the controls replace the bundled
  sheets with yours.
* `NativePlayerLabels` translates the words of the controls and the menus.
* Every part of `NativePlayerControls` can be switched off:
  `showSkipButtons`, `showTime`, `showChapterTitle`, `showSeekBar`,
  `doubleTapToSkip` join the `show…Button` switches, so play / pause can
  stand alone.
* Leaving full screen turns the full-screen page itself upright before it
  goes, so the page under it is never seen on its side, and lets every
  orientation back only once the phone itself is held upright (no more
  turning straight back to the side while it still lies in the hand). The
  back button and gesture leave the same way.
* Full screen opens with `fullscreenFit` (contain by default); a pinch
  there switches between the whole picture and a filled screen
  (`pinchToZoom`), with translatable `zoomedToFill` / `original` notes.
* `NativePlayerReelControls`, for feeds of short videos: a tap pauses, a
  resting finger plays at 2×, a double tap likes with a heart, a thin
  progress line on the bottom edge.
* The chapter named next to the time opens the list of chapters.
* **Changed:** `NativePlayerControls.chapters` left empty now shows the
  chapters of the media. `showSpeedButton` is deprecated in favor of
  `showSettingsButton`.
* **Changed:** `accentColor` is red by default (it was white).
* Several `NativePlayerView`s of one player: the one built last has the
  picture, and when it goes the picture returns to the view before it. On
  iOS the first view stayed empty before.

## 0.3.0

YouTube videos start sooner and play to their end in the native player on
networks where 0.2.0 fell back to `youtube_blocked` after about a minute.

* The streams are asked for the way YouTube's own apps ask for a video that
  plays in a feed. Asked plainly, YouTube had begun to hand out only the
  first minute of a video and no adaptive stream.
* The lookup is sent twice at once and the first good answer is taken; a
  connection that does not answer is tried once more instead of failing the
  video. A network failure no longer switches YouTube off for two minutes
  (`NativeYoutube.isAvailable`): twenty seconds, and only blocks count for
  the longer pause.
* The video's files are played first, as one adaptive stream: on Android
  with a DASH manifest made up on the device, on iOS as before through the
  loopback server. They show the first picture sooner than YouTube's HLS
  manifest, which is now the second way.
* Streams that YouTube hands out and then refuses are found out in the
  background and replaced before the player has failed at them.
* When only the beginning of a video is handed out, it is played at once
  and the rest is asked for meanwhile. If it cannot be had, the player stops
  where the beginning ends with `youtube_blocked` and keeps
  `value.position`, so an embedded player can continue from there. On iOS
  the loopback server no longer makes AVPlayer rewind and replay at that
  point.
* `NativeYoutube.warmUp()`: connects to YouTube (and starts the loopback
  server on iOS) before the first video is opened. `NativeYoutube.prefetch`
  starts that server too.
* Android: a file range that YouTube refuses is asked for again in smaller
  pieces, so the part that is handed out is played to its end.

## 0.2.0

* `NativeMedia.youtube`: YouTube videos played by the native player itself,
  with picture-in-picture, background playback and system controls. Takes a
  link of any kind or a video id, and a `maxHeight`.
  * Plays YouTube's adaptive stream when it offers one; otherwise the video's
    files, fetched in small ranges (YouTube refuses large ones): inside
    ExoPlayer on Android, and on iOS through a loopback server that presents
    the files to AVPlayer as one adaptive stream.
  * A way of playing that fails half-way is replaced by the next one, or by
    a new answer from YouTube, at the same position and without an error.
  * `NativeYoutube.prefetch`, `NativeYoutube.isAvailable` and
    `NativeYoutube.videoId`.
  * New error codes `youtube_unavailable`, `youtube_blocked` and
    `youtube_network` (`NativePlayerError.isYoutube`): the moment to fall
    back to YouTube's embedded player, as the example app does.
* iOS: add `NSAllowsLocalNetworking` to `Info.plist` to play YouTube videos
  (see the README).

## 0.1.1

* iOS: a video-only stream joined with a separate audio stream no longer runs
  for twice its length when both are fragmented MP4 files that state their
  duration up front (DASH streams). The video used to stand still for its
  whole length again before it completed.

## 0.1.0

Initial release.

* `NativePlayer`: AVPlayer on iOS, Media3 ExoPlayer on Android.
* Picture-in-picture on both platforms, entered automatically or on request,
  switchable at runtime. The same native player continues in the window and
  back in the app, without a pause or reload.
* Background playback, switchable at runtime.
* System media controls: lock screen, Control Center, Android media
  notification, headset buttons, optional next / previous.
* Network (MP4, HLS; DASH on Android), file and asset media, HTTP headers, and
  a video-only stream joined with a separate audio stream.
* `NativePlayerView` and ready-made `NativePlayerControls`.
