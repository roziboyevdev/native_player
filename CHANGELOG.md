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
