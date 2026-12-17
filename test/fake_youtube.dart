import 'dart:convert';
import 'dart:io';

import 'package:native_player/src/youtube/youtube_resolver.dart';

/// Stands in for YouTube: answers lookups with what a test tells it to.
class FakeYoutube {
  /// What each client is answered, by its `clientName`: one answer for
  /// every request, or a list of answers given out in turn (the last one
  /// again and again). A client that is not listed is told that it looks
  /// like a bot.
  final Map<String, Object> answers = {};

  /// The status that a request for the beginning of a file is answered
  /// with, and for anything further in. Negative: the connection fails.
  int fileStatus = 206;
  int fileRestStatus = 206;

  /// The requests that were made: `IOS`, `ANDROID_VR`… for lookups, `file`
  /// for a file, `hello` for a connection made ahead of time.
  final List<String> requests = [];

  /// The lookups among [requests].
  List<String> get lookups => [
    for (final request in requests)
      if (request != 'file' && request != 'hello') request,
  ];

  /// The `params` of each lookup, in order.
  final List<String?> params = [];

  /// Called before a lookup is answered; throw to act as a dead network.
  void Function()? onLookup;

  /// How long a lookup takes to be answered, by the order it was made in:
  /// the first, the second… None for those that are not listed.
  final List<Duration> delays = [];

  YoutubeResolver resolver({DateTime Function()? now}) => YoutubeResolver(
    fetch: _fetch,
    now: now,
    patience: const Duration(milliseconds: 60),
    pause: const Duration(milliseconds: 5),
    grace: const Duration(milliseconds: 20),
  );

  Future<({int status, String body})> _fetch(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    if (url.path == '/generate_204') {
      requests.add('hello');
      onLookup?.call();
      return (status: 204, body: '');
    }
    if (method == 'GET') {
      requests.add('file');
      final start = headers['Range'] == 'bytes=0-1';
      final status = start ? fileStatus : fileRestStatus;
      if (status < 0) throw const SocketException('connection lost');
      return (status: status, body: '');
    }
    final request = jsonDecode(body!) as Map<String, dynamic>;
    final context = request['context'] as Map<String, dynamic>;
    final client = (context['client'] as Map<String, dynamic>)['clientName'];
    requests.add(client as String);
    params.add(request['params'] as String?);
    final nth = requests.where((r) => r == client).length - 1;
    if (nth < delays.length) await Future<void>.delayed(delays[nth]);
    onLookup?.call();
    var answer =
        answers[client] ?? refused('Sign in to confirm you’re not a bot');
    if (answer is List) {
      answer = answer.length > 1
          ? answer.removeAt(0) as Object
          : answer.single as Object;
    }
    if (answer is int) return (status: answer, body: '');
    return (status: 200, body: jsonEncode(answer));
  }

  /// A video that plays. With [indexed], its separate picture and sound
  /// files say where the list of their fragments is, as YouTube's do.
  static Map<String, Object?> playable({
    bool hls = true,
    bool files = true,
    bool muxed = false,
    bool live = false,
    bool indexed = true,
    int expiresInSeconds = 21540,
    int seconds = 600,
  }) {
    final answer = _playable(
      hls: hls,
      files: files,
      muxed: muxed,
      live: live,
      expiresInSeconds: expiresInSeconds,
    );
    (answer['videoDetails']! as Map<String, Object?>)['lengthSeconds'] =
        '$seconds';
    final streams = answer['streamingData']! as Map<String, Object?>;
    if (indexed && files) {
      streams['adaptiveFormats'] = [
        for (final format in streams['adaptiveFormats']! as List)
          {
            ...format as Map<String, Object?>,
            'initRange': {'start': '0', 'end': '740'},
            'indexRange': {'start': '741', 'end': '2248'},
          },
      ];
    }
    return answer;
  }

  static Map<String, Object?> _playable({
    required bool hls,
    required bool files,
    required bool muxed,
    required bool live,
    required int expiresInSeconds,
  }) => {
    'playabilityStatus': {'status': 'OK'},
    'videoDetails': <String, Object?>{
      'title': 'A video',
      'author': 'A channel',
      'isLive': live,
      'thumbnail': {
        'thumbnails': [
          {'url': 'https://i.ytimg.com/small.jpg'},
          {'url': 'https://i.ytimg.com/large.jpg'},
        ],
      },
    },
    'streamingData': {
      'expiresInSeconds': '$expiresInSeconds',
      if (hls) 'hlsManifestUrl': 'https://manifest.googlevideo.com/master.m3u8',
      if (muxed)
        'formats': [
          _format(18, 'video/mp4; codecs="avc1.42001E, mp4a.40.2"', 640, 360),
        ],
      if (files)
        'adaptiveFormats': [
          _format(137, 'video/mp4; codecs="avc1.640028"', 1920, 1080),
          _format(248, 'video/webm; codecs="vp9"', 1920, 1080),
          _format(298, 'video/mp4; codecs="avc1.4d4020"', 1280, 720, fps: 60),
          _format(136, 'video/mp4; codecs="avc1.4d401f"', 1280, 720),
          // A ciphered signature: cannot be opened as it is.
          {
            'itag': 135,
            'mimeType': 'video/mp4; codecs="avc1.4d401e"',
            'width': 854,
            'height': 480,
            'signatureCipher': 's=abc',
          },
          _format(134, 'video/mp4; codecs="avc1.4d401e"', 640, 360),
          _format(139, 'audio/mp4; codecs="mp4a.40.5"', 0, 0, bitrate: 48000),
          _format(140, 'audio/mp4; codecs="mp4a.40.2"', 0, 0, bitrate: 128000),
          // A louder copy and a dubbed track: neither is the original.
          {
            ..._format(
              140,
              'audio/mp4; codecs="mp4a.40.2"',
              0,
              0,
              bitrate: 130000,
            ),
            'url': 'https://files.googlevideo.com/140-drc',
            'isDrc': true,
          },
          {
            ..._format(
              140,
              'audio/mp4; codecs="mp4a.40.2"',
              0,
              0,
              bitrate: 140000,
            ),
            'url': 'https://files.googlevideo.com/140-dubbed',
            'audioTrack': {'audioIsDefault': false},
          },
          _format(251, 'audio/webm; codecs="opus"', 0, 0, bitrate: 160000),
        ],
    },
  };

  /// A video that YouTube will not hand out, and why.
  static Map<String, Object?> refused(
    String reason, {
    String status = 'LOGIN_REQUIRED',
  }) => {
    'playabilityStatus': {'status': status, 'reason': reason},
  };

  static Map<String, Object?> _format(
    int itag,
    String mimeType,
    int width,
    int height, {
    int fps = 30,
    int bitrate = 1000000,
  }) => {
    'itag': itag,
    'mimeType': mimeType,
    'url': 'https://files.googlevideo.com/$itag${fps > 30 ? '-$fps' : ''}',
    'bitrate': bitrate,
    if (width > 0) ...{
      'width': width,
      'height': height,
      'fps': fps,
      'qualityLabel': '${height}p${fps > 30 ? fps : ''}',
    },
  };
}
