import AVFoundation
import Flutter
import UIKit

/// 通知提示音 / 来电铃声原生播放器（iOS）。
/// 使用系统 AVAudioPlayer 直接播放缓存的音频文件（Dart 通过 rootBundle 读入字节下发）：
///   - 同步解码预加载、play() 立即出声，不走 AVPlayer 异步 AVPlayerItem 状态机（避免短音频准备竞态与卡死）；
///   - 每次 play 前显式配置并 setActive(true) AVAudioSession(.playback, .mixWithOthers)：
///     静音键也能响，且接过语音电话（playAndRecord 会话被 deactivate）后能自动恢复；
///   - 播放失败把真实错误返回 Dart，试听可提示用户，不再静默无声。
/// 注：FlutterMethodChannel 的回调默认在主线程执行，不在类上标 @MainActor 以避免 Swift 6 并发隔离报错。
final class NotifySoundPlayer {
  private let channel: FlutterMethodChannel
  private var chimePlayer: AVAudioPlayer?
  private var ringPlayer: AVAudioPlayer?

  init(binaryMessenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.customservice.app/notify_sound",
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "released", message: "player released", details: nil))
        return
      }
      self.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "play":
      guard let args = call.arguments as? [String: Any],
            let name = args["name"] as? String,
            !name.isEmpty,
            let typedData = args["bytes"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "bad_args", message: "name and bytes are required", details: nil))
        return
      }
      let loop = (args["loop"] as? Bool) ?? false
      play(name: name, data: typedData.data, loop: loop, result: result)

    case "stop":
      let args = call.arguments as? [String: Any]
      let loop = (args?["loop"] as? Bool) ?? false
      if loop {
        stopRing()
      } else {
        stopChime()
      }
      result(true)

    case "mediaVolume":
      result(Double(AVAudioSession.sharedInstance().outputVolume))

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func play(name: String, data: Data, loop: Bool, result: @escaping FlutterResult) {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)

      let url = try cacheFileURL(name: name, data: data)
      let player: AVAudioPlayer
      if loop {
        stopRing()
        player = try AVAudioPlayer(contentsOf: url)
        player.numberOfLoops = -1
        ringPlayer = player
      } else {
        stopChime()
        player = try AVAudioPlayer(contentsOf: url)
        player.numberOfLoops = 0
        chimePlayer = player
      }
      player.volume = 1.0
      player.prepareToPlay()
      guard player.play() else {
        throw NSError(
          domain: "NotifySoundPlayer",
          code: 1,
          userInfo: [NSLocalizedDescriptionKey: "AVAudioPlayer.play() returned false"]
        )
      }
      result(true)
    } catch {
      result(FlutterError(code: "play_failed", message: error.localizedDescription, details: nil))
    }
  }

  /// 将 Dart 通过 rootBundle 读到的音频字节写到临时目录缓存文件（避免猜测 flutter_assets 目录位置）。
  private func cacheFileURL(name: String, data: Data) throws -> URL {
    let safeName = name.replacingOccurrences(of: "/", with: "_")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cs_sound_\(safeName)")
    let fm = FileManager.default
    var needsWrite = true
    if fm.fileExists(atPath: url.path),
       let attrs = try? fm.attributesOfItem(atPath: url.path),
       let size = attrs[.size] as? NSNumber {
      needsWrite = size.intValue != data.count
    }
    if needsWrite {
      try data.write(to: url, options: .atomic)
    }
    return url
  }

  private func stopChime() {
    chimePlayer?.stop()
    chimePlayer?.currentTime = 0
    chimePlayer = nil
  }

  private func stopRing() {
    ringPlayer?.stop()
    ringPlayer?.currentTime = 0
    ringPlayer = nil
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var notifySoundPlayer: NotifySoundPlayer?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)

    if let controller = window?.rootViewController as? FlutterViewController {
      notifySoundPlayer = NotifySoundPlayer(binaryMessenger: controller.binaryMessenger)
    } else {
      DispatchQueue.main.async { [weak self] in
        if let controller = self?.window?.rootViewController as? FlutterViewController {
          self?.notifySoundPlayer = NotifySoundPlayer(binaryMessenger: controller.binaryMessenger)
        }
      }
    }

    return result
  }
}
