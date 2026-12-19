import 'dart:async';

import 'package:flutter/material.dart';
import 'package:native_player/native_player.dart';

import 'reels_page.dart';
import 'youtube_embed.dart';

void main() => runApp(const ExampleApp());

/// The media the example plays, in order.
const playlist = [
  NativeMedia.network(
    'https://storage.googleapis.com/exoplayer-test-media-0/BigBuckBunny_320x180.mp4',
    metadata: NativeMediaMetadata(
      title: 'Big Buck Bunny',
      artist: 'Blender Foundation',
    ),
    // The parts of the video: the seek bar is split where they begin.
    chapters: bunnyChapters,
  ),
  // A stream with several resolutions and subtitles of its own.
  NativeMedia.network(
    'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8',
    metadata: NativeMediaMetadata(
      title: 'Bip-Bop (HLS, subtitles)',
      artist: 'Apple test streams',
    ),
  ),
  NativeMedia.network(
    'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
    metadata: NativeMediaMetadata(
      title: 'Big Buck Bunny (HLS)',
      artist: 'Mux test streams',
    ),
  ),
  NativeMedia.network(
    'https://flutter.github.io/assets-for-api-docs/assets/videos/bee.mp4',
    metadata: NativeMediaMetadata(title: 'Bee', artist: 'Flutter'),
  ),
  // YouTube, played by the same native player: no web view.
  NativeMedia.youtube(
    'https://youtu.be/aqz-KE-bpKQ',
    metadata: NativeMediaMetadata(
      title: 'Big Buck Bunny (YouTube)',
      artist: 'Blender',
    ),
  ),
  // A short one, with the title and channel YouTube gives it.
  NativeMedia.youtube('https://www.youtube.com/watch?v=jNQXAC9IVRw'),
  // Chapters from its description, captions in twenty languages, and
  // resolutions up to the `maxHeight` asked for.
  NativeMedia.youtube('https://youtu.be/vk3qwOAOuSk'),
  // A long one: its chapters come from its description, its captions from
  // YouTube.
  NativeMedia.youtube('https://youtu.be/rfscVS0vtbw'),
];

