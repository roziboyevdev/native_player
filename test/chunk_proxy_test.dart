import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/src/chunk_proxy.dart';

/// A list of fragments (a `sidx` box) of the given sizes in bytes and
/// durations in milliseconds.
Uint8List _index(List<(int, int)> fragments, {int version = 0}) {
  final head = version == 0 ? 32 : 40;
  final data = ByteData(head + fragments.length * 12)
    ..setUint32(0, head + fragments.length * 12)
    ..setUint8(8, version)
    ..setUint32(12, 1) // The track.
    ..setUint32(16, 1000); // Units a second.
  for (final (i, unit) in 'sidx'.codeUnits.indexed) {
    data.setUint8(4 + i, unit);
  }
  data.setUint16(head - 2, fragments.length);
  for (final (i, (size, duration)) in fragments.indexed) {
    data
      ..setUint32(head + i * 12, size)
      ..setUint32(head + i * 12 + 4, duration)
      ..setUint32(head + i * 12 + 8, 0x90000000);
  }
  return data.buffer.asUint8List();
}

/// A stand-in for `googlevideo.com`: serves [bytes] by range and, like
/// YouTube, refuses any range larger than [limit], and any that reaches
/// past the first [handedOut] bytes.
Future<HttpServer> _upstream(
  Uint8List bytes, {
  required int limit,
  int? handedOut,
  List<String>? asked,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    asked?.add(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    final match = RegExp(r'bytes=(\d+)-(\d*)')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    final start = int.parse(match?.group(1) ?? '0');
    final end = int.tryParse(match?.group(2) ?? '') ?? bytes.length - 1;
    final response = request.response;
    if (match == null ||
        end - start + 1 > limit ||
        (handedOut != null && end >= handedOut)) {
      response.statusCode = HttpStatus.forbidden;
    } else {
      response
        ..statusCode = HttpStatus.partialContent
        ..headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${bytes.length}',
        )
        ..add(Uint8List.sublistView(bytes, start, end + 1));
    }
    await response.close();
  });
  return server;
}

Future<(HttpClientResponse, Uint8List)> _get(
  String url, {
  String? range,
}) async {
  final client = HttpClient();
  final request = await client.getUrl(Uri.parse(url));
  if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
  final response = await request.close();
  final body = BytesBuilder();
  await response.forEach(body.add);
  client.close();
  return (response, body.takeBytes());
}

