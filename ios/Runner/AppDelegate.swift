import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Geçici: flutter_contacts 1.x register sırasında delegate.window'u zorla açıyor.
    // UIScene ile window nil olduğundan yer tutucu veriyoruz. flutter_contacts 2.x'e geçince kaldırın.
    let needsPlaceholder = window == nil
    if needsPlaceholder {
      let placeholder = UIWindow(frame: UIScreen.main.bounds)
      placeholder.rootViewController = UIViewController()
      window = placeholder
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if needsPlaceholder {
      window = nil
    }
  }
}
