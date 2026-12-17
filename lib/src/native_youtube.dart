import 'dart:async';

import 'package:flutter/foundation.dart';

import 'chunk_proxy.dart';
import 'youtube/youtube_resolver.dart';

/// Helpers around `NativeMedia.youtube`.
abstract final class NativeYoutube {
  static final _id = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static const _pathPrefixes = {'shorts', 'embed', 'live', 'v', 'e'};

  /// The id of the video that [video] names: an id itself, or a link such
  /// as `https://youtu.be/aqz-KE-bpKQ?t=3`,
  /// `https://www.youtube.com/watch?v=aqz-KE-bpKQ` or
  /// `https://youtube.com/shorts/aqz-KE-bpKQ`. Null when it names none.
  static String? videoId(String video) {
    final text = video.trim();
    if (_id.hasMatch(text)) return text;
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    String? candidate;
    if (host == 'youtu.be') {
      candidate = segments.firstOrNull;
    } else if (host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtube-nocookie.com' ||
        host.endsWith('.youtube-nocookie.com')) {
      candidate =
          uri.queryParameters['v'] ??
          (segments.length >= 2 && _pathPrefixes.contains(segments.first)
              ? segments[1]
              : null);
    }
    return candidate != null && _id.hasMatch(candidate) ? candidate : null;
  }

  /// False while YouTube is refusing this device or cannot be reached: for a
  /// short while after several videos in a row failed, a
  /// `NativeMedia.youtube` fails at once instead of making the user wait.
  static bool get isAvailable => YoutubeResolver.instance.available;

  /// Looks the streams of [video] up ahead of time, so that opening it later
  /// starts without that wait: for the next video of a feed, for example.
  /// Answers whether the video can be played.
  static Future<bool> prefetch(String video) async {
    final id = videoId(video);
    if (id == null) return false;
    _startProxy();
    final lookup = await YoutubeResolver.instance.lookup(id);
    return lookup.streams != null;
  }

  /// Gets ready for the first YouTube video before it is known which one
  /// that will be: connects to YouTube, so that the video does not wait
  /// for that. Call it when a screen with YouTube videos is about to open,
  /// or when the app starts. Never throws.
  static Future<void> warmUp() {
    _startProxy();
    return YoutubeResolver.instance.warmUp();
  }

  /// On iOS the files of a video are played through a local server.
  static void _startProxy() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    unawaited(ChunkProxyHost.instance.warmUp());
  }
}