void main() {
  // 7 MB: more than two of the proxy's upstream chunks.
  final bytes = Uint8List.fromList(
    List.generate(7 * 1024 * 1024, (i) => (i * 31 + i ~/ 251) % 256),
  );
  late HttpServer upstream;
  late ChunkProxy proxy;

  String source({String mime = 'video%2Fmp4', bool clen = true}) =>
      'http://127.0.0.1:${upstream.port}/videoplayback?mime=$mime'
      '${clen ? '&clen=${bytes.length}' : ''}';

  setUp(() async {
    upstream = await _upstream(bytes, limit: 4 * 1024 * 1024);
    // What upstream refuses, the player is told at once here.
    proxy = ChunkProxy(refusalHold: Duration.zero);
  });

  tearDown(() async {
    await proxy.close();
    await upstream.close(force: true);
  });

  test('the local URL and the response say what the stream is', () async {
    final mp4 = await proxy.wrap(source());
    final webm = await proxy.wrap(source(mime: 'video%2Fwebm'));
    final audio = await proxy.wrap(source(mime: 'audio%2Fmp4'));
    expect(Uri.parse(mp4).host, '127.0.0.1');
    expect(Uri.parse(mp4).path, endsWith('.mp4'));
    expect(Uri.parse(webm).path, endsWith('.webm'));
    expect(Uri.parse(audio).path, endsWith('.m4a'));

    // AVPlayer's first request: two bytes, to learn the type and the size.
    final (response, body) = await _get(mp4, range: 'bytes=0-1');
    expect(response.statusCode, HttpStatus.partialContent);
    expect(response.headers.contentType?.mimeType, 'video/mp4');
    expect(
      response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 0-1/${bytes.length}',
    );
    expect(response.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
    expect(body, bytes.sublist(0, 2));

    final (webmResponse, _) = await _get(webm, range: 'bytes=0-1');
    expect(webmResponse.headers.contentType?.mimeType, 'video/webm');
    final (audioResponse, _) = await _get(audio, range: 'bytes=0-1');
    expect(audioResponse.headers.contentType?.mimeType, 'audio/mp4');
  });

  test(
    'a whole file is served although upstream refuses large ranges',
    () async {
      final url = await proxy.wrap(source());

      // No range at all.
      final (whole, wholeBody) = await _get(url);
      expect(whole.statusCode, HttpStatus.ok);
      expect(whole.contentLength, bytes.length);
      expect(wholeBody, bytes);

      // AVPlayer / a seek: from somewhere to the end.
      final (tail, tailBody) = await _get(url, range: 'bytes=1000000-');
      expect(tail.statusCode, HttpStatus.partialContent);
      expect(
        tail.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 1000000-${bytes.length - 1}/${bytes.length}',
      );
      expect(tailBody, bytes.sublist(1000000));
    },
  );

  test('the size is asked upstream when the URL does not state it', () async {
    final url = await proxy.wrap(source(clen: false));
    final (response, body) = await _get(url, range: 'bytes=10-19');
    expect(
      response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 10-19/${bytes.length}',
    );
    expect(body, bytes.sublist(10, 20));
  });

  test('a refusal of upstream is passed on, not hidden', () async {
    final refusing = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => refusing.close(force: true));
    refusing.listen((request) async {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
    });
    final url = await proxy.wrap(
      'http://127.0.0.1:${refusing.port}/videoplayback?clen=1000',
    );

    final (response, body) = await _get(url, range: 'bytes=0-1');
    expect(response.statusCode, HttpStatus.forbidden);
    expect(body, isEmpty);
  });

  test('a dropped connection stops the upstream fetching', () async {
    var requests = 0;
    final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slow.close(force: true));
    slow.listen((request) async {
      requests++;
      final response = request.response
        ..statusCode = HttpStatus.partialContent
        ..bufferOutput = false;
      // Trickles, so the client is gone long before the chunk is through.
      try {
        for (var i = 0; i < 200; i++) {
          response.add(Uint8List(64 * 1024));
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await response.close();
      } on Object {
        // The proxy went away, as it should.
      }
    });
    final url = Uri.parse(
      await proxy.wrap(
        'http://127.0.0.1:${slow.port}/videoplayback?clen=${64 * 1024 * 1024}',
      ),
    );

    final socket = await Socket.connect(InternetAddress.loopbackIPv4, url.port);
    socket.write('GET ${url.path} HTTP/1.1\r\nHost: x\r\n\r\n');
    await socket.flush();
    await socket.first;
    socket.destroy();

    await Future<void>.delayed(const Duration(seconds: 2));
    // 64 MB is 22 chunks; a proxy that kept going would have asked for more.
    expect(requests, lessThanOrEqualTo(2));
  });

  test('nothing is served without the secret or for an unknown id', () async {
    final url = Uri.parse(await proxy.wrap(source()));
    final secret = url.pathSegments.first;

    final (unknown, _) = await _get(
      url.replace(path: '/$secret/999.mp4').toString(),
    );
    expect(unknown.statusCode, HttpStatus.notFound);

    final (guessed, _) = await _get(url.replace(path: '/0.mp4').toString());
    expect(guessed.statusCode, HttpStatus.notFound);
    final (wrong, _) = await _get(
      url.replace(path: '/${'0' * 32}/0.mp4').toString(),
    );
    expect(wrong.statusCode, HttpStatus.notFound);
  });

  test('the proxy listens again after it was closed', () async {
    final first = await proxy.wrap(source());
    await proxy.close();
    final second = await proxy.wrap(source());

    final (response, body) = await _get(second, range: 'bytes=5-9');
    expect(response.statusCode, HttpStatus.partialContent);
    expect(body, bytes.sublist(5, 10));
    expect(first, isNot(second));
  });

  group('a stream made of files cut into fragments', () {
    // A header of 100 bytes, the list of three fragments, the fragments.
    const fragments = [(1000, 5005), (2000, 5005), (1500, 2500)];
    final index = _index(fragments);
    final file = Uint8List.fromList([
      ...List.filled(100, 1),
      ...index,
      ...List.generate(4500, (i) => i % 251),
    ]);
    late HttpServer files;

    ChunkedTrack track(
      String name, {
      String mime = 'video%2Fmp4',
      int bitrate = 1000000,
      int? height,
    }) => ChunkedTrack(
      url:
          'http://127.0.0.1:${files.port}/$name?mime=$mime'
          '&clen=${file.length}',
      initEnd: 99,
      indexStart: 100,
      indexEnd: 100 + index.length - 1,
      bitrate: bitrate,
      codecs: height == null ? 'mp4a.40.2' : 'avc1.4d401f',
      width: height == null ? null : height * 16 ~/ 9,
      height: height,
      frameRate: height == null ? null : 30,
    );

    setUp(() async => files = await _upstream(file, limit: 1 << 20));
    tearDown(() => files.close(force: true));

    test('the list of fragments becomes a playlist of byte ranges', () {
      final text = ChunkProxy.mediaPlaylist(
        index,
        anchor: 100 + index.length,
        initLength: 100,
        file: '7.mp4',
      )!;
      final first = 100 + index.length;
      expect(text.split('\n'), [
        '#EXTM3U',
        '#EXT-X-VERSION:7',
        '#EXT-X-TARGETDURATION:6',
        '#EXT-X-MEDIA-SEQUENCE:0',
        '#EXT-X-PLAYLIST-TYPE:VOD',
        '#EXT-X-INDEPENDENT-SEGMENTS',
        '#EXT-X-MAP:URI="7.mp4",BYTERANGE="100@0"',
        '#EXTINF:5.00500,',
        '#EXT-X-BYTERANGE:1000@$first',
        '7.mp4',
        '#EXTINF:5.00500,',
        '#EXT-X-BYTERANGE:2000@${first + 1000}',
        '7.mp4',
        '#EXTINF:2.50000,',
        '#EXT-X-BYTERANGE:1500@${first + 3000}',
        '7.mp4',
        '#EXT-X-ENDLIST',
        '',
      ]);

      // The newer layout of the same list.
      final wide = _index(fragments, version: 1);
      expect(
        ChunkProxy.mediaPlaylist(
          wide,
          anchor: 100 + wide.length,
          initLength: 100,
          file: '7.mp4',
        ),
        contains('#EXT-X-BYTERANGE:1500@${100 + wide.length + 3000}'),
      );
      // Not a list of fragments.
      expect(
        ChunkProxy.mediaPlaylist(
          Uint8List(64),
          anchor: 0,
          initLength: 1,
          file: 'x',
        ),
        isNull,
      );
    });

    test('the videos and the sound are offered as one stream', () async {
      final master = await proxy.playlist(
        videos: [track('small', height: 360), track('large', height: 720)],
        audio: track('sound', mime: 'audio%2Fmp4', bitrate: 128000),
      );
      expect(Uri.parse(master).path, endsWith('.m3u8'));

      final (response, body) = await _get(master);
      expect(response.statusCode, HttpStatus.ok);
      expect(
        response.headers.contentType?.mimeType,
        'application/vnd.apple.mpegurl',
      );
      final lines = String.fromCharCodes(body).trim().split('\n');
      expect(lines.take(3), [
        '#EXTM3U',
        '#EXT-X-VERSION:7',
        '#EXT-X-INDEPENDENT-SEGMENTS',
      ]);
      expect(
        lines[3],
        matches(
          r'^#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="audio",'
          r'DEFAULT=YES,AUTOSELECT=YES,URI="\d+\.m3u8"$',
        ),
      );
      // In the order given: the player starts with the first.
      expect(
        lines[4],
        '#EXT-X-STREAM-INF:BANDWIDTH=1128000,'
        'CODECS="avc1.4d401f,mp4a.40.2",RESOLUTION=640x360,'
        'FRAME-RATE=30.000,AUDIO="audio"',
      );
      expect(lines[6], contains('RESOLUTION=1280x720'));

      // The playlist of the first video, and a fragment it points to.
      final media = Uri.parse(master).resolve(lines[5]);
      final (_, mediaBody) = await _get('$media');
      final mediaLines = String.fromCharCodes(mediaBody).split('\n');
      final first = 100 + index.length;
      expect(mediaLines, contains('#EXT-X-BYTERANGE:2000@${first + 1000}'));
      final name = mediaLines.last == '' ? mediaLines[9] : mediaLines.last;
      expect(name, endsWith('.mp4'));
      expect(mediaLines, contains('#EXT-X-MAP:URI="$name",BYTERANGE="100@0"'));

      final (fragment, bytes) = await _get(
        '${media.resolve(name)}',
        range: 'bytes=${first + 1000}-${first + 2999}',
      );
      expect(fragment.statusCode, HttpStatus.partialContent);
      expect(bytes, file.sublist(first + 1000, first + 3000));

      // The sound is an audio file.
      final sound = RegExp('URI="([^"]+)"').firstMatch(lines[3])!.group(1)!;
      final (_, soundBody) = await _get('${Uri.parse(master).resolve(sound)}');
      expect(String.fromCharCodes(soundBody), contains('.m4a\n'));
    });

    test('a playlist is not made up from a list that is refused', () async {
      await files.close(force: true);
      files = await _upstream(file, limit: 1 << 20, handedOut: 50);
      final refused = <(String, int)>[];
      final watched = ChunkProxy(
        onRefused: (r) => refused.add((r.url, r.status)),
        refusalHold: Duration.zero,
      );
      addTearDown(watched.close);
      final video = track('small', height: 360);
      final master = await watched.playlist(
        videos: [video],
        audio: track('sound', mime: 'audio%2Fmp4'),
      );
      final (_, body) = await _get(master);
      final media = String.fromCharCodes(body).trim().split('\n').last;

      final (response, _) = await _get('${Uri.parse(master).resolve(media)}');
      expect(response.statusCode, HttpStatus.badGateway);
      expect(refused, contains((video.url, HttpStatus.forbidden)));
    });

    test('the headers, the lists and the first seconds of the sound and of '
        'the first video are read ahead of the player', () async {
      await files.close(force: true);
      final asked = <String>[];
      files = await _upstream(file, limit: 1 << 20, asked: asked);
      final master = await proxy.playlist(
        videos: [track('small', height: 360), track('large', height: 720)],
        audio: track('sound', mime: 'audio%2Fmp4'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // The header and the list in one request; then the fragments of the
      // first ten seconds. Nothing of the second video: it may never be
      // played.
      final first = 100 + index.length;
      final ahead = [
        'bytes=0-${first - 1}',
        'bytes=$first-${first + 999}',
        'bytes=${first + 1000}-${first + 2999}',
      ];
      expect(asked..sort(), [...ahead, ...ahead]..sort());

      // The player's requests for them are answered without asking again.
      asked.clear();
      final (_, body) = await _get(master);
      final media = Uri.parse(master)
          .resolve(String.fromCharCodes(body).trim().split('\n')[5]);
      final (_, mediaBody) = await _get('$media');
      final name = String.fromCharCodes(mediaBody)
          .split('\n')
          .firstWhere((line) => line.endsWith('.mp4'));
      final video = '${media.resolve(name)}';
      final (header, headerBytes) = await _get(video, range: 'bytes=0-99');
      expect(header.statusCode, HttpStatus.partialContent);
      expect(headerBytes, file.sublist(0, 100));
      final (_, fragments) = await _get(
        video,
        range: 'bytes=$first-${first + 2999}',
      );
      expect(fragments, file.sublist(first, first + 3000));
      expect(asked, isEmpty);

      // What reaches past them is read upstream, from where they end.
      final (_, rest) = await _get(
        video,
        range: 'bytes=${first + 500}-${file.length - 1}',
      );
      expect(rest, file.sublist(first + 500));
      expect(asked, ['bytes=${first + 3000}-${file.length - 1}']);
    });

    test('the beginnings read by prepare are not read again', () async {
      await files.close(force: true);
      final asked = <String>[];
      files = await _upstream(file, limit: 1 << 20, asked: asked);
      final video = track('small', height: 360);
      final sound = track('sound', mime: 'audio%2Fmp4');
      await proxy.prepare([video, sound]);
      final first = 100 + index.length;
      expect(asked, List.filled(2, 'bytes=0-${first - 1}'));

      asked.clear();
      final master = await proxy.playlist(videos: [video], audio: sound);
      final (_, body) = await _get(master);
      final media = Uri.parse(master)
          .resolve(String.fromCharCodes(body).trim().split('\n').last);
      final (response, _) = await _get('$media');
      expect(response.statusCode, HttpStatus.ok);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Only the fragments.
      expect(asked, isNot(contains('bytes=0-${first - 1}')));
      expect(asked, contains('bytes=$first-${first + 999}'));
    });

    test('the seconds read ahead start where the video does', () async {
      await files.close(force: true);
      final asked = <String>[];
      files = await _upstream(file, limit: 1 << 20, asked: asked);
      await proxy.playlist(
        videos: [track('small', height: 360)],
        audio: track('sound', mime: 'audio%2Fmp4'),
        start: const Duration(seconds: 6),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      // The second fragment plays from 5.005 s on, the third after it.
      final first = 100 + index.length;
      final ahead = [
        'bytes=0-${first - 1}',
        'bytes=${first + 1000}-${first + 2999}',
        'bytes=${first + 3000}-${first + 4499}',
      ];
      expect(asked..sort(), [...ahead, ...ahead]..sort());
    });

    test(
      'what could not be read ahead is read when the player asks for it',
      () async {
        await files.close(force: true);
        final first = 100 + index.length;
        final asked = <String>[];
        var refuse = true;
        final flaky = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        files = flaky;
        flaky.listen((request) async {
          final range = request.headers.value(HttpHeaders.rangeHeader) ?? '';
          asked.add(range);
          final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
          final start = int.parse(match.group(1)!);
          final end = int.parse(match.group(2)!);
          final response = request.response;
          if (refuse && start == first) {
            // The first fragment fails while it is read ahead.
            response.statusCode = HttpStatus.serviceUnavailable;
          } else {
            response
              ..statusCode = HttpStatus.partialContent
              ..headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $start-$end/${file.length}',
              )
              ..add(Uint8List.sublistView(file, start, end + 1));
          }
          await response.close();
        });
        final master = await proxy.playlist(
          videos: [track('small', height: 360)],
          audio: track('sound', mime: 'audio%2Fmp4'),
        );
        final (_, body) = await _get(master);
        final media = Uri.parse(master)
            .resolve(String.fromCharCodes(body).trim().split('\n').last);
        final (_, mediaBody) = await _get('$media');
        final name = String.fromCharCodes(mediaBody)
            .split('\n')
            .firstWhere((line) => line.endsWith('.mp4'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        refuse = false;
        final (response, bytes) = await _get(
          '${media.resolve(name)}',
          range: 'bytes=$first-${first + 999}',
        );
        expect(response.statusCode, HttpStatus.partialContent);
        expect(bytes, file.sublist(first, first + 1000));
      },
    );

    test('a refused fragment tells where the playable part ends, and the '
        'player is kept waiting', () async {
      await files.close(force: true);
      final first = 100 + index.length;
      final asked = <String>[];
      // The first two fragments are handed out, the third is not.
      files = await _upstream(
        file,
        limit: 1 << 20,
        handedOut: first + 3000,
        asked: asked,
      );
      final refused = <ChunkRefusal>[];
      final watched = ChunkProxy(
        onRefused: refused.add,
        refusalHold: const Duration(milliseconds: 300),
      );
      addTearDown(watched.close);
      final video = track('small', height: 360);
      final master = await watched.playlist(
        videos: [video],
        audio: track('sound', mime: 'audio%2Fmp4'),
      );
      final (_, body) = await _get(master);
      final media = String.fromCharCodes(body).trim().split('\n').last;
      final (playlist, lines) = await _get(
        '${Uri.parse(master).resolve(media)}',
      );
      expect(playlist.statusCode, HttpStatus.ok);
      final name = String.fromCharCodes(lines)
          .split('\n')
          .firstWhere((line) => line.endsWith('.mp4'));
      final fragment = '${Uri.parse(master).resolve(name)}';
      final (served, _) = await _get(
        fragment,
        range: 'bytes=${first + 1000}-${first + 2999}',
      );
      expect(served.statusCode, HttpStatus.partialContent);
      expect(refused, isEmpty);

      final watch = Stopwatch()..start();
      final answer = _get(
        fragment,
        range: 'bytes=${first + 3000}-${first + 4499}',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Known at once: the third fragment starts after the first two.
      expect(refused.single.url, video.url);
      expect(refused.single.status, HttpStatus.forbidden);
      expect(refused.single.until, const Duration(milliseconds: 10010));
      // To the player the fragment is merely slow to come.
      final (response, _) = await answer;
      expect(response.statusCode, HttpStatus.forbidden);
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(280));

      // Upstream is not asked for it again and again.
      final before = asked.length;
      final (again, _) = await _get(
        fragment,
        range: 'bytes=${first + 3000}-${first + 4499}',
      );
      expect(again.statusCode, HttpStatus.forbidden);
      expect(asked, hasLength(before));
      expect(refused, hasLength(2));
    });

    test('the shared proxy makes such a stream too', () async {
      final master = await ChunkProxyHost.instance.playlist(
        videos: [track('small', height: 360)],
        audio: track('sound', mime: 'audio%2Fmp4'),
      );
      final (response, body) = await _get(master);
      expect(response.statusCode, HttpStatus.ok);
      expect(String.fromCharCodes(body), contains('RESOLUTION=640x360'));
    });
  });

  test('a refused part of a file is reported', () async {
    await upstream.close(force: true);
    upstream = await _upstream(bytes, limit: 4 << 20, handedOut: 2 << 20);
    final refused = <(String, int)>[];
    final watched = ChunkProxy(
      onRefused: (r) => refused.add((r.url, r.status)),
      refusalHold: Duration.zero,
    );
    addTearDown(watched.close);
    final url = await watched.wrap(source());

    final (start, _) = await _get(url, range: 'bytes=0-999');
    expect(start.statusCode, HttpStatus.partialContent);
    expect(refused, isEmpty);

    // What upstream said is passed on, and reported.
    final (rest, _) = await _get(url, range: 'bytes=3000000-3000999');
    expect(rest.statusCode, HttpStatus.forbidden);
    expect(refused, [(source(), HttpStatus.forbidden)]);
  });

  test('the shared proxy serves from an isolate of its own', () async {
    final url = await ChunkProxyHost.instance.wrap(source());
    final again = await ChunkProxyHost.instance.wrap(source());
    expect(url, isNot(again));
    expect(Uri.parse(url).port, Uri.parse(again).port);

    final (response, body) = await _get(url, range: 'bytes=3500000-3500009');
    expect(response.statusCode, HttpStatus.partialContent);
    expect(body, bytes.sublist(3500000, 3500010));
  });
}
