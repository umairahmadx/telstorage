import Flutter
import UIKit
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    // The WorkManager background isolate runs its own Flutter engine. It must
    // register plugins there too, or path_provider / flutter_secure_storage /
    // photo_manager are unavailable and the backup pass fails at
    // Hive.initFlutter() and the keychain read. Registering the generated
    // plugins is the standard headless-engine setup.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }

    // BGTaskScheduler only delivers a task to a relaunched app if its launch
    // handler was registered during application(_:didFinishLaunchingWithOptions:).
    // Re-register handlers for identifiers scheduled in previous sessions.
    WorkmanagerPlugin.registerLaunchHandlers()

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
