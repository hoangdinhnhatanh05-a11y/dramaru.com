import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if let window = window {
      ScreenCaptureProtection.shared.attach(to: window)
    }
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    ScreenCaptureProtection.shared.setForeground(true)
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    ScreenCaptureProtection.shared.setForeground(false)
    super.sceneWillResignActive(scene)
  }

  override func sceneDidDisconnect(_ scene: UIScene) {
    ScreenCaptureProtection.shared.detach()
    super.sceneDidDisconnect(scene)
  }
}

// Public UIKit capture APIs only. iOS cannot disable the system recorder or
// prevent ordinary screenshots. The native cover is installed synchronously;
// Dart is notified separately to stop every player (including its audio).
final class ScreenCaptureProtection {
  static let shared = ScreenCaptureProtection()
  private weak var contentWindow: UIWindow?
  private var monitor: CaptureMonitorView?
  private var coverWindow: UIWindow?
  private var channel: FlutterMethodChannel?
  private var notificationObserver: NSObjectProtocol?
  private var foreground = false
  private(set) var captured = false
  var onCaptureChanged: ((Bool) -> Void)?

  var isCovered: Bool { coverWindow?.isHidden == false }

  func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "ScreenCaptureProtection") else { return }
    let channel = FlutterMethodChannel(name: "dramaru/screen_protection",
                                      binaryMessenger: registrar.messenger())
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "isCaptured" else { result(FlutterMethodNotImplemented); return }
      guard let self = self else {
        result(FlutterError(code: "PROTECTION_UNAVAILABLE", message: nil, details: nil)); return
      }
      self.refresh()
      result(self.captured)
    }
  }

  func attach(to window: UIWindow) {
    detach()
    contentWindow = window
    let monitor = CaptureMonitorView(frame: .zero)
    monitor.isUserInteractionEnabled = false
    monitor.onChange = { [weak self] in self?.refresh() }
    self.monitor = monitor
    window.addSubview(monitor)

    let cover: UIWindow
    if let scene = window.windowScene {
      cover = UIWindow(windowScene: scene)
    } else {
      cover = UIWindow(frame: window.bounds)
    }
    cover.frame = window.bounds
    cover.windowLevel = .alert + 1
    cover.backgroundColor = .black
    cover.rootViewController = CaptureCoverController()
    cover.isUserInteractionEnabled = true
    cover.accessibilityViewIsModal = true
    coverWindow = cover

    notificationObserver = NotificationCenter.default.addObserver(
      forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.refresh() }
    refresh()
  }

  func setForeground(_ value: Bool) {
    foreground = value
    refresh()
  }

  func refresh() {
    let screenCaptured = (contentWindow?.screen ?? UIScreen.main).isCaptured
    let sceneCaptured: Bool
    if #available(iOS 17.0, *), let window = contentWindow {
      sceneCaptured = window.traitCollection.sceneCaptureState == .active
    } else {
      sceneCaptured = false
    }
    let next = screenCaptured || sceneCaptured
    let changed = next != captured
    captured = next
    let covered = captured || !foreground
    // Never animate: even a fading layer can expose recorded frames.
    UIView.performWithoutAnimation {
      (coverWindow?.rootViewController as? CaptureCoverController)?.showCaptureMessage(captured)
      coverWindow?.isHidden = !covered
      contentWindow?.accessibilityElementsHidden = covered
      if covered { contentWindow?.endEditing(true) }
    }
    if changed {
      channel?.invokeMethod("captureChanged", arguments: captured)
      onCaptureChanged?(captured)
    }
  }

  func detach() {
    if let observer = notificationObserver { NotificationCenter.default.removeObserver(observer) }
    notificationObserver = nil
    monitor?.removeFromSuperview()
    monitor = nil
    coverWindow?.isHidden = true
    coverWindow = nil
    contentWindow?.accessibilityElementsHidden = false
    contentWindow = nil
    foreground = false
  }
}

private final class CaptureMonitorView: UIView {
  var onChange: (() -> Void)?
  override init(frame: CGRect) {
    super.init(frame: frame)
    if #available(iOS 17.0, *) {
      registerForTraitChanges([UITraitSceneCaptureState.self]) {
        (view: CaptureMonitorView, _: UITraitCollection) in view.onChange?()
      }
    }
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func didMoveToWindow() { super.didMoveToWindow(); onChange?() }
}

private final class CaptureCoverController: UIViewController {
  private let message = UILabel()
  override func loadView() {
    view = UIView()
    view.backgroundColor = .black
    message.textColor = .white
    message.textAlignment = .center
    message.font = .preferredFont(forTextStyle: .headline)
    message.adjustsFontForContentSizeCategory = true
    message.numberOfLines = 0
    message.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(message)
    NSLayoutConstraint.activate([
      message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      message.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
      message.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32)
    ])
  }
  func showCaptureMessage(_ captured: Bool) {
    loadViewIfNeeded()
    message.text = captured
      ? "Просмотр приостановлен\n\nОстановите запись или трансляцию экрана, чтобы продолжить."
      : "DramaRU"
  }
  override var prefersStatusBarHidden: Bool { true }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
}
