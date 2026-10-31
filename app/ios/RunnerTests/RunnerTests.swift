import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  func testReaderAccountLinkRequiresAStaticHttpsDestination() {
    let valid = "https://drama.example.test/account/"
    XCTAssertEqual(ReaderAccountLinkBridge.configuredURL(in: ["SKExternalLinkAccount": ["*": valid]]), valid)
    XCTAssertNil(ReaderAccountLinkBridge.configuredURL(in: [:]))
    for invalid in ["http://drama.example.test/account/", "https://localhost/account/",
      "https://drama.example.test/account/?email=private", "https://drama.example.test/account/#offer",
      "https://user:password@drama.example.test/account/", "not a URL"] {
      XCTAssertNil(ReaderAccountLinkBridge.configuredURL(in: ["SKExternalLinkAccount": ["*": invalid]]))
    }
    XCTAssertNil(ReaderAccountLinkBridge.configuredURL(in: ["SKExternalLinkAccount": ["RU": valid]]))
    XCTAssertNil(ReaderAccountLinkBridge.configuredURL(in: ["SKExternalLinkAccount": ["*": valid, "RU": "https://other.example.test/"]]))
  }

  @MainActor
  func testNativeCoverFollowsSceneCaptureAndAppSwitcherState() throws {
    guard #available(iOS 17.0, *) else { throw XCTSkip("Scene capture traits require iOS 17") }
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = UIViewController()
    window.isHidden = false
    let protection = ScreenCaptureProtection()
    var changes: [Bool] = []
    protection.onCaptureChanged = { changes.append($0) }
    defer { protection.detach(); window.isHidden = true }

    window.traitOverrides.sceneCaptureState = .inactive
    protection.attach(to: window)
    protection.setForeground(true)
    XCTAssertFalse(protection.isCovered)

    window.traitOverrides.sceneCaptureState = .active
    protection.refresh()
    XCTAssertTrue(protection.captured)
    XCTAssertTrue(protection.isCovered)
    XCTAssertTrue(window.accessibilityElementsHidden)
    XCTAssertEqual(changes.last, true)

    protection.setForeground(false)
    window.traitOverrides.sceneCaptureState = .inactive
    protection.refresh()
    XCTAssertFalse(protection.captured)
    XCTAssertTrue(protection.isCovered, "App-switcher preview stays covered")
    protection.setForeground(true)
    XCTAssertFalse(protection.isCovered)
    XCTAssertFalse(window.accessibilityElementsHidden)
    XCTAssertEqual(changes, [true, false])
  }

  @MainActor
  func testAlreadyCapturedAtConnectionIsCoveredImmediately() throws {
    guard #available(iOS 17.0, *) else { throw XCTSkip("Scene capture traits require iOS 17") }
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = UIViewController()
    window.traitOverrides.sceneCaptureState = .active
    let protection = ScreenCaptureProtection()
    defer { protection.detach() }
    protection.attach(to: window)
    protection.setForeground(true)
    XCTAssertTrue(protection.captured)
    XCTAssertTrue(protection.isCovered)
  }

  @MainActor
  func testCaptureTraitIsObservedWithoutLeavingTheApp() async throws {
    guard #available(iOS 17.0, *) else { throw XCTSkip("Scene capture traits require iOS 17") }
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = UIViewController()
    window.isHidden = false
    window.traitOverrides.sceneCaptureState = .inactive
    let protection = ScreenCaptureProtection()
    defer { protection.detach(); window.isHidden = true }
    protection.attach(to: window)
    protection.setForeground(true)
    let changed = expectation(description: "Capture trait observer called")
    protection.onCaptureChanged = { active in if active { changed.fulfill() } }
    window.traitOverrides.sceneCaptureState = .active
    window.layoutIfNeeded()
    await fulfillment(of: [changed], timeout: 2)
    XCTAssertTrue(protection.isCovered)
  }
}
