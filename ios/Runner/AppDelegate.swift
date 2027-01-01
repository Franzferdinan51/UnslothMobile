import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bgTask: UIBackgroundTaskIdentifier = .invalid
  private var bgChannel: FlutterMethodChannel?
  private var bgNoticeId: Int = 0x554E02

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Route notifications through FlutterAppDelegate/plugins so
    // flutter_local_notifications can present banners while the app is in the
    // foreground and deliver taps to Dart.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UnslothBackground") {
      let channel = FlutterMethodChannel(
        name: "unsloth/background", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(nil); return }
        switch call.method {
        case "begin":
          self.beginBackgroundWork()
          result(true)
        case "end":
          self.endBackgroundWork()
          result(true)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      bgChannel = channel
    }
  }

  /// Keeps the app (and the reply stream) alive for the OS grace period after
  /// it is backgrounded — Hermex's beginBackgroundTask trick. If the grace
  /// period runs out mid-reply, post a local notice so the user knows.
  private func beginBackgroundWork() {
    guard bgTask == .invalid else { return }
    bgTask = UIApplication.shared.beginBackgroundTask(withName: "Reply generation") { [weak self] in
      guard let self = self else { return }
      self.endBackgroundWork()
      self.postStillGeneratingNotice()
    }
  }

  private func endBackgroundWork() {
    guard bgTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(bgTask)
    bgTask = .invalid
  }

  private func postStillGeneratingNotice() {
    let content = UNMutableNotificationContent()
    content.title = "Reply still generating"
    content.body = "Open Unsloth Studio to pick it up where it left off."
    content.sound = .default
    let request = UNNotificationRequest(
      identifier: "unsloth.stillgenerating",
      content: content,
      trigger: nil)
    UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
  }
}
