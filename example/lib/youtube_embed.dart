import 'package:flutter/material.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

/// YouTube's own embedded player, in a web view.
///
/// The last resort: shown only for a video that `native_player` could not
/// get from YouTube (`NativePlayerError.isYoutube`). It has none of what the
/// native player offers: no picture-in-picture, no background playback, no
/// system controls.
class YoutubeEmbed extends StatefulWidget {
  const YoutubeEmbed({
    super.key,
    required this.videoId,
    this.startAt = Duration.zero,
  });

  /// The id of the video, as `NativeYoutube.videoId` gives it.
  final String videoId;

  /// Where the video starts: where the native player stopped, when it could
  /// play only the beginning of the video.
  final Duration startAt;

  @override
  State<YoutubeEmbed> createState() => _YoutubeEmbedState();
}

class _YoutubeEmbedState extends State<YoutubeEmbed> {
  late final YoutubePlayerController _controller =
      YoutubePlayerController.fromVideoId(
        videoId: widget.videoId,
        autoPlay: true,
        startSeconds: widget.startAt.inMilliseconds / 1000,
        params: const YoutubePlayerParams(
          playsInline: true,
          strictRelatedVideos: true,
          showFullscreenButton: false,
        ),
      );

  @override
  void dispose() {
    _controller.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => YoutubePlayer(
      controller: _controller,
      aspectRatio: box.maxWidth / box.maxHeight,
      backgroundColor: Colors.black,
    ),
  );
}
