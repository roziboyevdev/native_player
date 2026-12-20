import '../chunk_proxy.dart';
import '../native_player_tracks.dart';

/// One set of captions of a YouTube video.
class YoutubeCaption {
  /// Creates a set of captions.
  const YoutubeCaption({
    required this.url,
    required this.language,
    this.name,
    this.isAuto = false,
  });

  /// Where the text is handed out.
  final String url;

  /// The language, as in `en`.
  final String language;

  /// What YouTube calls the track: "English", "English (auto-generated)".
  final String? name;

  /// Whether the text was made by speech recognition.
  final bool isAuto;
}

/// Where the parts of a file that is cut into fragments are: its header
/// in the bytes up to [initEnd], and the list of its fragments in the bytes
/// from [start] to [end].
class YoutubeIndex {
  /// Creates the place of an index.
  const YoutubeIndex({
    required this.initEnd,
    required this.start,
    required this.end,
  });

  /// The last byte of the header.
  final int initEnd;

  /// The first byte of the list of fragments.
  final int start;

  /// The last byte of the list of fragments.
  final int end;
}

/// One resolution of a YouTube video that is served as a plain file.
class YoutubeQuality {
  /// Creates a quality.
  const YoutubeQuality({
    required this.height,
    required this.url,
    this.hasAudio = false,
    this.index,
    this.bitrate = 0,
    this.codecs,
    this.width,
    this.frameHeight,
    this.frameRate,
  });

  /// The short side of the picture: 720 for 1280×720 and for 720×1280.
  final int height;

  /// Where the file is.
  final String url;

  /// Whether the file carries the sound too. Otherwise it is joined with
  /// [YoutubeStreams.audioUrl].
  final bool hasAudio;

  /// Where the file's fragments are listed, when it is cut into fragments.
  final YoutubeIndex? index;

  /// Bits a second, at most.
  final int bitrate;

  /// The codec, as in `avc1.4d401f`.
  final String? codecs;

  /// The picture's width and height in pixels.
  final int? width;
  final int? frameHeight;

  /// Frames a second.
  final int? frameRate;
}

/// How a set of streams is handed to the native player.
enum YoutubeRoute {
  /// The adaptive HLS manifest: the player picks and switches the quality.
  hls,

  /// A file (with a separate audio file when it has no sound of its own),
  /// requested in small ranges.
  progressive,
}

/// Everything YouTube handed out for one video.
class YoutubeStreams {
  /// Creates a set of streams.
  const YoutubeStreams({
    required this.videoId,
    required this.client,
    required this.expiresAt,
    this.hlsUrl,
    this.qualities = const [],
    this.audioUrl,
    this.audioIndex,
    this.audioBitrate = 0,
    this.audioCodecs,
    this.title,
    this.author,
    this.artworkUrl,
    this.duration,
    this.isLive = false,
    this.isLimited = false,
    this.chapters = const [],
    this.captions = const [],
  });

  /// The id of the video.
  final String videoId;

  /// The name of the client YouTube answered.
  final String client;

  /// The URLs are signed and stop working at this time.
  final DateTime expiresAt;

  /// The adaptive manifest, when YouTube offered one.
  final String? hlsUrl;

  /// The files, best first.
  final List<YoutubeQuality> qualities;

  /// The sound of the qualities that have none of their own.
  final String? audioUrl;

  /// Where the fragments of the sound are listed, its bits a second and
  /// its codec.
  final YoutubeIndex? audioIndex;
  final int audioBitrate;
  final String? audioCodecs;

  /// The title of the video.
  final String? title;

  /// The channel.
  final String? author;

  /// The largest thumbnail.
  final String? artworkUrl;

  /// The length of the video, when YouTube states it.
  final Duration? duration;

  /// Whether the video is a live broadcast.
  final bool isLive;

  /// Whether only the beginning of the files can be read (about the first
  /// minute); the rest is refused. All there is to a short video, and a
  /// start for a long one: when the player reaches the refused part, the
  /// video is looked up again.
  final bool isLimited;

  /// The chapters the description of the video lists.
  final List<NativePlayerChapter> chapters;

  /// The captions of the video, as YouTube lists them.
  final List<YoutubeCaption> captions;

