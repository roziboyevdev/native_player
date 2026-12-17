import MediaPlayer
import UIKit

/// The lock screen, Control Center and headset buttons, for the player that
/// started playing last.
final class NowPlayingCenter {
  private weak var current: PlayerInstance?
  private var targets: [(MPRemoteCommand, Any)] = []

  private var artworkURL: String?
  private var artwork: MPMediaItemArtwork?
  private var artworkTask: URLSessionDataTask?

  /// Shows [player], or clears the controls when it is nil.
  func update(_ player: PlayerInstance?) {
    current = player
    guard let player else {
      clear()
      return
    }
    register()

    let commands = MPRemoteCommandCenter.shared()
    let skips = player.skipNext || player.skipPrevious
    commands.nextTrackCommand.isEnabled = player.skipNext
    commands.previousTrackCommand.isEnabled = player.skipPrevious
    // The lock screen has one pair of side buttons: tracks or ±10 s.
    commands.skipForwardCommand.isEnabled = !skips && !player.isLive
    commands.skipBackwardCommand.isEnabled = !skips && !player.isLive
    commands.changePlaybackPositionCommand.isEnabled = !player.isLive

    var info: [String: Any] = [
      MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position,
      MPNowPlayingInfoPropertyPlaybackRate: player.isAdvancing ? Double(player.speed) : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(player.speed),
      MPNowPlayingInfoPropertyIsLiveStream: player.isLive,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    if player.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = player.duration }
    if let title = player.metadata["title"] as? String { info[MPMediaItemPropertyTitle] = title }
    if let artist = player.metadata["artist"] as? String {
      info[MPMediaItemPropertyArtist] = artist
    }
    if let album = player.metadata["album"] as? String {
      info[MPMediaItemPropertyAlbumTitle] = album
    }
    loadArtwork(player.metadata["artworkUrl"] as? String)
    if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }

  private func clear() {
    guard !targets.isEmpty else { return }
    for (command, target) in targets { command.removeTarget(target) }
    targets.removeAll()
    artworkTask?.cancel()
    artworkURL = nil
    artwork = nil
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
  }

  private func register() {
    guard targets.isEmpty else { return }
    let commands = MPRemoteCommandCenter.shared()

    add(commands.playCommand) { player, _ in
      guard player.canStartFromSystem else { return .commandFailed }
      player.play()
      return .success
    }
    add(commands.pauseCommand) { player, _ in
      player.pause()
      return .success
    }
    add(commands.togglePlayPauseCommand) { player, _ in
      if player.wantsToPlay {
        player.pause()
      } else {
        guard player.canStartFromSystem else { return .commandFailed }
        player.play()
      }
      return .success
    }
    add(commands.changePlaybackPositionCommand) { player, event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      player.seek(ms: Int(event.positionTime * 1000))
      return .success
    }
    commands.skipForwardCommand.preferredIntervals = [10]
    add(commands.skipForwardCommand) { player, _ in
      player.seek(ms: Int((player.position + 10) * 1000))
      return .success
    }
    commands.skipBackwardCommand.preferredIntervals = [10]
    add(commands.skipBackwardCommand) { player, _ in
      player.seek(ms: Int(max(0, player.position - 10) * 1000))
      return .success
    }
    add(commands.nextTrackCommand) { player, _ in
      player.skipRequested(next: true)
      return .success
    }
    add(commands.previousTrackCommand) { player, _ in
      player.skipRequested(next: false)
      return .success
    }
  }

  private func add(
    _ command: MPRemoteCommand,
    handler: @escaping (PlayerInstance, MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
  ) {
    let target = command.addTarget { [weak self] event in
      guard let player = self?.current else { return .noActionableNowPlayingItem }
      return handler(player, event)
    }
    targets.append((command, target))
  }

  private func loadArtwork(_ url: String?) {
    guard url != artworkURL else { return }
    artworkURL = url
    artwork = nil
    artworkTask?.cancel()
    guard let url, let location = URL(string: url) else { return }
    if location.isFileURL {
      if let image = UIImage(contentsOfFile: location.path) { artwork = Self.artwork(image) }
      return
    }
    let task = URLSession.shared.dataTask(with: location) { [weak self] data, _, _ in
      guard let data, let image = UIImage(data: data) else { return }
      DispatchQueue.main.async {
        guard let self, self.artworkURL == url else { return }
        self.artwork = Self.artwork(image)
        self.update(self.current)
      }
    }
    artworkTask = task
    task.resume()
  }

  private static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
  }
}
