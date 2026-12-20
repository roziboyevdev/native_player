import AVFoundation
import AVKit
import UIKit

/// What a player needs from the plugin.
protocol PlayerHost: AnyObject {
  func emit(_ event: [String: Any?])

  /// Playback or a setting changed: the system's media controls follow.
  func playerChanged(_ player: PlayerInstance)

  /// Resolves a Flutter asset name to a file in the app bundle.
  func assetURL(name: String, package: String?) -> URL?
}

private struct WeakView {
  weak var view: UIView?
}

/// The view whose layer is the `AVPlayerLayer`. It belongs to the player, not
/// to a Flutter view, so it outlives the widgets that show it.
final class PlayerLayerView: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// One `AVPlayer` and the layer that draws it.
///
/// Picture-in-picture lifts this very layer, and background playback keeps
/// this very player running, so entering and leaving either one never
/// reloads, pauses or jumps.
final class PlayerInstance: NSObject, AVPictureInPictureControllerDelegate,
  AVPlayerItemLegibleOutputPushDelegate
{
  let id: Int
  let systemControls: Bool
  let player = AVPlayer()
  let layerView = PlayerLayerView()

  private weak var host: PlayerHost?

  // Settings.
  var backgroundPlayback = false
  private(set) var pictureInPicture = false
  private var autoEnterPictureInPicture = true
  private(set) var skipNext = false
  private(set) var skipPrevious = false
  private(set) var metadata: [String: Any] = [:]
  private(set) var speed: Float = 1
  private var looping = false

  // Media.
  private var token = 0
  private var media: [String: Any]?
  private var loadGeneration = 0
  private(set) var hasMedia = false
  /// False while the streams of a merged media are still being inspected.
  private var itemAttached = false
  private var everReady = false
  private var completed = false
  private var failure: (code: String, message: String)?
  // Tracks.
  /// The resolutions of the stream, by the short side of the picture.
  private var variants: [Int: (size: CGSize, bitrate: Double, frameRate: Double)] = [:]
  /// The subtitle tracks of the stream.
  private var legibleGroup: AVMediaSelectionGroup?
  private var legibleOptions: [AVMediaSelectionOption] = []
  /// Hands the text of the chosen subtitles to Dart, which draws it.
  private var legibleOutput: AVPlayerItemLegibleOutput?
  /// The resolution and the subtitle track chosen by the app; nil for none.
  private var quality: String?
  private var subtitle: String?

  /// Whether playback is wanted, until an item exists that can tell.
  private var playRequested = false
  private var pendingSeek: CMTime?
  private var seekGeneration = 0
  /// Bumped every time playback starts; see `reportFirstMove`.
  private var startGeneration = 0
  private var pausedByInterruption = false

  // Picture-in-picture and background.
  private var pip: AVPictureInPictureController?
  private(set) var pipActive = false
  private var restoring = false
  private var inBackground = false
  private var returnedFromBackground = false
  private var playingWhenHidden = false
  private var pausedForBackground = false
  private var settlePending = false
  /// Paused through `pause()`, as opposed to by the system.
  private var pausedByUser = false
  private weak var container: UIView?
  /// The views that show this player, oldest first. The last one has the
  /// picture.
  private var containers: [WeakView] = []

  /// Bumped every time this player starts playing; the highest one owns the
  /// system's media controls.
  var activeOrder = 0
  var wasPlaying = false

  private var observations: [NSKeyValueObservation] = []
  private var itemObservations: [NSKeyValueObservation] = []
  private var itemObservers: [NSObjectProtocol] = []
  private var playerObservers: [NSObjectProtocol] = []
  private var timeObserver: Any?
  private var disposed = false

  init(id: Int, systemControls: Bool, host: PlayerHost) {
    self.id = id
    self.systemControls = systemControls
    self.host = host
    super.init()

    player.allowsExternalPlayback = true
    layerView.playerLayer.player = player
    layerView.playerLayer.videoGravity = .resizeAspect
    layerView.isUserInteractionEnabled = false
    layerView.backgroundColor = .clear
    inBackground = UIApplication.shared.applicationState == .background

    observations.append(
      player.observe(\.timeControlStatus) { [weak self] _, _ in
        self?.onMain { $0.timeControlStatusChanged() }
      })
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 4), queue: .main
    ) { [weak self] _ in
      self?.emitState()
    }
    playerObservers.append(
      NotificationCenter.default.addObserver(
        forName: AVPlayer.rateDidChangeNotification, object: player, queue: .main
      ) { [weak self] note in
        self?.rateChanged(note)
      })
  }

  // MARK: - State read by the plugin

  /// Whether playback is wanted and possible.
  var wantsToPlay: Bool {
    guard hasMedia, failure == nil, !completed else { return false }
    return itemAttached ? player.timeControlStatus != .paused : playRequested
  }

  var position: Double {
    guard hasMedia else { return 0 }
    let seconds = (pendingSeek ?? player.currentTime()).seconds
    return seconds.isFinite ? max(0, seconds) : 0
  }

  var duration: Double {
    guard itemAttached, let seconds = player.currentItem?.duration.seconds, seconds.isFinite
    else { return 0 }
    return max(0, seconds)
  }

  var isLive: Bool {
    guard itemAttached, everReady, let item = player.currentItem else { return false }
    return item.duration.isIndefinite
  }

  var isAdvancing: Bool { wantsToPlay && player.timeControlStatus == .playing }

  private var buffered: Double {
    guard itemAttached, let ranges = player.currentItem?.loadedTimeRanges else { return 0 }
    let end = ranges.map { $0.timeRangeValue.end.seconds }.filter(\.isFinite).max() ?? 0
    return max(0, end)
  }

  private var pipAvailable: Bool {
    pictureInPicture && (pip?.isPictureInPicturePossible ?? false)
  }

  // MARK: - Commands

  func open(token: Int, media: [String: Any], startMs: Int, autoPlay: Bool) {
    self.token = token
    self.media = media
    metadata = media["metadata"] as? [String: Any] ?? [:]
    hasMedia = true
    itemAttached = false
    everReady = false
    completed = false
    failure = nil
    playRequested = autoPlay
    pendingSeek = startMs > 0 ? CMTime(value: CMTimeValue(startMs), timescale: 1000) : nil
    pausedByInterruption = false
    loadGeneration += 1
    let generation = loadGeneration
    clearItemObservers()
    forgetTracks()

    guard let url = url(of: media) else {
      fail(code: "invalid_source", message: "The media could not be found: \(media["uri"] ?? "")")
      return
    }
    let headers = media["headers"] as? [String: String] ?? [:]
    let options: [String: Any] =
      headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
    let video = AVURLAsset(url: url, options: options)

    if let audioString = media["audioUrl"] as? String, let audioURL = URL(string: audioString) {
      // The current item, if any, stays on screen paused until the two
      // streams are joined.
      player.pause()
      let audio = AVURLAsset(url: audioURL, options: options)
      Task { [weak self] in
        let result: Result<AVPlayerItem, Error>
        do {
          result = .success(
            try await PlayerInstance.merge(video: video, audio: audio, headers: headers))
        } catch {
          result = .failure(error)
        }
        await MainActor.run { [weak self] in
          guard let self, !self.disposed, generation == self.loadGeneration else { return }
          switch result {
          case .success(let item): self.attach(item)
          case .failure(let error): self.fail(error)
          }
        }
      }
    } else {
      attach(AVPlayerItem(asset: video))
    }
    changed()
  }

  func stop(token: Int) {
    self.token = token
    loadGeneration += 1
    media = nil
    metadata = [:]
    hasMedia = false
    itemAttached = false
    everReady = false
    completed = false
    failure = nil
    playRequested = false
    pendingSeek = nil
    clearItemObservers()
    forgetTracks()
    player.pause()
    player.replaceCurrentItem(with: nil)
    changed()
  }

  /// Plays the resolution with `id` (see `emitTracks`) at best, or whatever
  /// suits the connection with nil. AVPlayer has no way to hold a stream at
  /// one resolution: it is the best one allowed.
  func setQuality(_ id: String?) {
    quality = id
    applyQuality()
    emitTracks()
  }

  /// Shows the subtitle track with `id` (see `emitTracks`), or none with nil.
  func setSubtitle(_ id: String?) {
    subtitle = id
    applySubtitle()
    if id == nil { emitCues("") }
    emitTracks()
  }

  func play() {
    guard hasMedia else { return }
    pausedByInterruption = false
    if failure != nil, let media {
      // Try again from where it stopped.
      let at = Int(position * 1000)
      open(token: token, media: media, startMs: isLive ? 0 : at, autoPlay: true)
      return
    }
    playRequested = true
    if completed {
      completed = false
      player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }
    if itemAttached { startPlaying() }
    changed()
  }

  func pause() {
    pausedByInterruption = false
    pausedByUser = true
    playRequested = false
    player.pause()
    changed()
  }

  func seek(ms: Int) {
    guard hasMedia else { return }
    let time = CMTime(value: CMTimeValue(max(0, ms)), timescale: 1000)
    pendingSeek = time
    completed = false
    guard itemAttached else { return }
    seekGeneration += 1
    let generation = seekGeneration
    player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      self?.onMain { me in
        guard generation == me.seekGeneration else { return }
        me.pendingSeek = nil
        me.changed()
      }
    }
    changed()
  }

  func setSpeed(_ value: Float) {
    speed = value
    if #available(iOS 16.0, *) { player.defaultRate = value }
    if player.rate != 0 { player.rate = value }
    changed()
  }

  func setVolume(_ value: Float) {
    player.volume = value
    emitState()
  }

  func setLooping(_ value: Bool) {
    looping = value
    emitState()
  }

  func setMetadata(_ value: [String: Any]) {
    metadata = value
    host?.playerChanged(self)
  }

  func setSkipControls(next: Bool, previous: Bool) {
    skipNext = next
    skipPrevious = previous
    host?.playerChanged(self)
  }

  func setFit(_ fit: String?) {
    switch fit {
    case "cover": layerView.playerLayer.videoGravity = .resizeAspectFill
    case "fill": layerView.playerLayer.videoGravity = .resize
    default: layerView.playerLayer.videoGravity = .resizeAspect
    }
  }

  func setBackgroundPlayback(_ enabled: Bool) {
    backgroundPlayback = enabled
    guard inBackground, !pipActive else { return }
    if enabled {
      detachLayer()
    } else {
      // Switched off while the app is hidden: the sound stops now.
      pause()
    }
  }

  func dispose() {
    guard !disposed else { return }
    disposed = true
    loadGeneration += 1
    clearItemObservers()
    observations.forEach { $0.invalidate() }
    observations.removeAll()
    playerObservers.forEach(NotificationCenter.default.removeObserver)
    playerObservers.removeAll()
    if let timeObserver { player.removeTimeObserver(timeObserver) }
    timeObserver = nil
    if pipActive { pip?.stopPictureInPicture() }
    pip?.delegate = nil
    pip = nil
    player.pause()
    player.replaceCurrentItem(with: nil)
    layerView.playerLayer.player = nil
    layerView.removeFromSuperview()
  }

  // MARK: - Media

  private func url(of media: [String: Any]) -> URL? {
    guard let uri = media["uri"] as? String else { return nil }
    switch media["kind"] as? String {
    case "asset":
      return host?.assetURL(name: uri, package: media["package"] as? String)
    case "file":
      return uri.hasPrefix("/") ? URL(fileURLWithPath: uri) : URL(string: uri)
    default:
      return URL(string: uri)
    }
  }

  /// Joins a video-only stream with its audio stream into one item.
  private static func merge(
    video: AVURLAsset, audio: AVURLAsset, headers: [String: String]
  ) async throws -> AVPlayerItem {
    async let videoTracks = video.loadTracks(withMediaType: .video)
    async let audioTracks = audio.loadTracks(withMediaType: .audio)
    async let audioLength = length(of: audio, headers: headers)
    let duration = try await length(of: video, headers: headers)
    guard let videoTrack = try await videoTracks.first else {
      throw NSError(
        domain: "native_player", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "The video stream has no video track."])
    }
    let composition = AVMutableComposition()
    let target = composition.addMutableTrack(
      withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    try target?.insertTimeRange(
      CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)
    target?.preferredTransform = try await videoTrack.load(.preferredTransform)

    if let audioTrack = try await audioTracks.first {
      let audioDuration = try await audioLength
      let sound = composition.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
      try sound?.insertTimeRange(
        CMTimeRange(start: .zero, duration: CMTimeMinimum(duration, audioDuration)),
        of: audioTrack, at: .zero)
    }
    return AVPlayerItem(asset: composition)
  }

  /// How long `asset` really plays. AVFoundation counts a fragmented MP4
  /// that states its duration up front twice; see `MovieHeader`.
  private static func length(of asset: AVURLAsset, headers: [String: String]) async throws -> CMTime {
    let reported = try await asset.load(.duration)
    guard reported.isNumeric, try await asset.load(.containsFragments),
      let declared = await MovieHeader.fragmentedDuration(of: asset.url, headers: headers),
      // Only when the reported figure is clearly inflated.
      reported.seconds > declared.seconds * 1.5
    else { return reported }
    return declared
  }

  private func attach(_ item: AVPlayerItem) {
    // An adaptive stream starts with the first of its resolutions, which
    // the stream lists first because it is light and comes quickly, not
    // with one the player picks by a guess at the connection.
    item.startsOnFirstEligibleVariant = true
    // The largest picture wanted, by its long side; adaptive streams only.
    if let side = (media?["maxResolution"] as? NSNumber)?.doubleValue, side > 0 {
      item.preferredMaximumResolution = CGSize(width: side, height: side)
    }
    // Subtitles are drawn by Flutter, so they can look as the app wants;
    // the picture-in-picture window, where Flutter does not draw, shows
    // them itself.
    let output = AVPlayerItemLegibleOutput()
    output.suppressesPlayerRendering = !pipActive
    output.setDelegate(self, queue: .main)
    item.add(output)
    legibleOutput = output
    if let asset = item.asset as? AVURLAsset { inspect(asset, of: item) }
    itemObservations = [
      item.observe(\.status) { [weak self] item, _ in
        self?.onMain { $0.itemStatusChanged(item) }
      },
      item.observe(\.presentationSize) { [weak self] _, _ in
        self?.onMain { $0.changed() }
      },
      item.observe(\.duration) { [weak self] _, _ in
        self?.onMain { $0.changed() }
      },
    ]
    let center = NotificationCenter.default
    itemObservers = [
      center.addObserver(
        forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
      ) { [weak self] _ in
        self?.itemEnded()
      },
      center.addObserver(
        forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
      ) { [weak self] note in
        let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        self?.fail(error ?? NSError(domain: "native_player", code: 2))
      },
    ]
    if let start = pendingSeek {
      item.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
    }
    player.replaceCurrentItem(with: item)
    itemAttached = true
    if playRequested { startPlaying() }
    changed()
  }

  private func clearItemObservers() {
    itemObservations.forEach { $0.invalidate() }
    itemObservations.removeAll()
    itemObservers.forEach(NotificationCenter.default.removeObserver)
    itemObservers.removeAll()
    if let output = legibleOutput {
      output.setDelegate(nil, queue: nil)
      if let item = player.currentItem, item.outputs.contains(output) { item.remove(output) }
    }
    legibleOutput = nil
  }

  // MARK: - Resolutions and subtitles

  private func forgetTracks() {
    variants = [:]
    legibleGroup = nil
    legibleOptions = []
    quality = nil
    subtitle = nil
  }

  /// Finds out what the stream of `item` offers, and tells Dart.
  private func inspect(_ asset: AVURLAsset, of item: AVPlayerItem) {
    let generation = loadGeneration
    let variantsKey = "variants"
    let selectionKey = "availableMediaCharacteristicsWithMediaSelectionOptions"
    asset.loadValuesAsynchronously(forKeys: [variantsKey, selectionKey]) { [weak self] in
      DispatchQueue.main.async {
        guard let self, !self.disposed, generation == self.loadGeneration,
          item === self.player.currentItem
        else { return }
        let largest = (self.media?["maxResolution"] as? NSNumber)?.doubleValue ?? 0
        var found: [Int: (size: CGSize, bitrate: Double, frameRate: Double)] = [:]
        if asset.statusOfValue(forKey: variantsKey, error: nil) == .loaded {
          for variant in asset.variants {
            guard let video = variant.videoAttributes else { continue }
            let size = video.presentationSize
            let side = Int(min(size.width, size.height).rounded())
            if side <= 0 { continue }
            if largest > 0, max(size.width, size.height) > largest { continue }
            let bitrate = variant.peakBitRate ?? 0
            if let known = found[side], known.bitrate >= bitrate { continue }
            found[side] = (size, bitrate, video.nominalFrameRate ?? 0)
          }
        }
        self.variants = found
        if asset.statusOfValue(forKey: selectionKey, error: nil) == .loaded,
          let group = asset.mediaSelectionGroup(forMediaCharacteristic: .legible)
        {
          self.legibleGroup = group
          self.legibleOptions = AVMediaSelectionGroup.playableMediaSelectionOptions(
            from: group.options
          ).filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
        }
        // The app turns subtitles on, not the settings of the device.
        self.applySubtitle()
        self.applyQuality()
        self.emitTracks()
      }
    }
  }

  private func applyQuality() {
    guard let item = player.currentItem else { return }
    if let id = quality, let side = Int(id), let variant = variants[side] {
      item.preferredMaximumResolution = variant.size
    } else if let side = (media?["maxResolution"] as? NSNumber)?.doubleValue, side > 0 {
      item.preferredMaximumResolution = CGSize(width: side, height: side)
    } else {
      item.preferredMaximumResolution = .zero
    }
  }

  private func applySubtitle() {
    guard let item = player.currentItem, let group = legibleGroup else { return }
    var option: AVMediaSelectionOption?
    if let id = subtitle, let index = Int(id), legibleOptions.indices.contains(index) {
      option = legibleOptions[index]
    }
    if option == nil, !group.allowsEmptySelection { return }
    item.select(option, in: group)
  }

  /// Tells Dart what the stream offers: its resolutions, one for every short
  /// side ("720p"), and its subtitle tracks, by their place.
  private func emitTracks() {
    guard !disposed else { return }
    let qualities: [[String: Any]] = variants.keys.sorted().map { side in
      let variant = variants[side]!
      return [
        "id": String(side),
        "height": side,
        "width": Int(max(variant.size.width, variant.size.height).rounded()),
        "bitrate": Int(variant.bitrate),
        "frameRate": variant.frameRate,
      ]
    }
    let subtitles: [[String: Any]] = legibleOptions.enumerated().map { index, option in
      var track: [String: Any] = ["id": String(index), "label": option.displayName]
      if let language = option.extendedLanguageTag ?? option.locale?.identifier {
        track["language"] = language
      }
      return track
    }
    host?.emit([
      "event": "tracks", "id": id, "token": token,
      "qualities": qualities, "quality": quality,
      "subtitles": subtitles, "subtitle": subtitle,
    ])
  }

  private func emitCues(_ text: String) {
    guard !disposed else { return }
    host?.emit(["event": "cues", "id": id, "token": token, "text": text])
  }

  /// What the chosen subtitle track says now.
  func legibleOutput(
    _ output: AVPlayerItemLegibleOutput,
    didOutputAttributedStrings strings: [NSAttributedString],
    nativeSampleBuffers: [Any],
    forItemTime itemTime: CMTime
  ) {
    guard output === legibleOutput, subtitle != nil else { return }
    emitCues(
      strings
        .map { $0.string.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: "\n"))
  }

  func outputSequenceWasFlushed(_ output: AVPlayerItemOutput) {
    guard output === legibleOutput, subtitle != nil else { return }
    emitCues("")
  }

  private func startPlaying() {
    pausedByUser = false
    let session = AVAudioSession.sharedInstance()
    if session.category != .playback {
      try? session.setCategory(.playback, mode: .moviePlayback)
    }
    try? session.setActive(true)
    // Video cannot play behind the app with its layer attached.
    if inBackground, !pipActive, backgroundPlayback { detachLayer() }
    if #available(iOS 16.0, *) { player.defaultRate = speed }
    player.rate = speed
  }

  // MARK: - Player observations

  private func itemStatusChanged(_ item: AVPlayerItem) {
    guard item === player.currentItem else { return }
    switch item.status {
    case .readyToPlay:
      everReady = true
      pendingSeek = nil
    case .failed:
      fail(item.error ?? NSError(domain: "native_player", code: 3))
      return
    default:
      break
    }
    changed()
  }

  private func timeControlStatusChanged() {
    if player.timeControlStatus == .playing { reportFirstMove() }
    if itemAttached { playRequested = player.timeControlStatus != .paused }
    changed()
  }

  private func rateChanged(_ note: Notification) {
    guard let reason = note.userInfo?[AVPlayer.rateDidChangeReasonKey] as? AVPlayer.RateDidChangeReason
    else { return }
    if reason == .audioSessionInterrupted, player.rate == 0 {
      pausedByInterruption = true
    } else if reason == .appBackgrounded, player.rate == 0 {
      // The system paused the video because the app left the screen.
      pausedForBackground = true
      if inBackground, !settlePending { settleInBackground() }
    } else if reason == .setRateCalled, player.rate != 0, abs(player.rate - speed) > 0.01 {
      // The system's play button (picture-in-picture, lock screen) resumes
      // at normal speed.
      if #unavailable(iOS 16.0) { player.rate = speed }
    }
  }

  /// The position is reported four times a second while the video plays,
  /// so the first frames would go unreported for up to a quarter of a
  /// second after playback started. Reported as soon as it moves instead.
  private func reportFirstMove() {
    startGeneration += 1
    let generation = startGeneration
    let from = player.currentTime()
    func check(_ tries: Int) {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
        guard let self, !self.disposed, generation == self.startGeneration,
          self.player.timeControlStatus == .playing
        else { return }
        if self.player.currentTime() > from {
          self.emitState()
        } else if tries > 0 {
          check(tries - 1)
        }
      }
    }
    check(10)
  }

  private func itemEnded() {
    guard !disposed else { return }
    if looping {
      player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
      player.rate = speed
      return
    }
    completed = true
    playRequested = false
    host?.emit(["event": "completed", "id": id])
    changed()
  }

  private func fail(_ error: Error) {
    let ns = error as NSError
    let underlying = (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription
    fail(
      code: "\(ns.domain)(\(ns.code))",
      message: [ns.localizedDescription, underlying].compactMap { $0 }.joined(separator: " — "))
  }

  private func fail(code: String, message: String) {
    guard failure == nil else { return }
    failure = (code, message)
    playRequested = false
    player.pause()
    host?.emit(["event": "error", "id": id, "token": token, "code": code, "message": message])
    changed()
  }

  /// Whether a play button outside the app (lock screen, headset) may start
  /// playback: not while the app is hidden without background playback.
  var canStartFromSystem: Bool { !inBackground || backgroundPlayback || pipActive }

  /// "Next" or "previous" was pressed in the system's media controls.
  func skipRequested(next: Bool) {
    host?.emit(["event": next ? "skipToNext" : "skipToPrevious", "id": id])
  }

  /// Interrupted by a call or another app, and the interruption is over.
  func interruptionEnded(shouldResume: Bool) {
    guard pausedByInterruption else { return }
    pausedByInterruption = false
    if shouldResume, hasMedia, !completed, failure == nil { play() }
  }

  // MARK: - State for Dart

  private func changed() {
    emitState()
    host?.playerChanged(self)
  }

  func emitState() {
    guard !disposed else { return }
    let status: String
    if failure != nil {
      status = "error"
    } else if !hasMedia {
      status = "idle"
    } else if completed {
      status = "completed"
    } else if !everReady {
      status = "loading"
    } else {
      status = "ready"
    }
    let size = itemAttached ? player.currentItem?.presentationSize ?? .zero : .zero
    let waiting =
      hasMedia && failure == nil && !completed
      && (!everReady || player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
    host?.emit([
      "event": "state",
      "id": id,
      "token": token,
      "status": status,
      "playing": wantsToPlay,
      "buffering": waiting,
      "positionMs": Int(position * 1000),
      "durationMs": Int(duration * 1000),
      "bufferedMs": Int(buffered * 1000),
      "speed": Double(speed),
      "volume": Double(player.volume),
      "looping": looping,
      "live": isLive,
      "width": Int(size.width.rounded()),
      "height": Int(size.height.rounded()),
      "rotation": 0,
      "errorCode": failure?.code,
      "errorMessage": failure?.message,
      "pipActive": pipActive,
      "pipAvailable": pipAvailable,
    ])
  }

  private func onMain(_ body: @escaping (PlayerInstance) -> Void) {
    if Thread.isMainThread {
      if !disposed { body(self) }
    } else {
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.disposed else { return }
        body(self)
      }
    }
  }

  // MARK: - Flutter view

  /// Shows the picture in [view], the native side of a `NativePlayerView`.
  /// The view that had it until now gets it back when [view] goes.
  func attach(to view: UIView) {
    containers.removeAll { $0.view == nil || $0.view === view }
    containers.append(WeakView(view: view))
    show(in: view)
  }

  private func show(in view: UIView) {
    container = view
    layerView.removeFromSuperview()
    layerView.isHidden = false
    view.addSubview(layerView)
    setFrame(view.bounds)
    updateAutomaticPictureInPicture()
    emitState()
  }

  /// [view] is gone. The picture returns to the view that had it before (a
  /// full-screen page was closed); without one the layer waits for the next
  /// view, and while the video is in picture-in-picture it stays in the
  /// window, which the system requires.
  func detach(from view: UIView) {
    containers.removeAll { $0.view == nil || $0.view === view }
    guard container === view || layerView.superview === view else { return }
    if let below = containers.last?.view {
      show(in: below)
      return
    }
    container = nil
    layerView.removeFromSuperview()
    if pipActive { park() }
    updateAutomaticPictureInPicture()
    emitState()
  }

  func setFrame(_ frame: CGRect) {
    // Without this the picture trails the view when it is resized.
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layerView.frame = frame
    CATransaction.commit()
  }

  /// Behind the Flutter view, where it is in a window without being seen.
  private func park() {
    guard
      let window = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .flatMap(\.windows)
        .first(where: \.isKeyWindow)
    else { return }
    window.insertSubview(layerView, at: 0)
  }

  // MARK: - Background

  func appDidEnterBackground() {
    inBackground = true
    playingWhenHidden = wantsToPlay || pausedForBackground
    // In picture-in-picture the video is still on screen.
    guard !pipActive else { return }
    if automaticPictureInPictureArmed || (pausedForBackground && pipCouldStart) {
      // The window may be about to open; touching the layer now would stop
      // it. Decide once that is known.
      settlePending = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
        self?.settlePending = false
        self?.settleInBackground()
      }
    } else {
      settleInBackground()
    }
  }

  /// The app is hidden and no picture-in-picture window shows the video.
  private func settleInBackground() {
    guard inBackground, !pipActive, !disposed, hasMedia else { return }
    if backgroundPlayback {
      detachLayer()
      // The system pauses a video whose layer is attached when the app is
      // hidden; that was not the user's wish.
      if playingWhenHidden || pausedForBackground, !pausedByUser, !completed, failure == nil,
        itemAttached, player.rate == 0
      {
        player.rate = speed
      }
      pausedForBackground = false
    } else {
      playRequested = false
      player.pause()
      changed()
    }
  }

  func appWillEnterForeground() {
    inBackground = false
    pausedForBackground = false
    returnedFromBackground = true
    attachLayer()
  }

  func appDidBecomeActive() {
    guard returnedFromBackground else { return }
    returnedFromBackground = false
    // Back in the app with the video on screen: it continues there.
    if pipActive, container != nil, let pip, pip.isPictureInPictureActive {
      restoring = true
      pip.stopPictureInPicture()
    }
  }

  /// A video whose layer shows it is paused by the system once the app is
  /// hidden; without the layer the sound goes on.
  private func detachLayer() {
    if layerView.playerLayer.player != nil { layerView.playerLayer.player = nil }
  }

  private func attachLayer() {
    if layerView.playerLayer.player !== player { layerView.playerLayer.player = player }
  }

  // MARK: - Picture-in-picture

  func setPictureInPicture(enabled: Bool, autoEnter: Bool) {
    pictureInPicture = enabled
    autoEnterPictureInPicture = autoEnter
    if enabled, pip == nil, AVPictureInPictureController.isPictureInPictureSupported() {
      let controller = AVPictureInPictureController(playerLayer: layerView.playerLayer)
      controller?.delegate = self
      pip = controller
      if let controller {
        observations.append(
          controller.observe(\.isPictureInPicturePossible) { [weak self] _, _ in
            self?.onMain { $0.emitState() }
          })
      }
    }
    if !enabled, pipActive {
      restoring = true
      pip?.stopPictureInPicture()
    }
    updateAutomaticPictureInPicture()
    emitState()
  }

  /// Leaving the app starts picture-in-picture only while a view shows the
  /// video.
  private func updateAutomaticPictureInPicture() {
    pip?.canStartPictureInPictureAutomaticallyFromInline =
      pictureInPicture && autoEnterPictureInPicture && container != nil
  }

  /// Whether the window opens on its own when the user leaves the app.
  private var pipCouldStart: Bool {
    pip != nil && pictureInPicture && autoEnterPictureInPicture && container != nil
  }

  /// Whether leaving the app right now would open the window.
  private var automaticPictureInPictureArmed: Bool {
    pipCouldStart && (pip?.isPictureInPicturePossible ?? false) && wantsToPlay
  }

  func enterPictureInPicture() -> Bool {
    guard pictureInPicture, let pip, pip.isPictureInPicturePossible else { return false }
    if !pip.isPictureInPictureActive { pip.startPictureInPicture() }
    return true
  }

  func exitPictureInPicture() {
    guard pipActive, let pip else { return }
    restoring = true
    pip.stopPictureInPicture()
  }

  func pictureInPictureControllerWillStartPictureInPicture(
    _ controller: AVPictureInPictureController
  ) {
    pipActive = true
    legibleOutput?.suppressesPlayerRendering = false
    restoring = false
    attachLayer()
    host?.emit(["event": "pictureInPicture", "id": id, "change": "entered"])
    changed()
  }

  func pictureInPictureController(
    _ controller: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    NSLog("native_player: picture-in-picture failed to start: \(error)")
    pictureInPictureEnded(restored: true, returningToApp: false)
  }

  func pictureInPictureController(
    _ controller: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
      @escaping (Bool) -> Void
  ) {
    // The user asked to go back to the app.
    restoring = true
    completionHandler(true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(
    _ controller: AVPictureInPictureController
  ) {
    pictureInPictureEnded(restored: restoring, returningToApp: restoring)
  }

  /// [restored]: the video goes on, as opposed to closed with ✕.
  /// [returningToApp]: the app is coming to the front to show it.
  private func pictureInPictureEnded(restored: Bool, returningToApp: Bool) {
    guard pipActive else { return }
    pipActive = false
    legibleOutput?.suppressesPlayerRendering = true
    restoring = false
    if !restored {
      // Closed with ✕: the user is done watching.
      pausedByUser = true
      playRequested = false
      player.pause()
    }
    if container == nil { layerView.removeFromSuperview() }
    host?.emit([
      "event": "pictureInPicture", "id": id, "change": restored ? "restored" : "dismissed",
    ])
    changed()
    // The window was the only thing showing the video.
    if inBackground, !returningToApp { settleInBackground() }
  }
}
