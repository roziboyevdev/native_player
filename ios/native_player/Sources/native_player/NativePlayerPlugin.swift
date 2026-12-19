import AVFoundation
import AVKit
import Flutter
import UIKit

/// Entry point of the plugin: routes the Dart commands to the players.
public class NativePlayerPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, PlayerHost {
  private let registrar: FlutterPluginRegistrar
  private var sink: FlutterEventSink?

  private var players: [Int: PlayerInstance] = [:]
  private var nextId = 1
  private var playOrder = 0
  private let nowPlaying = NowPlayingCenter()
  private let turns = DeviceTurnWatcher()
  private var observers: [NSObjectProtocol] = []

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = NativePlayerPlugin(registrar: registrar)
    let methods = FlutterMethodChannel(
      name: "native_player", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: methods)
    FlutterEventChannel(name: "native_player/events", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance)
    registrar.register(
      PlayerViewFactory { [weak instance] id in instance?.players[id] },
      withId: "native_player/view")
  }

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.players.values.forEach { $0.appDidEnterBackground() }
      },
      center.addObserver(
        forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.players.values.forEach { $0.appWillEnterForeground() }
      },
      center.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.players.values.forEach { $0.appDidBecomeActive() }
      },
      center.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] note in
        self?.interruption(note)
      },
    ]
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    disposeAll()
  }

  // MARK: - Events to Dart

  public func onListen(
    withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    sink = events
    players.values.forEach { $0.emitState() }
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  func emit(_ event: [String: Any?]) {
    sink?(event.compactMapValues { $0 })
  }

  // MARK: - Commands from Dart

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "init":
      disposeAll()
      turns.cancel()
      result(nil)
    case "waitDeviceTurn":
      turns.wait(lying: args["lying"] as? Bool ?? false, result)
    case "isPictureInPictureSupported":
      result(Self.pictureInPictureSupported)
    case "create":
      result(create(args))
    default:
      guard let id = args["id"] as? Int, let player = players[id] else {
        // Disposed meanwhile: nothing left to do.
        result(nil)
        return
      }
      handle(call.method, player: player, args: args, result: result)
    }
  }

  private func create(_ args: [String: Any]) -> [String: Any] {
    let player = PlayerInstance(
      id: nextId, systemControls: args["systemControls"] as? Bool ?? true, host: self)
    nextId += 1
    players[player.id] = player
    player.backgroundPlayback = args["backgroundPlayback"] as? Bool ?? false
    if player.backgroundPlayback { Self.warnIfBackgroundModeMissing() }
    let pictureInPicture = args["pictureInPicture"] as? Bool ?? false
    if pictureInPicture { Self.warnIfBackgroundModeMissing() }
    player.setPictureInPicture(
      enabled: pictureInPicture,
      autoEnter: args["autoEnterPictureInPicture"] as? Bool ?? true)
    return ["id": player.id]
  }

  private func handle(
    _ method: String, player: PlayerInstance, args: [String: Any], result: FlutterResult
  ) {
    switch method {
    case "open":
      guard let media = args["media"] as? [String: Any] else {
        result(FlutterError(code: "native_player", message: "media is required", details: nil))
        return
      }
      player.open(
        token: args["token"] as? Int ?? 0,
        media: media.compactMapValues { $0 is NSNull ? nil : $0 },
        startMs: (args["startMs"] as? NSNumber)?.intValue ?? 0,
        autoPlay: args["autoPlay"] as? Bool ?? true)
    case "stop":
      player.stop(token: args["token"] as? Int ?? 0)
    case "play":
      player.play()
    case "pause":
      player.pause()
    case "seek":
      player.seek(ms: (args["positionMs"] as? NSNumber)?.intValue ?? 0)
    case "setSpeed":
      player.setSpeed((args["speed"] as? NSNumber)?.floatValue ?? 1)
    case "setVolume":
      player.setVolume((args["volume"] as? NSNumber)?.floatValue ?? 1)
    case "setLooping":
      player.setLooping(args["looping"] as? Bool ?? false)
    case "setQuality":
      player.setQuality(args["quality"] as? String)
    case "setSubtitle":
      player.setSubtitle(args["subtitle"] as? String)
    case "setMetadata":
      let metadata = args["metadata"] as? [String: Any] ?? [:]
      player.setMetadata(metadata.compactMapValues { $0 is NSNull ? nil : $0 })
    case "setSkipControls":
      player.setSkipControls(
        next: args["next"] as? Bool ?? false, previous: args["previous"] as? Bool ?? false)
    case "setFit":
      player.setFit(args["fit"] as? String)
    case "setBackgroundPlayback":
      let enabled = args["enabled"] as? Bool ?? false
      if enabled { Self.warnIfBackgroundModeMissing() }
      player.setBackgroundPlayback(enabled)
    case "setPictureInPicture":
      let enabled = args["enabled"] as? Bool ?? false
      if enabled { Self.warnIfBackgroundModeMissing() }
      player.setPictureInPicture(enabled: enabled, autoEnter: args["autoEnter"] as? Bool ?? true)
    case "enterPictureInPicture":
      result(player.enterPictureInPicture())
      return
    case "exitPictureInPicture":
      player.exitPictureInPicture()
    case "setViewRect":
      break  // Android only: iOS animates from the layer itself.
    case "dispose":
      players[player.id] = nil
      player.dispose()
      updateNowPlaying()
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    result(nil)
  }

  private func disposeAll() {
    players.values.forEach { $0.dispose() }
    players.removeAll()
    updateNowPlaying()
  }

  // MARK: - PlayerHost

  func playerChanged(_ player: PlayerInstance) {
    // The player that started playing last is the one the system controls.
    let playing = player.wantsToPlay
    if (playing && !player.wasPlaying) || (player.hasMedia && player.activeOrder == 0) {
      playOrder += 1
      player.activeOrder = playOrder
    }
    player.wasPlaying = playing
    updateNowPlaying()
  }

  func assetURL(name: String, package: String?) -> URL? {
    let key =
      package.map { registrar.lookupKey(forAsset: name, fromPackage: $0) }
      ?? registrar.lookupKey(forAsset: name)
    return Bundle.main.url(forResource: key, withExtension: nil)
  }

  private func updateNowPlaying() {
    let primary = players.values
      .filter { $0.systemControls && $0.hasMedia }
      .max { $0.activeOrder < $1.activeOrder }
    nowPlaying.update(primary)
  }

  private func interruption(_ note: Notification) {
    guard
      let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
      AVAudioSession.InterruptionType(rawValue: raw) == .ended
    else { return }
    let options = AVAudioSession.InterruptionOptions(
      rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
    players.values.forEach { $0.interruptionEnded(shouldResume: options.contains(.shouldResume)) }
  }

  // MARK: - Capabilities

  private static var hasAudioBackgroundMode: Bool {
    let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
    return modes?.contains("audio") ?? false
  }

  private static var pictureInPictureSupported: Bool {
    AVPictureInPictureController.isPictureInPictureSupported() && hasAudioBackgroundMode
  }

  private static var warned = false

  /// Both features need the `audio` background mode; without it iOS silently
  /// does nothing, so say it once.
  private static func warnIfBackgroundModeMissing() {
    guard !warned, !hasAudioBackgroundMode else { return }
    warned = true
    NSLog(
      "native_player: background playback and picture-in-picture need the \"audio\" "
        + "background mode. Add UIBackgroundModes → audio to Info.plist.")
  }
}
