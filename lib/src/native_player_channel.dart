import 'dart:async';

import 'package:flutter/services.dart';

/// The platform channels shared by every player. Not part of the public API.
abstract final class NativePlayerChannel {
  /// Commands to the platform.
  static const MethodChannel methods = MethodChannel('native_player');

  /// State snapshots and one-off events of every player, tagged with `id`.
  static const EventChannel _eventChannel = EventChannel(
    'native_player/events',
  );

  /// The view type of the iOS platform view.
  static const String viewType = 'native_player/view';

  static Stream<Map<Object?, Object?>>? _events;
  static Future<void>? _initialized;

  /// Releases the players a previous Dart isolate left behind (hot restart).
  /// Runs once, before the first player is created.
  static Future<void> ensureInitialized() =>
      _initialized ??= methods.invokeMethod<void>('init');

  /// The events of the player with [id].
  static Stream<Map<Object?, Object?>> eventsOf(int id) {
    final events = _events ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<Object?, Object?>>();
    return events.where((event) => event['id'] == id);
  }

  /// Sends [method] for the player with [id].
  static Future<T?> invoke<T>(
    String method,
    int id, [
    Map<String, Object?> arguments = const {},
  ]) => methods.invokeMethod<T>(method, {'id': id, ...arguments});

  /// Android: where the view of the player with [id] is on screen, in
  /// physical pixels, or null once no view shows it. Picture-in-picture
  /// animates from this rectangle and only starts on its own while a view is
  /// attached.
  static Future<void> setViewRect(int id, Rect? rect) =>
      invoke<void>('setViewRect', id, {
        'rect': rect == null
            ? null
            : [
                rect.left.round(),
                rect.top.round(),
                rect.right.round(),
                rect.bottom.round(),
              ],
      });

  /// Completes once the device itself, not the app's screen, lies on its
  /// side ([lying]) or stands upright; lying flat counts as both. At once
  /// where the platform cannot tell.
  static Future<void> waitDeviceTurn({required bool lying}) async {
    try {
      await methods.invokeMethod<bool>('waitDeviceTurn', {'lying': lying});
    } on MissingPluginException {
      // No platform to ask (tests, other platforms).
    } on PlatformException {
      // Nothing to wait for then.
    }
  }

  /// Forgets the cached state; for tests that replace the channel handlers.
  static void debugReset() {
    _events = null;
    _initialized = null;
  }
}
