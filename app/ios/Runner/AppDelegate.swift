import Flutter
import UIKit
import UserNotifications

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
