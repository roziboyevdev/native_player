import 'package:flutter/material.dart';
import 'package:native_player/native_player.dart';

/// The short videos of the feed.
const reels = [
  NativeMedia.network(
    'https://flutter.github.io/assets-for-api-docs/assets/videos/butterfly.mp4',
  ),
  NativeMedia.youtube('https://youtu.be/vk3qwOAOuSk', maxHeight: 720),
  NativeMedia.network(
    'https://flutter.github.io/assets-for-api-docs/assets/videos/bee.mp4',
  ),
  NativeMedia.network(
    'https://storage.googleapis.com/exoplayer-test-media-0/BigBuckBunny_320x180.mp4',
  ),
];

/// A vertical feed of short videos, one player for each page: the pages
/// next to the one on screen are loaded already, so a swipe shows the next
/// video at once.
class ReelsPage extends StatefulWidget {
  const ReelsPage({super.key});

  @override
  State<ReelsPage> createState() => _ReelsPageState();
}

class _ReelsPageState extends State<ReelsPage> {
  int _current = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    extendBodyBehindAppBar: true,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      title: const Text('Reels'),
    ),
    body: PageView.builder(
      scrollDirection: Axis.vertical,
      itemCount: reels.length,
      onPageChanged: (index) => setState(() => _current = index),
      itemBuilder: (context, index) =>
          _Reel(media: reels[index], active: index == _current),
    ),
  );
}

class _Reel extends StatefulWidget {
  const _Reel({required this.media, required this.active});

  final NativeMedia media;

  /// Whether this is the page on screen: only it plays.
  final bool active;

  @override
  State<_Reel> createState() => _ReelState();
}

class _ReelState extends State<_Reel> {
  final NativePlayer _player = NativePlayer();
  bool _liked = false;

  @override
  void initState() {
    super.initState();
    _player
      ..setLooping(true)
      ..open(widget.media, autoPlay: widget.active);
  }

  @override
  void didUpdateWidget(_Reel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _player.play();
    } else {
      _player
        ..pause()
        ..seek(Duration.zero);
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // Contained, like everywhere else: a wide video keeps its edges.
      // Give `fit: BoxFit.cover` to fill the screen with upright videos.
      NativePlayerView(player: _player),
      NativePlayerReelControls(
        player: _player,
        onDoubleTap: (_) => setState(() => _liked = true),
      ),
      // The app's own buttons and caption, over the controls.
      Positioned(
        right: 12,
        bottom: 96,
        child: Column(
          spacing: 20,
          children: [
            IconButton(
              iconSize: 34,
              color: _liked ? const Color(0xFFFF3040) : Colors.white,
              icon: Icon(_liked ? Icons.favorite : Icons.favorite_border),
              onPressed: () => setState(() => _liked = !_liked),
            ),
            const Icon(Icons.mode_comment_outlined, color: Colors.white),
            const Icon(Icons.send_outlined, color: Colors.white),
          ],
        ),
      ),
      Positioned(
        left: 16,
        right: 80,
        bottom: MediaQuery.paddingOf(context).bottom + 20,
        child: IgnorePointer(
          child: ValueListenableBuilder(
            valueListenable: _player,
            builder: (context, value, _) => Text(
              widget.media.metadata?.title ??
                  _player.media?.metadata?.title ??
                  widget.media.uri.split('/').last,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
