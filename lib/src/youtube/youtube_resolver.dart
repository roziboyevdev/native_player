import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'youtube_streams.dart';

/// Sends one HTTP request and answers its status and body. Replaced in tests.
typedef YoutubeFetch = Future<({int status, String body})> Function(
  String method,
  Uri url, {
  Map<String, String> headers,
  String? body,
});

/// One of YouTube's own apps, as which the streams are asked for.
class _Client {
  const _Client({
    required this.name,
    required this.id,
    required this.version,
    required this.userAgent,
    required this.fields,
    this.offersManifest = false,
  });

  /// `clientName` of the request.
  final String name;

  /// The number YouTube knows the client by.
  final String id;
  final String version;
  final String userAgent;

  /// The rest of what the app says about itself.
  final Map<String, Object> fields;

  /// Whether YouTube hands this client the adaptive manifest. It does so
  /// only for some of the requests, at random; see [YoutubeResolver._rounds].
  final bool offersManifest;
}

/// Looks up the streams of YouTube videos, with no web view.
///
/// It asks the way YouTube's own apps do, which needs no page scraping and
/// no signature deciphering, so an answer takes a fraction of a second.
/// Answers are kept until their URLs expire, and lookups of the same video
/// that overlap share one request.
class YoutubeResolver {
  /// Creates a resolver. [fetch] and [now] are replaced in tests.
  YoutubeResolver({YoutubeFetch? fetch, DateTime Function()? now})
    : _fetch = fetch ?? send,
      _now = now ?? DateTime.now;

  /// The resolver every player shares, so that a video looked up for one is
  /// known to all.
  static YoutubeResolver instance = YoutubeResolver();

  final YoutubeFetch _fetch;
  final DateTime Function() _now;

  /// Tried in order until one answers. YouTube's bot check refuses clients
  /// by network and by day; the refusal of one is often not the refusal of
  /// the next. The one that answered moves to the front.
  final List<_Client> _clients = [
    // The only one that is given the adaptive HLS manifest.
    const _Client(
      name: 'IOS',
      id: '5',
      version: '20.10.4',
      userAgent:
          'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 '
          'like Mac OS X;)',
      fields: {
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'platform': 'MOBILE',
        'osName': 'IOS',
        'osVersion': '18.3.2.22D82',
      },
      offersManifest: true,
    ),
    const _Client(
      name: 'ANDROID_VR',
      id: '28',
      version: '1.62.27',
      userAgent:
          'com.google.android.apps.youtube.vr.oculus/1.62.27 (Linux; U; '
          'Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
      fields: {
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'androidSdkVersion': 32,
        'osName': 'Android',
        'osVersion': '12L',
      },
    ),
    const _Client(
      name: 'ANDROID',
      id: '3',
      version: '20.10.38',
      userAgent:
          'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
      fields: {'osName': 'Android', 'osVersion': '11'},
    ),
  ];

  static const _endpoint =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';
  static const _timeout = Duration(seconds: 6);

  /// YouTube answers the same request in one of two ways, at random: with
  /// the adaptive manifest and files that can be read whole, or without the
  /// manifest and with files of which only the first minute or so is handed
  /// out (the rest answers `403`). About every second answer is of the good
  /// kind, so a client that is offered the manifest is asked [_perRound]
  /// times at once, up to [_rounds] times, until a good answer comes.
  static const _rounds = 3;
  static const _perRound = 2;

  /// After this many videos in a row could not be looked up, lookups answer
  /// at once for [_cooldown] instead of making every video wait for
  /// requests that fail too.
  static const _blockAfter = 2;
  static const _cooldown = Duration(minutes: 2);

  final Map<String, YoutubeStreams> _streams = {};
  final Map<String, Future<YoutubeLookup>> _pending = {};
  int _misses = 0;
  DateTime? _blockedUntil;
  YoutubeFailure _blockedBy = YoutubeFailure.blocked;

  /// False while YouTube is refusing this device or cannot be reached.
  bool get available {
    final until = _blockedUntil;
    return until == null || !_now().isBefore(until);
  }

  /// The streams of the video with [id], from memory when they are still
  /// good.
  Future<YoutubeLookup> lookup(String id) {
    final cached = _streams[id];
    if (cached != null) {
      if (cached.isFreshAt(_now())) {
        return Future.value(YoutubeLookup.found(cached));
      }
      _streams.remove(id);
    }
    if (!available) {
      return Future.value(
        YoutubeLookup.failed(_blockedBy, 'YouTube refused the last lookups.'),
      );
    }
    // A block, not `=> _pending.remove(id)`: that would hand the pending
    // future back to `whenComplete`, which then waits for itself forever.
    return _pending[id] ??= _resolve(id).whenComplete(() {
      _pending.remove(id);
    });
  }

