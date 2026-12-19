import '../native_player_tracks.dart';

final _first = RegExp(
  r'^[^\p{L}\p{N}]{0,8}((?:\d{1,2}:)?\d{1,2}:\d{2})[\)\]]?(.*)$',
  unicode: true,
);
final _last = RegExp(r'^(.*?)[\(\[]?((?:\d{1,2}:)?\d{1,2}:\d{2})[\)\]]?\s*$');
final _edges = RegExp(r'^[\s\-–—:|.•·]+|[\s\-–—:|•·(\[]+$');

/// The chapters of a YouTube video, read from its [description] the way
/// YouTube does: lines that carry a time and a name, the first of them at
/// `0:00`, at least three of them and each later than the one before.
/// Empty when the description has no such list.
List<NativePlayerChapter> youtubeChapters(
  String description, {
  Duration? duration,
}) {
  final chapters = <NativePlayerChapter>[];
  for (final raw in description.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    String? time;
    String? title;
    final first = _first.firstMatch(line);
    if (first != null) {
      time = first.group(1);
      title = first.group(2);
    } else {
      final last = _last.firstMatch(line);
      if (last == null) continue;
      title = last.group(1);
      time = last.group(2);
    }
    final start = _clock(time!);
    final name = title!.replaceAll(_edges, '');
    if (start == null || name.isEmpty) continue;
    if (chapters.isEmpty) {
      // The list begins where the video does.
      if (start != Duration.zero) continue;
    } else if (start <= chapters.last.start) {
      // A time mentioned in passing, not a line of the list.
      continue;
    }
    if (duration != null && start >= duration) continue;
    chapters.add(NativePlayerChapter(start: start, title: name));
  }
  return chapters.length < 3 ? const [] : chapters;
}

/// `1:02:03`, `2:03`.
Duration? _clock(String text) {
  final parts = text.split(':').map(int.tryParse).toList();
  if (parts.contains(null)) return null;
  final seconds = parts.last!;
  final minutes = parts[parts.length - 2]!;
  final hours = parts.length > 2 ? parts[parts.length - 3]! : 0;
  if (seconds > 59 || (parts.length > 2 && minutes > 59)) return null;
  return Duration(hours: hours, minutes: minutes, seconds: seconds);
}
