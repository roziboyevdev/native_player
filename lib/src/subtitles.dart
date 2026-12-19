/// One line (or a few) of subtitles and when it is shown.
class SubtitleCue {
  /// Creates a cue.
  const SubtitleCue(this.start, this.end, this.text);

  /// When the text appears and when it goes.
  final Duration start;
  final Duration end;

  /// The text, without markup.
  final String text;
}

/// The cues of a subtitle file, in order: WebVTT, SubRip (`.srt`) or the
/// XML that YouTube hands out. Empty when [body] is none of them.
List<SubtitleCue> parseSubtitles(String body) {
  final text = body.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final cues = text.contains('<transcript') || text.contains('<timedtext')
      ? _parseXml(text)
      : _parseBlocks(text);
  return cues..sort((a, b) => a.start.compareTo(b.start));
}

/// What is shown at [position]: the text of every cue that is on then, one
/// under the other. Null when none is.
String? subtitleTextAt(List<SubtitleCue> cues, Duration position) {
  // The last cue that has started.
  var low = 0;
  var high = cues.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (cues[middle].start <= position) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  // Cues overlap in rolling captions; only the few before it can be on.
  final shown = <String>[];
  for (var i = low - 1; i >= 0 && i >= low - _overlap; i--) {
    if (cues[i].end > position) shown.insert(0, cues[i].text);
  }
  return shown.isEmpty ? null : shown.join('\n');
}

const _overlap = 3;

final _timing = RegExp(
  r'((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})',
);

/// WebVTT and SubRip: blocks set apart by empty lines, each with a line of
/// times and the text under it.
List<SubtitleCue> _parseBlocks(String text) {
  final cues = <SubtitleCue>[];
  for (final block in text.split(RegExp(r'\n[ \t]*\n'))) {
    final lines = block.split('\n');
    final at = lines.indexWhere(_timing.hasMatch);
    if (at < 0) continue;
    final times = _timing.firstMatch(lines[at])!;
    final start = _clock(times.group(1)!);
    final end = _clock(times.group(2)!);
    final shown = _plain(lines.skip(at + 1).join('\n'));
    if (start == null || end == null || end <= start || shown.isEmpty) continue;
    cues.add(SubtitleCue(start, end, shown));
  }
  return cues;
}

final _xmlText = RegExp(r'<text\b([^>]*)>(.*?)</text>', dotAll: true);
final _xmlStart = RegExp(r'\bstart="([\d.]+)"');
final _xmlDuration = RegExp(r'\bdur="([\d.]+)"');

/// YouTube: `<text start="1.2" dur="3.4">…</text>`, in seconds.
List<SubtitleCue> _parseXml(String text) {
  final cues = <SubtitleCue>[];
  for (final match in _xmlText.allMatches(text)) {
    final attributes = match.group(1)!;
    final start = double.tryParse(
      _xmlStart.firstMatch(attributes)?.group(1) ?? '',
    );
    if (start == null) continue;
    final length =
        double.tryParse(_xmlDuration.firstMatch(attributes)?.group(1) ?? '') ??
        2;
    // The text is escaped twice.
    final shown = _plain(_unescape(match.group(2)!));
    if (shown.isEmpty) continue;
    cues.add(
      SubtitleCue(
        Duration(milliseconds: (start * 1000).round()),
        Duration(milliseconds: ((start + length) * 1000).round()),
        shown,
      ),
    );
  }
  return cues;
}

/// `1:02:03.500`, `02:03,5`.
Duration? _clock(String text) {
  final parts = text.replaceAll(',', '.').split(':');
  final seconds = double.tryParse(parts.last);
  final minutes = int.tryParse(parts[parts.length - 2]);
  final hours = parts.length > 2 ? int.tryParse(parts[parts.length - 3]) : 0;
  if (seconds == null || minutes == null || hours == null) return null;
  return Duration(
    milliseconds: ((hours * 3600 + minutes * 60 + seconds) * 1000).round(),
  );
}

final _tag = RegExp('<[^>]*>');
final _braces = RegExp(r'\{\\[^}]*\}');

/// Without tags (`<b>`, `<c.yellow>`, `<00:01.000>`, `{\an8}`), with the
/// characters that were written as entities.
String _plain(String text) =>
    _unescape(text.replaceAll(_tag, '').replaceAll(_braces, ''))
        .split('\n')
        .map((line) => line.trim())
        .where((l) => l.isNotEmpty)
        .join('\n');

final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);');

const _named = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'lrm': '',
  'rlm': '',
};

String _unescape(String text) => text.replaceAllMapped(_entity, (match) {
  final name = match.group(1)!;
  if (name.startsWith('#')) {
    final code = name[1] == 'x' || name[1] == 'X'
        ? int.tryParse(name.substring(2), radix: 16)
        : int.tryParse(name.substring(1));
    return code == null ? match.group(0)! : String.fromCharCode(code);
  }
  return _named[name] ?? match.group(0)!;
});
