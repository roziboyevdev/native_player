import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_player/src/native_player_channel.dart';

/// Stands in for the native side of the plugin: records the commands and lets
/// a test send state and events back.
class FakePlatform {
  FakePlatform() {
    NativePlayerChannel.debugReset();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(NativePlayerChannel.methods, _handle);
    messenger.setMockStreamHandler(
      const EventChannel('native_player/events'),
      MockStreamHandler.inline(
        // Block bodies: the handlers must not return the sink to the codec.
        onListen: (_, sink) {
          _sink = sink;
        },
        onCancel: (_) {
          _sink = null;
        },
      ),
    );
  }

  final List<MethodCall> calls = [];
  MockStreamHandlerEventSink? _sink;
  int _nextId = 1;

  /// What `enterPictureInPicture` answers.
  bool acceptsPictureInPicture = true;

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    return switch (call.method) {
      'create' => {'id': _nextId++, 'textureId': 42},
      'enterPictureInPicture' => acceptsPictureInPicture,
      'isPictureInPictureSupported' => true,
      _ => null,
    };
  }

  /// The names of the recorded commands, in order.
  List<String> get methods => [for (final call in calls) call.method];

  /// The arguments of the last [method] command.
  Map<Object?, Object?> argumentsOf(String method) =>
      calls.lastWhere((call) => call.method == method).arguments
          as Map<Object?, Object?>;

  /// Sends an event of the player with [id] to Dart.
  void send(int id, String event, [Map<String, Object?> data = const {}]) =>
      _sink!.success({'id': id, 'event': event, ...data});

  /// Sends a state snapshot of the player with [id] to Dart.
  void sendState(
    int id, {
    int token = 0,
    String status = 'ready',
    bool playing = false,
    bool buffering = false,
    int positionMs = 0,
    int durationMs = 60000,
    int bufferedMs = 0,
    double speed = 1,
    double volume = 1,
    bool looping = false,
    bool live = false,
    int width = 1920,
    int height = 1080,
    int rotation = 0,
    String? errorCode,
    String? errorMessage,
    bool pipActive = false,
    bool pipAvailable = false,
  }) => send(id, 'state', {
    'token': token,
    'status': status,
    'playing': playing,
    'buffering': buffering,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'bufferedMs': bufferedMs,
    'speed': speed,
    'volume': volume,
    'looping': looping,
    'live': live,
    'width': width,
    'height': height,
    'rotation': rotation,
    'errorCode': errorCode,
    'errorMessage': errorMessage,
    'pipActive': pipActive,
    'pipAvailable': pipAvailable,
  });

  void dispose() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(NativePlayerChannel.methods, null);
    messenger.setMockStreamHandler(
      const EventChannel('native_player/events'),
      null,
    );
    NativePlayerChannel.debugReset();
  }
}
