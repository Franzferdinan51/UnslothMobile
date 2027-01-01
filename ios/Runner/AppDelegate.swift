import AVFoundation
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bgTask: UIBackgroundTaskIdentifier = .invalid
  private var bgChannel: FlutterMethodChannel?
  private var videoChannel: FlutterMethodChannel?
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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UnslothVideoFrames") {
      let channel = FlutterMethodChannel(
        name: "com.duckets.unsloth/video_frames", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "extractFrames" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let args = call.arguments as? [String: Any]
        let path = args?["path"] as? String ?? ""
        let count = args?["count"] as? Int ?? 6
        let maxHeight = args?["maxHeight"] as? Int ?? 512
        DispatchQueue.global(qos: .userInitiated).async {
          let out = AppDelegate.extractVideoFrames(path: path, count: count, maxHeight: maxHeight)
          DispatchQueue.main.async { result(out) }
        }
      }
      videoChannel = channel
    }
  }

  /// Samples up to `count` JPEG frames evenly across a video (AVAssetImageGenerator).
  /// Returns {durationMs, frames: [Data]} or nil when nothing could be decoded.
  private static func extractVideoFrames(path: String, count: Int, maxHeight: Int) -> [String: Any]? {
    if path.isEmpty { return nil }
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let durSec = CMTimeGetSeconds(asset.duration)
    let durMs = (durSec.isFinite && durSec > 0) ? Int(durSec * 1000.0) : 0
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: maxHeight * 2, height: maxHeight)
    gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
    gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
    let n: Int
    if durMs <= 0 { n = 1 } else if durMs < 2500 { n = 2 } else { n = count }
    var frames: [FlutterStandardTypedData] = []
    for i in 0..<n {
      let t: Double = n == 1 ? 0 : Double(max(durMs - 120, 0)) * Double(i) / Double(n - 1) / 1000.0
      let time = CMTime(seconds: t, preferredTimescale: 600)
      if let cg = try? gen.copyCGImage(at: time, actualTime: nil) {
        if let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.8) {
          frames.append(FlutterStandardTypedData(bytes: data))
        }
      }
    }
    if frames.isEmpty { return nil }
    return ["durationMs": durMs, "frames": frames]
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
