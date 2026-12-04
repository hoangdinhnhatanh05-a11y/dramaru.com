import Flutter
import UIKit
import UserNotifications
import StoreKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    StoreBillingGate.holdBackRegistration()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    ScreenCaptureProtection.shared.register(with: engineBridge.pluginRegistry)
    StoreBillingGate.listen(on: engineBridge.pluginRegistry)
    ReaderAccountLinkBridge.register(with: engineBridge.pluginRegistry)
    AppInfoBridge.register(with: engineBridge.pluginRegistry)
    PushTokenBridge.shared.register(with: engineBridge.pluginRegistry)
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
    PushTokenBridge.shared.updateToken(hex)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    PushTokenBridge.shared.reportFailure()
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.trigger is UNPushNotificationTrigger {
      if #available(iOS 14.0, *) {
        completionHandler([.banner, .list, .sound])
      } else {
        completionHandler([.alert, .sound])
      }
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.notification.request.trigger is UNPushNotificationTrigger {
      PushTokenBridge.shared.deliverTap(response.notification.request.content.userInfo)
      completionHandler()
      return
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }
}

// Native APNs token & remote notification tap bridge (zero third-party SDKs).
final class PushTokenBridge {
  static let shared = PushTokenBridge()
  private var channel: FlutterMethodChannel?
  private var cachedToken: String?
  private var initialPayload: String?
  private var dartListening = false
  private var pendingCallbacks: [FlutterResult] = []

  private var environment: String {
    #if DEBUG
    return "sandbox"
    #else
    return "production"
    #endif
  }

  private var tokenMap: [String: String]? {
    guard let token = cachedToken else { return nil }
    return ["token": token, "environment": environment]
  }

  func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "PushTokenBridge") else { return }
    let channel = FlutterMethodChannel(name: "dramaru/push_token", binaryMessenger: registrar.messenger())
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "register":
        if let existing = self.tokenMap {
          DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
          result(existing)
          return
        }
        self.pendingCallbacks.append(result)
        DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
      case "getToken":
        result(self.tokenMap)
      case "getInitialPayload":
        self.dartListening = true
        let payload = self.initialPayload
        self.initialPayload = nil
        result(payload)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func updateToken(_ hex: String) {
    guard !hex.isEmpty else { return }
    cachedToken = hex
    let map = ["token": hex, "environment": environment]
    let callbacks = pendingCallbacks
    pendingCallbacks.removeAll()
    DispatchQueue.main.async {
      for cb in callbacks { cb(map) }
      self.channel?.invokeMethod("onToken", arguments: map)
    }
  }

  func reportFailure() {
    let callbacks = pendingCallbacks
    pendingCallbacks.removeAll()
    DispatchQueue.main.async {
      for cb in callbacks { cb(self.tokenMap) }
    }
  }

  func deliverTap(_ userInfo: [AnyHashable: Any]) {
    guard let kind = userInfo["kind"] as? String,
          let user = userInfo["user"] as? String,
          !kind.isEmpty, !user.isEmpty else { return }
    var dict: [String: Any] = ["v": 1, "kind": kind, "user": user]
    if let drama = userInfo["drama"] as? String, !drama.isEmpty {
      dict["drama"] = drama
    }
    guard let data = try? JSONSerialization.data(withJSONObject: dict),
          let json = String(data: data, encoding: .utf8) else { return }
    DispatchQueue.main.async {
      if self.dartListening, let channel = self.channel {
        channel.invokeMethod("onTap", arguments: json)
      } else {
        self.initialPayload = json
      }
    }
  }
}

// The build number (CFBundleVersion, the number after + in pubspec.yaml) for
// the server's forced / offered update check (get_app_config).
enum AppInfoBridge {
  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "AppInfoBridge") else { return }
    let channel = FlutterMethodChannel(name: "dramaru/app_info", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "build" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let value = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
      result(value.flatMap { Int($0) })
    }
  }
}

