import AVFoundation
import Flutter
import LocalAuthentication
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, FlutterStreamHandler {
  private var audioEngine: AVAudioEngine?
  private var audioFile: AVAudioFile?
  private var audioPlayer: AVAudioPlayer?
  private var pcmConverter: AVAudioConverter?
  private var pcmTargetFormat: AVAudioFormat?
  private var pcmSink: FlutterEventSink?
  private var currentOutputPath: String = ""
  private var currentLevel: Double = 0.0
  private var isPaused: Bool = false
  private var isMicMuted: Bool = false
  private var micEnabled: Bool = true

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    pcmSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    pcmSink = nil
    return nil
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()
    let pcmChannel = FlutterEventChannel(
      name: "com.voxbar.app/audio_pcm",
      binaryMessenger: messenger
    )
    pcmChannel.setStreamHandler(self)

    let channel = FlutterMethodChannel(
      name: "com.voxbar.app/audio_capture",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "DISPOSED", message: "AppDelegate unavailable", details: nil))
        return
      }
      switch call.method {
      case "startCapture":
        let args = call.arguments as? [String: Any]
        let outputPath = (args?["outputPath"] as? String)
          ?? (NSTemporaryDirectory() + "voxbar_capture.wav")
        self.micEnabled = (args?["micEnabled"] as? Bool) ?? true
        self.isMicMuted = false
        let started = self.startCapture(outputPath: outputPath)
        result([
          "ok": started,
          "filePath": self.currentOutputPath,
          "engine": "iOS AVAudioEngine (16kHz PCM)"
        ])
      case "pauseCapture":
        self.isPaused = true
        self.currentLevel = 0.0
        result(nil)
      case "resumeCapture":
        self.isPaused = false
        result(nil)
      case "stopCapture":
        let path = self.stopCapture()
        result(["filePath": path])
      case "getAudioLevel":
        result(self.currentLevel)
      case "getAudioLevels":
        result(["mic": self.currentLevel, "system": 0.0])
      case "setMicMuted":
        let args = call.arguments as? [String: Any]
        let muted = (args?["muted"] as? Bool) ?? false
        self.isMicMuted = muted
        if muted { self.currentLevel = 0.0 }
        result(muted)
      case "setCaptureStreamEnabled":
        let args = call.arguments as? [String: Any]
        let ch = (args?["channel"] as? String) ?? "mic"
        let en = (args?["enabled"] as? Bool) ?? true
        if ch == "mic" {
          self.micEnabled = en
          if !en { self.currentLevel = 0.0 }
        }
        result(en)
      case "listDevices":
        result(self.listDevices())
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let playbackChannel = FlutterMethodChannel(
      name: "com.voxbar.app/audio_playback",
      binaryMessenger: messenger
    )
    playbackChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "play":
        let path = (args?["path"] as? String) ?? ""
        let posMs = (args?["positionMs"] as? Int) ?? 0
        let speed = Float((args?["speed"] as? Double) ?? 1.0)
        result(self.playAudio(path: path, positionMs: posMs, speed: speed))
      case "pause":
        self.audioPlayer?.pause()
        result(true)
      case "stop":
        self.audioPlayer?.stop()
        self.audioPlayer = nil
        result(true)
      case "seek":
        let posMs = (args?["positionMs"] as? Int) ?? 0
        self.audioPlayer?.currentTime = Double(posMs) / 1000.0
        result(true)
      case "setSpeed":
        let speed = Float((args?["speed"] as? Double) ?? 1.0)
        self.audioPlayer?.enableRate = true
        self.audioPlayer?.rate = max(0.5, min(2.5, speed))
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let backgroundChannel = FlutterMethodChannel(
      name: "com.voxbar.app/background_capture",
      binaryMessenger: messenger
    )
    backgroundChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "startBackgroundRecording":
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
          .playAndRecord,
          mode: .spokenAudio,
          options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
        )
        try? session.setActive(true)
        result(true)
      case "stopBackgroundRecording":
        result(true)
      case "getSharedInboxPath":
        let fm = FileManager.default
        let base = fm.containerURL(forSecurityApplicationGroupIdentifier: "group.com.voxbar.app")
          ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let inbox = base.appendingPathComponent("VoxBarInbox", isDirectory: true)
        try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        result(inbox.path)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let securityChannel = FlutterMethodChannel(
      name: "com.voxbar.app/security",
      binaryMessenger: messenger
    )
    securityChannel.setMethodCallHandler { call, result in
      guard call.method == "authenticateBiometric" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      let reason = (args?["reason"] as? String) ?? "Unlock VoxBar Vault"
      let ctx = LAContext()
      var authErr: NSError?
      if ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authErr) {
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { ok, err in
          DispatchQueue.main.async {
            result([
              "authenticated": ok,
              "message": ok ? "Face ID / Touch ID verified." : (err?.localizedDescription ?? "Authentication cancelled.")
            ])
          }
        }
      } else {
        result([
          "authenticated": false,
          "message": authErr?.localizedDescription ?? "Biometrics unavailable on this device."
        ])
      }
    }
  }

  private func playAudio(path: String, positionMs: Int, speed: Float) -> Bool {
    do {
      audioPlayer?.stop()
      let url = URL(fileURLWithPath: path)
      let player = try AVAudioPlayer(contentsOf: url)
      player.enableRate = true
      player.rate = max(0.5, min(2.5, speed))
      player.currentTime = Double(positionMs) / 1000.0
      player.prepareToPlay()
      let ok = player.play()
      audioPlayer = player
      return ok
    } catch {
      audioPlayer = nil
      return false
    }
  }

  private func listDevices() -> [[String: Any]] {
    let session = AVAudioSession.sharedInstance()
    let inputs = session.availableInputs ?? []
    let currentUid = session.currentRoute.inputs.first?.uid
    if inputs.isEmpty {
      return [[
        "id": "ios-builtin-mic",
        "name": "iPhone/iPad Microphone",
        "kind": "mic",
        "isDefault": true
      ]]
    }
    return inputs.enumerated().map { idx, port in
      [
        "id": port.uid,
        "name": port.portName,
        "kind": "mic",
        "isDefault": (port.uid == currentUid) || (currentUid == nil && idx == 0)
      ]
    }
  }

  private func startCapture(outputPath: String) -> Bool {
    _ = stopCapture()
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(
        .playAndRecord,
        mode: .spokenAudio,
        options: [.defaultToSpeaker, .allowBluetooth]
      )
      try session.setActive(true)

      let engine = AVAudioEngine()
      let input = engine.inputNode
      let inputFormat = input.outputFormat(forBus: 0)
      let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16000,
        channels: 1,
        interleaved: true
      )!
      let converter = AVAudioConverter(from: inputFormat, to: targetFormat)
      let url = URL(fileURLWithPath: outputPath)
      let file = try AVAudioFile(
        forWriting: url,
        settings: targetFormat.settings,
        commonFormat: .pcmFormatInt16,
        interleaved: true
      )

      currentOutputPath = outputPath
      audioFile = file
      pcmConverter = converter
      pcmTargetFormat = targetFormat
      isPaused = false

      input.installTap(onBus: 0, bufferSize: 1600, format: inputFormat) { [weak self] buffer, _ in
        guard let self = self,
              !self.isPaused,
              self.micEnabled,
              !self.isMicMuted,
              let converter = self.pcmConverter,
              let targetFmt = self.pcmTargetFormat else { return }

        let ratio = targetFmt.sampleRate / max(1.0, inputFormat.sampleRate)
        let outFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFmt, frameCapacity: outFrames) else { return }

        var error: NSError?
        var provided = false
        converter.convert(to: outBuf, error: &error) { _, outStatus in
          if provided {
            outStatus.pointee = .noDataNow
            return nil
          }
          provided = true
          outStatus.pointee = .haveData
          return buffer
        }

        let count = Int(outBuf.frameLength)
        guard count > 0, let int16Ptr = outBuf.int16ChannelData?[0] else { return }
        var sumSq: Double = 0.0
        for i in 0..<count {
          let n = Double(int16Ptr[i]) / 32768.0
          sumSq += n * n
        }
        let rms = sqrt(sumSq / Double(count))
        self.currentLevel = min(1.0, max(0.02, rms * 3.2))
        try? self.audioFile?.write(from: outBuf)

        let data = Data(bytes: int16Ptr, count: count * MemoryLayout<Int16>.size)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if let sink = self.pcmSink {
          let payload: [String: Any] = [
            "channel": "mic",
            "sampleRate": 16000,
            "rms": rms,
            "timestampMs": nowMs,
            "pcm16": FlutterStandardTypedData(bytes: data)
          ]
          DispatchQueue.main.async {
            sink(payload)
          }
        }
      }

      engine.prepare()
      try engine.start()
      audioEngine = engine
      return true
    } catch {
      _ = stopCapture()
      return false
    }
  }

  private func stopCapture() -> String {
    audioEngine?.inputNode.removeTap(onBus: 0)
    audioEngine?.stop()
    audioEngine = nil
    audioFile = nil
    pcmConverter = nil
    pcmTargetFormat = nil
    currentLevel = 0.0
    isPaused = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    return currentOutputPath
  }
}


