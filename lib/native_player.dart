/// A video player backed by the platform's own engine — AVPlayer on iOS and
/// Media3 ExoPlayer on Android — with picture-in-picture and background
/// playback that can each be switched on and off at any time.
///
/// ```dart
/// final player = NativePlayer(pictureInPicture: true);
/// await player.open(NativeMedia.network('https://example.com/video.mp4'));
///
/// // In a widget tree:
/// NativePlayerView(player: player, controls: true);
/// ```
library;

export 'src/native_media.dart';
export 'src/native_player.dart';
export 'src/native_player_controls.dart';
export 'src/native_player_event.dart';
export 'src/native_player_menus.dart';
export 'src/native_player_reel_controls.dart';
export 'src/native_player_seek_bar.dart';
export 'src/native_player_subtitles.dart';
export 'src/native_player_tracks.dart';
export 'src/native_player_value.dart';
export 'src/native_player_view.dart';
export 'src/native_youtube.dart';
