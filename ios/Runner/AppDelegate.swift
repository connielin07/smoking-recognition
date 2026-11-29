import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    WatchMotionBridge.shared.activate()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
    if identifier == "com.smoking.research.upload.v1" {
      ResearchSync.shared.backgroundCompletion = completionHandler
      ResearchSync.shared.activate()
    } else { super.application(application, handleEventsForBackgroundURLSession: identifier, completionHandler: completionHandler) }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WatchMotionBridge")!
    WatchMotionBridge.shared.register(messenger: registrar.messenger())
    #if RESEARCH_DIAGNOSTICS
    ActivityTrainingBridge.shared.register(messenger: registrar.messenger())
    #endif
  }
}