  /// These streams, marked as [isLimited] and kept until [expiresAt].
  YoutubeStreams asLimited({required DateTime expiresAt}) => YoutubeStreams(
    videoId: videoId,
    client: client,
    expiresAt: expiresAt,
    duration: duration,
    hlsUrl: hlsUrl,
    qualities: qualities,
    audioUrl: audioUrl,
    audioIndex: audioIndex,
    audioBitrate: audioBitrate,
    audioCodecs: audioCodecs,
    title: title,
    author: author,
    artworkUrl: artworkUrl,
    isLive: isLive,
    isLimited: true,
    chapters: chapters,
    captions: captions,
  );

  /// Whether a file can be played.
  bool get hasProgressive => qualities.isNotEmpty;

  /// The ways these streams can be played, best first.
  List<YoutubeRoute> get routes => [
    if (hlsUrl != null) YoutubeRoute.hls,
    if (hasProgressive) YoutubeRoute.progressive,
  ];

  /// Whether the URLs can still be opened at [now].
  bool isFreshAt(DateTime now) => now.isBefore(expiresAt);

  /// The best file not above [maxHeight]; the smallest one when all are
  /// above it. Null without files.
  YoutubeQuality? pick(int maxHeight) {
    if (qualities.isEmpty) return null;
    for (final quality in qualities) {
      if (quality.height <= maxHeight) return quality;
    }
    return qualities.last;
  }

  /// The files that the iOS proxy plays as one HLS stream, for a picture
  /// not above [maxHeight]: the videos, a light one first, so the first
  /// picture comes quickly, and the sound. Null when the files are not cut
  /// into fragments, or the best of them has sound of its own.
  ({List<ChunkedTrack> videos, ChunkedTrack audio})? hlsTracks(int maxHeight) {
    final best = pick(maxHeight);
    if (best == null || best.hasAudio) return null;
    final adaptive = this.adaptive(maxHeight);
    if (adaptive.isEmpty) return null;
    final first = adaptive.firstWhere(
      (q) => q.height <= 480,
      orElse: () => adaptive.last,
    );
    return (
      videos: [
        for (final q in [first, ...adaptive.where((q) => q != first)])
          ChunkedTrack(
            url: q.url,
            initEnd: q.index!.initEnd,
            indexStart: q.index!.start,
            indexEnd: q.index!.end,
            bitrate: q.bitrate,
            codecs: q.codecs,
            width: q.width,
            height: q.frameHeight,
            frameRate: q.frameRate,
          ),
      ],
      audio: ChunkedTrack(
        url: audioUrl!,
        initEnd: audioIndex!.initEnd,
        indexStart: audioIndex!.start,
        indexEnd: audioIndex!.end,
        bitrate: audioBitrate,
        codecs: audioCodecs,
      ),
    );
  }

  /// The files that can be played as one adaptive stream, switching between
  /// them as the connection allows: those cut into fragments, without sound
  /// of their own and not above [maxHeight] (the smallest one when all are
  /// above it), best first. Empty when the sound is not cut the same way.
  List<YoutubeQuality> adaptive(int maxHeight) {
    if (audioUrl == null || audioIndex == null) return const [];
    final cut = [
      for (final quality in qualities)
        if (!quality.hasAudio && quality.index != null) quality,
    ];
    final fitting = [
      for (final quality in cut)
        if (quality.height <= maxHeight) quality,
    ];
    if (fitting.isNotEmpty || cut.isEmpty) return fitting;
    return [cut.last];
  }
}

/// Why no streams could be had.
enum YoutubeFailure {
  /// The video does not exist, is private or cannot be played outside
  /// YouTube. Asking again will not help.
  unavailable,

  /// YouTube refused to hand out streams to this device or network.
  blocked,

  /// YouTube could not be reached.
  network,
}

/// The answer to a lookup: [streams], or why there are none.
class YoutubeLookup {
  /// A lookup that found streams.
  const YoutubeLookup.found(YoutubeStreams this.streams)
    : failure = null,
      reason = null;

  /// A lookup that found nothing.
  const YoutubeLookup.failed(YoutubeFailure this.failure, [this.reason])
    : streams = null;

  /// The streams, when there are any.
  final YoutubeStreams? streams;

  /// Why there are none.
  final YoutubeFailure? failure;

  /// What YouTube said, for logs.
  final String? reason;
}
