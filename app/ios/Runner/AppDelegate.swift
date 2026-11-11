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
