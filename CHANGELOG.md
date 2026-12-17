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
