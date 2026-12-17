import 'dart:convert';

import 'youtube_streams.dart';

/// A DASH manifest that plays one of [videos] together with the sound of
/// [streams], switching between the videos as the connection allows.
///
/// YouTube's files are cut into fragments and say where the list of their
/// fragments is, which is all such a manifest has to tell: ExoPlayer reads
/// each list itself, and only as much of a file as it plays.
String youtubeDashManifest(
  YoutubeStreams streams,
  List<YoutubeQuality> videos,
) {
  final duration = streams.duration;
  String escape(String text) =>
      const HtmlEscape(HtmlEscapeMode.attribute).convert(text);
  String base(String url, YoutubeIndex index) =>
      '<BaseURL>${escape(url)}</BaseURL>'
      '<SegmentBase indexRange="${index.start}-${index.end}">'
      '<Initialization range="0-${index.initEnd}"/>'
      '</SegmentBase>';

  final buffer = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8"?>')
    ..write(
      '<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" '
      'profiles="urn:mpeg:dash:profile:isoff-on-demand:2011" '
      'minBufferTime="PT1.5S"',
    );
  if (duration != null) {
    buffer.write(' mediaPresentationDuration="PT${duration.inSeconds}S"');
  }
  buffer
    ..write('><Period>')
    ..write(
      '<AdaptationSet mimeType="video/mp4" subsegmentAlignment="true" '
      'startWithSAP="1">',
    );
  for (final (i, video) in videos.indexed) {
    buffer
      ..write(
        '<Representation id="v$i" bandwidth="${video.bitrate}" '
        'codecs="${escape(video.codecs ?? 'avc1.4d401f')}"',
      )
      ..write(video.width == null ? '' : ' width="${video.width}"')
      ..write(video.frameHeight == null ? '' : ' height="${video.frameHeight}"')
      ..write(video.frameRate == null ? '' : ' frameRate="${video.frameRate}"')
      ..write('>${base(video.url, video.index!)}</Representation>');
  }
  buffer
    ..write('</AdaptationSet>')
    ..write(
      '<AdaptationSet mimeType="audio/mp4" subsegmentAlignment="true" '
      'startWithSAP="1">',
    )
    ..write(
      '<Representation id="a" bandwidth="${streams.audioBitrate}" '
      'codecs="${escape(streams.audioCodecs ?? 'mp4a.40.2')}">'
      '${base(streams.audioUrl!, streams.audioIndex!)}</Representation>',
    )
    ..write('</AdaptationSet></Period></MPD>');
  return buffer.toString();
}