  /// Drops what is known about the video with [id], because its URLs turned
  /// out to be expired or refused. With [distrust], the client that handed
  /// them out is asked last from now on.
  void forget(String id, {bool distrust = false}) {
    final streams = _streams.remove(id);
    if (!distrust || streams == null) return;
    final index = _clients.indexWhere((c) => c.name == streams.client);
    if (index >= 0) _clients.add(_clients.removeAt(index));
  }

  Future<YoutubeLookup> _resolve(String id) async {
    var failure = YoutubeFailure.unavailable;
    String? reason;
    // Streams of which only the beginning can be read: better than nothing,
    // and all there is to a short video.
    YoutubeStreams? limited;
    clients:
    for (final client in [..._clients]) {
      final rounds = client.offersManifest ? _rounds : 1;
      rounds:
      for (var round = 0; round < rounds; round++) {
        final answers = await Future.wait([
          for (var i = 0; i < (client.offersManifest ? _perRound : 1); i++)
            _ask(client, id),
        ]);
        final offered = [
          for (final answer in answers)
            if (answer.streams != null) answer.streams!,
        ];
        if (offered.isEmpty) {
          reason ??= answers.first.reason;
          if (answers.every((a) => a.unreachable)) {
            // The other clients live at the same address.
            failure = YoutubeFailure.network;
            break clients;
          }
          if (answers.any((a) => a.blocked)) failure = YoutubeFailure.blocked;
          // A refusal is not a matter of luck: asking again changes nothing.
          break;
        }
        final withManifest = offered.where((s) => s.hlsUrl != null).firstOrNull;
        if (withManifest != null) return _found(client, withManifest);
        final files = offered.first;
        switch (await _readable(files)) {
          case _Readable.whole:
            return _found(client, files);
          case _Readable.beginning:
            limited ??= files;
          case _Readable.nothing:
            reason ??= '${client.name}: streams refused';
            failure = YoutubeFailure.blocked;
            break rounds;
        }
      }
    }
    if (limited != null) {
      final from = limited.client;
      return _found(
        _clients.firstWhere((c) => c.name == from),
        limited.asLimited(),
        remember: false,
      );
    }
    if (failure != YoutubeFailure.unavailable && ++_misses >= _blockAfter) {
      _blockedUntil = _now().add(_cooldown);
      _blockedBy = failure;
    }
    return YoutubeLookup.failed(failure, reason);
  }

  YoutubeLookup _found(
    _Client client,
    YoutubeStreams streams, {
    bool remember = true,
  }) {
    // Limited streams are not kept: the next lookup may be luckier.
    if (remember) _streams[streams.videoId] = streams;
    _clients
      ..remove(client)
      ..insert(0, client);
    _misses = 0;
    _blockedUntil = null;
    return YoutubeLookup.found(streams);
  }

  /// What [client] is handed for the video with [id]. Never throws.
  Future<_Answer> _ask(_Client client, String id) async {
    final ({int status, String body}) response;
    try {
      response = await _fetch(
        'POST',
        Uri.parse(_endpoint),
        headers: {
          'User-Agent': client.userAgent,
          'X-Youtube-Client-Name': client.id,
          'X-Youtube-Client-Version': client.version,
          'Origin': 'https://www.youtube.com',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'context': {
            'client': {
              'clientName': client.name,
              'clientVersion': client.version,
              'userAgent': client.userAgent,
              'hl': 'en',
              'gl': 'US',
              'timeZone': 'UTC',
              'utcOffsetMinutes': 0,
              ...client.fields,
            },
          },
          'videoId': id,
          'contentCheckOk': true,
          'racyCheckOk': true,
        }),
      ).timeout(_timeout);
    } on Object catch (error) {
      return _Answer.refused('${client.name}: $error', unreachable: true);
    }
    if (response.status != HttpStatus.ok) {
      return _Answer.refused('${client.name}: HTTP ${response.status}');
    }
    final Object? json;
    try {
      json = jsonDecode(response.body);
    } on FormatException {
      return _Answer.refused('${client.name}: not JSON');
    }
    if (json is! Map<String, dynamic>) {
      return _Answer.refused('${client.name}: not JSON');
    }

