import 'package:flutter/foundation.dart';

import 'native_player_value.dart';

/// Something that happened once, as opposed to the continuous state in
/// [NativePlayerValue]. Delivered through `NativePlayer.events`.
///
/// ```dart
/// player.events.listen((event) {
///   switch (event) {
///     case NativePlayerCompletedEvent():
///       playNext();
///     case NativePlayerErrorEvent(:final error):
///       log(error.message);
///     case NativePlayerSkipToNextEvent():
///       playNext();
///     case NativePlayerSkipToPreviousEvent():
///       playPrevious();
///     case NativePlayerPictureInPictureEvent(:final change):
///       log('picture-in-picture: ${change.name}');
///   }
/// });
/// ```
@immutable
sealed class NativePlayerEvent {
  const NativePlayerEvent();
}

/// The media played to its end. Not sent for a looping media.
final class NativePlayerCompletedEvent extends NativePlayerEvent {
  /// Creates the event.
  const NativePlayerCompletedEvent();

  @override
  String toString() => 'NativePlayerCompletedEvent()';
}

/// The media could not be opened or played.
final class NativePlayerErrorEvent extends NativePlayerEvent {
  /// Creates the event.
  const NativePlayerErrorEvent(this.error);

  /// Why playback failed.
  final NativePlayerError error;

  @override
  String toString() => 'NativePlayerErrorEvent($error)';
}

/// "Next" was pressed in the system's media controls: the lock screen, the
/// notification, a headset or the picture-in-picture window. Enabled with
/// `NativePlayer.setSkipControls`.
final class NativePlayerSkipToNextEvent extends NativePlayerEvent {
  /// Creates the event.
  const NativePlayerSkipToNextEvent();

  @override
  String toString() => 'NativePlayerSkipToNextEvent()';
}

/// "Previous" was pressed in the system's media controls. Enabled with
/// `NativePlayer.setSkipControls`.
final class NativePlayerSkipToPreviousEvent extends NativePlayerEvent {
  /// Creates the event.
  const NativePlayerSkipToPreviousEvent();

  @override
  String toString() => 'NativePlayerSkipToPreviousEvent()';
}

/// How the picture-in-picture window changed.
enum PictureInPictureChange {
  /// The video moved into the picture-in-picture window.
  entered,

  /// The user came back to the app; the video continues there.
  restored,

  /// The user closed the window; playback was paused.
  dismissed,
}

/// The video entered or left the picture-in-picture window.
final class NativePlayerPictureInPictureEvent extends NativePlayerEvent {
  /// Creates the event.
  const NativePlayerPictureInPictureEvent(this.change);

  /// What happened to the window.
  final PictureInPictureChange change;

  @override
  String toString() => 'NativePlayerPictureInPictureEvent(${change.name})';
}