// Apple's approved reader account link: never fall back to UIApplication.open.
// Without a configured plist and StoreKit eligibility, no URL reaches Flutter.
enum ReaderAccountLinkBridge {
  private static var opening = false
  private static var eligibleURL: String?

  static func configuredURL(in info: [String: Any]) -> String? {
    guard let links = info["SKExternalLinkAccount"] as? [String: String],
      let value = links["*"], !value.isEmpty, value.utf8.count <= 1000,
      value.unicodeScalars.allSatisfy({ $0.isASCII }),
      let url = URLComponents(string: value), url.scheme == "https",
      let host = url.host, !host.isEmpty, host != "localhost", !host.hasSuffix(".local"),
      url.query == nil, url.fragment == nil, url.user == nil, url.password == nil,
      links.values.allSatisfy({ $0 == value })
    else { return nil }
    // One static account destination for all storefronts in this build.
    return value
  }

  @MainActor
  private static func availableURL() async -> String? {
    guard #available(iOS 16.0, *),
      let url = configuredURL(in: Bundle.main.infoDictionary ?? [:]),
      AppStore.canMakePayments, await ExternalLinkAccount.canOpen
    else { return nil }
    return url
  }

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "ReaderAccountLinkBridge") else { return }
    let channel = FlutterMethodChannel(name: "dramaru/reader_account_link", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      Task { @MainActor in
        switch call.method {
        case "availableUrl":
          eligibleURL = await availableURL()
          result(eligibleURL)
        case "open":
          guard #available(iOS 16.0, *), !opening,
            let expected = call.arguments as? String
          else {
            result(FlutterError(code: "UNAVAILABLE", message: "Account link is unavailable", details: nil))
            return
          }
          opening = true
          defer { opening = false }
          guard expected == eligibleURL, AppStore.canMakePayments,
            expected == configuredURL(in: Bundle.main.infoDictionary ?? [:]) else {
            result(FlutterError(code: "UNAVAILABLE", message: "Account link is unavailable", details: nil))
            return
          }
          do {
            // StoreKit shows the required disclosure and opens the configured
            // website in the default browser only after the user's choice.
            try await ExternalLinkAccount.open()
            result(true)
          } catch StoreKitError.userCancelled {
            result(false)
          } catch {
            result(FlutterError(code: "OPEN_FAILED", message: "Could not open account link", details: nil))
          }
        default: result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}

// The in_app_purchase plugin starts StoreKit (a payment queue transaction
// observer) as soon as it is registered. Only builds with
// PAYMENT_PROVIDER=iap sell through the App Store, so its registration is
// held back until the Dart side asks for it (store_service.dart, channel
// "dramaru/store_billing"); other builds never start StoreKit.
enum StoreBillingGate {
  private typealias Register = @convention(c) (AnyClass, Selector, FlutterPluginRegistrar) -> Void

  private static let selector = NSSelectorFromString("registerWithRegistrar:")
  private static var original: IMP?
  private static var heldRegistrar: FlutterPluginRegistrar?
  private static var enabled = false

  static func holdBackRegistration() {
    guard original == nil,
      let plugin = NSClassFromString("in_app_purchase_storekit.InAppPurchasePlugin"),
      let method = class_getClassMethod(plugin, selector)
    else {
      return
    }
    let hold: @convention(block) (AnyClass, FlutterPluginRegistrar) -> Void = { _, registrar in
      heldRegistrar = registrar
    }
    original = method_setImplementation(method, imp_implementationWithBlock(hold))
  }

  static func listen(on registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "StoreBillingGate") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "dramaru/store_billing", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "enable" else {
        result(FlutterMethodNotImplemented)
        return
      }
      enable()
      result(nil)
    }
  }

  private static func enable() {
    guard !enabled, let original = original, let registrar = heldRegistrar,
      let plugin = NSClassFromString("in_app_purchase_storekit.InAppPurchasePlugin")
    else {
      return
    }
    enabled = true
    unsafeBitCast(original, to: Register.self)(plugin, selector, registrar)
  }
}
