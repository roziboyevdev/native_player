import Flutter
import UIKit

/// Tells when the device itself, not the app's screen, is held a given way.
///
/// After full screen the app is held upright while the phone may still lie
/// on its side in the hand; the app lets every orientation back only once
/// the phone is turned upright too, or it would turn straight back to the
/// side.
final class DeviceTurnWatcher {
  private struct Waiter {
    let lying: Bool
    let result: FlutterResult
  }

  private var waiters: [Waiter] = []
  private var observer: NSObjectProtocol?
  private var generating = false

  /// Answers `true` once the device lies on its side ([lying]) or stands
  /// upright (otherwise). Lying flat on a table counts as both.
  func wait(lying: Bool, _ result: @escaping FlutterResult) {
    let device = UIDevice.current
    if !generating {
      device.beginGeneratingDeviceOrientationNotifications()
      generating = true
    }
    if matches(device.orientation, lying: lying) {
      result(true)
      stopIfIdle()
      return
    }
    waiters.append(Waiter(lying: lying, result: result))
    if observer == nil {
      observer = NotificationCenter.default.addObserver(
        forName: UIDevice.orientationDidChangeNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in self?.turned() }
    }
  }

  /// Lets go of every waiter (hot restart, engine gone).
  func cancel() {
    let pending = waiters
    waiters = []
    pending.forEach { $0.result(false) }
    stopIfIdle()
  }

  private func turned() {
    let orientation = UIDevice.current.orientation
    let (done, left) = waiters.reduce(into: ([Waiter](), [Waiter]())) {
      if matches(orientation, lying: $1.lying) { $0.0.append($1) } else { $0.1.append($1) }
    }
    waiters = left
    done.forEach { $0.result(true) }
    stopIfIdle()
  }

  private func matches(_ orientation: UIDeviceOrientation, lying: Bool) -> Bool {
    switch orientation {
    case .faceUp, .faceDown: return true
    case .landscapeLeft, .landscapeRight: return lying
    case .portrait, .portraitUpsideDown: return !lying
    // Not known yet: the first notification tells.
    default: return false
    }
  }

  private func stopIfIdle() {
    guard waiters.isEmpty else { return }
    if let observer {
      NotificationCenter.default.removeObserver(observer)
      self.observer = nil
    }
    if generating {
      UIDevice.current.endGeneratingDeviceOrientationNotifications()
      generating = false
    }
  }
}
