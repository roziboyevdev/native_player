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