    final playability = json['playabilityStatus'];
    final status = playability is Map ? playability['status'] : null;
    if (status != 'OK') {
      final said = playability is Map ? '${playability['reason'] ?? ''}' : '';
      return _Answer.refused(
        '${client.name}: $status $said'.trim(),
        // "Sign in to confirm you're not a bot" is about the device, not
        // about the video.
        blocked: said.contains('bot') || status == null,
      );
    }

    final streams = _parse(client, id, json);
    if (streams == null) {
      return _Answer.refused('${client.name}: no playable streams');
    }
    return _Answer(streams);
  }

  /// How much of the files of [streams] can be read. Two bytes from the
  /// middle of the smallest one tell: of a limited file, only the beginning
  /// is handed out.
  Future<_Readable> _readable(YoutubeStreams streams) async {
    final url = streams.audioUrl ?? streams.qualities.last.url;
    final length = int.tryParse(Uri.parse(url).queryParameters['clen'] ?? '');
    final middle = length == null ? 1 << 21 : length ~/ 2;
    if (await _opens(url, middle)) return _Readable.whole;
    return await _opens(url, 0) ? _Readable.beginning : _Readable.nothing;
  }

  Future<bool> _opens(String url, int at) async {
    try {
      final response = await _fetch(
        'GET',
        Uri.parse(url),
        headers: {'Range': 'bytes=$at-${at + 1}'},
      ).timeout(_timeout);
      return response.status == HttpStatus.partialContent ||
          response.status == HttpStatus.ok;
    } on Object {
      return false;
    }
  }

  YoutubeStreams? _parse(_Client client, String id, Map<String, dynamic> json) {
    final data = json['streamingData'];
    if (data is! Map) return null;
    final details = json['videoDetails'];
    final isLive = details is Map && details['isLive'] == true;

    final hls = data['hlsManifestUrl'];
    final hlsUrl = hls is String && hls.isNotEmpty ? hls : null;

    // A live broadcast has no files, only the manifest.
    final qualities = <YoutubeQuality>[];
    Map<Object?, Object?>? audio;
    if (!isLive) {
      audio = _audioOf(data['adaptiveFormats']);
      final byHeight = <int, YoutubeQuality>{};
      // Files with their own sound first: one stream instead of two.
      for (final format in _formats(data['formats'])) {
        final height = _heightOf(format);
        if (height == null || !_mime(format).startsWith('video/mp4')) continue;
        byHeight.putIfAbsent(
          height,
          () => YoutubeQuality(
            height: height,
            url: format['url'] as String,
            hasAudio: true,
          ),
        );
      }
      if (audio != null) {
        final picked = <int, Map<Object?, Object?>>{};
        for (final format in _formats(data['adaptiveFormats'])) {
          final height = _heightOf(format);
          // H.264 in MP4 is what every phone decodes in hardware.
          if (height == null ||
              byHeight.containsKey(height) ||
              !_mime(format).startsWith('video/mp4') ||
              !_mime(format).contains('avc1')) {
            continue;
          }
          final current = picked[height];
          if (current == null || _rank(format) > _rank(current)) {
            picked[height] = format;
          }
        }
        for (final entry in picked.entries) {
          final format = entry.value;
          final width = format['width'];
          final height = format['height'];
          final fps = format['fps'];
          byHeight[entry.key] = YoutubeQuality(
            height: entry.key,
            url: format['url']! as String,
            index: _indexOf(format),
            bitrate: _bitrateOf(format),
            codecs: _codecsOf(format),
            width: width is int ? width : null,
            frameHeight: height is int ? height : null,
            frameRate: fps is int ? fps : null,
          );
        }
      }
      qualities
        ..addAll(byHeight.values)
        ..sort((a, b) => b.height.compareTo(a.height));
    }
    if (hlsUrl == null && qualities.isEmpty) return null;

    final seconds = int.tryParse('${data['expiresInSeconds'] ?? ''}') ?? 21600;
    // Well before the signature runs out: a video opened now has to be able
    // to play to its end.
    final life = Duration(seconds: (seconds - 1800).clamp(60, 5 * 3600));
    String? artwork;
    if (details is Map) {
      final thumbnail = details['thumbnail'];
      final list = thumbnail is Map ? thumbnail['thumbnails'] : null;
      if (list is List && list.isNotEmpty) {
        final last = list.last;
        if (last is Map && last['url'] is String) {
          artwork = last['url'] as String;
        }
      }
    }
    final needsAudio = audio != null && qualities.any((q) => !q.hasAudio);
    return YoutubeStreams(
      videoId: id,
      client: client.name,
      expiresAt: _now().add(life),
      hlsUrl: hlsUrl,
      qualities: qualities,
      audioUrl: needsAudio ? audio['url']! as String : null,
      audioIndex: needsAudio ? _indexOf(audio) : null,
      audioBitrate: needsAudio ? _bitrateOf(audio) : 0,
      audioCodecs: needsAudio ? _codecsOf(audio) : null,
      title: details is Map ? details['title'] as String? : null,
      author: details is Map ? details['author'] as String? : null,
      artworkUrl: artwork,
      isLive: isLive,
    );
  }

  /// The formats that can be opened as they are: with a URL (not a ciphered
  /// signature) and not protected.
  static Iterable<Map<Object?, Object?>> _formats(Object? list) sync* {
    if (list is! List) return;
    for (final format in list) {
      if (format is! Map) continue;
      final url = format['url'];
      if (url is! String || url.isEmpty) continue;
      if (format['drmFamilies'] != null) continue;
      yield format;
    }
  }

  static String _mime(Map<Object?, Object?> format) =>
      '${format['mimeType'] ?? ''}';

  /// The short side of the picture, as in "720p".
  static int? _heightOf(Map<Object?, Object?> format) {
    final width = format['width'];
    final height = format['height'];
    if (width is int && height is int && width > 0 && height > 0) {
      return width < height ? width : height;
    }
    return int.tryParse(
      RegExp(r'^(\d+)p').firstMatch('${format['qualityLabel']}')?.group(1) ??
          '',
    );
  }

  /// 30 frames a second before 60 (lighter, and this is the path taken when
  /// the adaptive one failed), then the higher bitrate.
  static int _rank(Map<Object?, Object?> format) {
    final fps = format['fps'];
    final bitrate = format['bitrate'];
    return (fps is int && fps > 30 ? 0 : 1 << 40) +
        (bitrate is int ? bitrate : 0);
  }

  /// The best AAC track in the original language.
  static Map<Object?, Object?>? _audioOf(Object? list) {
    Map<Object?, Object?>? best;
    var bestRank = -1;
    for (final format in _formats(list)) {
      if (!_mime(format).startsWith('audio/mp4')) continue;
      // Dynamic range compression: a second copy of the same track.
      if (format['isDrc'] == true) continue;
      final track = format['audioTrack'];
      final original = track is! Map || track['audioIsDefault'] != false;
      final bitrate = format['bitrate'];
      final rank = (original ? 1 << 40 : 0) + (bitrate is int ? bitrate : 0);
      if (rank > bestRank) {
        best = format;
        bestRank = rank;
      }
    }
    return best;
  }

  static int _bitrateOf(Map<Object?, Object?> format) {
    final bitrate = format['bitrate'];
    return bitrate is int ? bitrate : 0;
  }

  /// `video/mp4; codecs="avc1.4d401f"` → `avc1.4d401f`.
  static String? _codecsOf(Map<Object?, Object?> format) =>
      RegExp('codecs="([^"]+)"').firstMatch(_mime(format))?.group(1);

  /// Where a file that is cut into fragments keeps their list.
  static YoutubeIndex? _indexOf(Map<Object?, Object?> format) {
    int? at(Object? range, String key) =>
        range is Map ? int.tryParse('${range[key]}') : null;
    final initEnd = at(format['initRange'], 'end');
    final start = at(format['indexRange'], 'start');
    final end = at(format['indexRange'], 'end');
    if (initEnd == null || start == null || end == null) return null;
    if (initEnd <= 0 || start <= initEnd || end <= start) return null;
    return YoutubeIndex(initEnd: initEnd, start: start, end: end);
  }

  static final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);

  /// How requests are sent when no other way is given.
  static Future<({int status, String body})> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final request = await _http.openUrl(method, url);
    headers.forEach(request.headers.set);
    if (body != null) request.add(utf8.encode(body));
    final response = await request.close();
    final text = await response
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    return (status: response.statusCode, body: text);
  }
}

/// What a client was handed for a video.
class _Answer {
  const _Answer(YoutubeStreams this.streams)
    : reason = null,
      blocked = false,
      unreachable = false;

  /// No streams. [blocked] when that is about this device rather than about
  /// the video; [unreachable] when YouTube did not answer at all.
  const _Answer.refused(
    String this.reason, {
    this.blocked = true,
    this.unreachable = false,
  }) : streams = null;

  final YoutubeStreams? streams;
  final String? reason;
  final bool blocked;
  final bool unreachable;
}

/// How much of a file YouTube hands out.
enum _Readable { whole, beginning, nothing }