/// The parts of the first video.
const bunnyChapters = [
  NativePlayerChapter(start: Duration.zero, title: 'The meadow'),
  NativePlayerChapter(
    start: Duration(minutes: 1, seconds: 30),
    title: 'Trouble',
  ),
  NativePlayerChapter(start: Duration(minutes: 4), title: 'The plan'),
  NativePlayerChapter(
    start: Duration(minutes: 7, seconds: 30),
    title: 'Revenge',
  ),
];

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'native_player',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.teal),
    darkTheme: ThemeData(
      colorSchemeSeed: Colors.teal,
      brightness: Brightness.dark,
    ),
    home: const PlayerPage(),
  );
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  final NativePlayer _player = NativePlayer(
    pictureInPicture: true,
    backgroundPlayback: true,
  );
  late final StreamSubscription<NativePlayerEvent> _events;

  /// The words of the menus; translate them here.
  static const labels = NativePlayerLabels();

  int _index = 0;
  String _lastEvent = '—';

  @override
  void initState() {
    super.initState();
    _events = _player.events.listen(_onEvent);
    _open(0, autoPlay: false);
  }

  @override
  void dispose() {
    _events.cancel();
    _player.dispose();
    super.dispose();
  }

  void _onEvent(NativePlayerEvent event) {
    setState(() => _lastEvent = event.toString());
    switch (event) {
      // The end of the media and the lock-screen "next" button do the same.
      case NativePlayerCompletedEvent() || NativePlayerSkipToNextEvent():
        if (_index + 1 < playlist.length) _open(_index + 1);
      case NativePlayerSkipToPreviousEvent():
        if (_index > 0) _open(_index - 1);
      case NativePlayerErrorEvent() || NativePlayerPictureInPictureEvent():
        break;
    }
  }

  Future<void> _open(int index, {bool autoPlay = true}) async {
    setState(() => _index = index);
    await _player.open(playlist[index], autoPlay: autoPlay);
    await _player.setSkipControls(
      next: index + 1 < playlist.length,
      previous: index > 0,
    );
  }

  /// YouTube's embedded player in a web view, for a YouTube video that the
  /// native player could not get (YouTube refused this device or network).
  /// The last resort: null whenever the native player can do the job.
  Widget? _embed(NativePlayerValue value) {
    final media = playlist[_index];
    final error = value.error;
    if (!media.isYoutube || error == null || !error.isYoutube) return null;
    // Without a connection the embedded player has nothing to show either.
    if (error.code == NativePlayerError.youtubeNetwork) return null;
    final id = NativeYoutube.videoId(media.uri);
    if (id == null) return null;
    // From where the native player got to: it keeps the position when
    // YouTube hands out only the beginning of a video.
    return YoutubeEmbed(
      key: ValueKey(id),
      videoId: id,
      startAt: value.position,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('native_player'),
        actions: [
          TextButton.icon(
            key: const ValueKey('reels'),
            icon: const Icon(Icons.video_library_outlined),
            label: const Text('Reels'),
            onPressed: () {
              _player.pause();
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ReelsPage()),
              );
            },
          ),
        ],
      ),
      body: ValueListenableBuilder<NativePlayerValue>(
        valueListenable: _player,
        builder: (context, value, _) => ListView(
          children: [
            AspectRatio(
              aspectRatio: value.aspectRatio,
              child:
                  _embed(value) ??
                  Stack(
                    fit: StackFit.expand,
                    children: [
                      NativePlayerView(player: _player),
                      NativePlayerControls(
                        player: _player,
                        onPrevious: _index > 0 ? () => _open(_index - 1) : null,
                        onNext: _index + 1 < playlist.length
                            ? () => _open(_index + 1)
                            : null,
                      ),
                    ],
                  ),
            ),
            SwitchListTile(
              key: const ValueKey('background'),
              title: const Text('Background playback'),
              subtitle: const Text('Sound continues after leaving the app'),
              value: value.backgroundPlayback,
              onChanged: _player.setBackgroundPlayback,
            ),
            SwitchListTile(
              key: const ValueKey('pip'),
              title: const Text('Picture-in-picture'),
              value: value.pictureInPicture,
              onChanged: _player.setPictureInPicture,
            ),
            SwitchListTile(
              key: const ValueKey('autoPip'),
              title: const Text('Enter it when leaving the app'),
              value: value.autoEnterPictureInPicture,
              onChanged: value.pictureInPicture
                  ? (on) => _player.setPictureInPicture(true, autoEnter: on)
                  : null,
            ),
            // The same choices as in the menu of the controls, each put
            // where this page wants it.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.tune, size: 18),
                    label: Text(labels.qualityName(value)),
                    onPressed: value.qualities.isEmpty
                        ? null
                        : () => NativePlayerQualityPicker.show(
                            context,
                            _player,
                            labels: labels,
                          ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.slow_motion_video, size: 18),
                    label: Text(labels.speedName(value.speed)),
                    onPressed: () => NativePlayerSpeedPicker.show(
                      context,
                      _player,
                      labels: labels,
                    ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.closed_caption_outlined, size: 18),
                    label: Text(
                      value.subtitleTrack == null
                          ? labels.subtitles
                          : labels.subtitleName(value.subtitleTrack!),
                    ),
                    // In a dialog, to show that the lists go anywhere.
                    onPressed: value.subtitleTracks.isEmpty
                        ? null
                        : () => showDialog<void>(
                            context: context,
                            builder: (context) => Dialog(
                              clipBehavior: Clip.antiAlias,
                              child: NativePlayerSubtitlePicker(
                                player: _player,
                                labels: labels,
                                onSelected: (_) => Navigator.pop(context),
                              ),
                            ),
                          ),
                  ),
                  FilterChip(
                    avatar: const Icon(Icons.repeat, size: 18),
                    showCheckmark: false,
                    label: Text(labels.loop),
                    selected: value.isLooping,
                    onSelected: _player.setLooping,
                  ),
                ],
              ),
            ),
            if (value.chapters.isNotEmpty)
              ExpansionTile(
                leading: const Icon(Icons.list),
                title: Text(labels.chapters),
                subtitle: Text(value.chapter?.title ?? ''),
                children: [
                  SizedBox(
                    height: 220,
                    child: NativePlayerChapterList(
                      player: _player,
                      shrinkWrap: false,
                    ),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: FilledButton.tonalIcon(
                key: const ValueKey('enterPip'),
                onPressed: value.isPictureInPictureAvailable
                    ? _player.enterPictureInPicture
                    : null,
                icon: const Icon(Icons.picture_in_picture_alt),
                label: const Text('Enter picture-in-picture'),
              ),
            ),
            const Divider(),
            for (final (index, media) in playlist.indexed)
              ListTile(
                key: ValueKey('media$index'),
                selected: index == _index,
                leading: Icon(
                  index == _index ? Icons.play_circle : Icons.movie_outlined,
                ),
                title: Text(media.metadata?.title ?? media.uri),
                subtitle: Text(media.metadata?.artist ?? ''),
                onTap: () => _open(index),
              ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                key: const ValueKey('state'),
                'status: ${value.status.name}\n'
                'playing: ${value.isPlaying}  buffering: ${value.isBuffering}\n'
                'position: ${value.position.inSeconds}s / '
                '${value.duration.inSeconds}s  '
                '(loaded ${value.buffered.inSeconds}s)\n'
                'size: ${value.size}\n'
                'qualities: ${value.qualities.map((q) => q.label).join(' ')}  '
                '(chosen: ${value.quality?.label ?? 'auto'})\n'
                'subtitles: ${value.subtitleTracks.length} tracks  '
                '(on: ${value.subtitleTrack?.name ?? 'off'})\n'
                'chapters: ${value.chapters.length}\n'
                'in picture-in-picture: ${value.isInPictureInPicture}  '
                '(available: ${value.isPictureInPictureAvailable})\n'
                'error: ${value.error}\n'
                'last event: $_lastEvent',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
