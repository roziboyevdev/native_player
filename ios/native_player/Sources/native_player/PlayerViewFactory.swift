import Flutter
import UIKit

/// Creates the native side of a `NativePlayerView`.
final class PlayerViewFactory: NSObject, FlutterPlatformViewFactory {
  private let player: (Int) -> PlayerInstance?

  init(player: @escaping (Int) -> PlayerInstance?) {
    self.player = player
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    let arguments = args as? [String: Any]
    let instance = (arguments?["id"] as? Int).flatMap(player)
    instance?.setFit(arguments?["fit"] as? String)
    return PlayerPlatformView(frame: frame, player: instance)
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

/// A slot in the Flutter view hierarchy that borrows the player's layer for
/// as long as the widget exists.
final class PlayerPlatformView: NSObject, FlutterPlatformView {
  private let container: PlayerContainerView
  private weak var player: PlayerInstance?

  init(frame: CGRect, player: PlayerInstance?) {
    container = PlayerContainerView(frame: frame)
    self.player = player
    super.init()
    container.player = player
    player?.attach(to: container)
  }

  func view() -> UIView { container }

  deinit {
    // Flutter releases platform views on the main thread.
    player?.detach(from: container)
  }
}

final class PlayerContainerView: UIView {
  weak var player: PlayerInstance?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isUserInteractionEnabled = false
    clipsToBounds = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let player, player.layerView.superview === self else { return }
    player.setFrame(bounds)
  }
}
