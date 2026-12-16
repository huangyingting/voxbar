import AVFoundation
import Flutter
import LocalAuthentication
import Security
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, FlutterStreamHandler, UIDocumentPickerDelegate {
  private var audioEngine: AVAudioEngine?
  private var audioFile: AVAudioFile?
  private var audioPlayer: AVAudioPlayer?
  private var pcmConverter: AVAudioConverter?
  private var pcmTargetFormat: AVAudioFormat?
  private var pcmSink: FlutterEventSink?
  private var currentOutputPath: String = ""
  private var currentLevel: Double = 0.0
  private var isPaused: Bool = false
  /// The microphone was taken by a call or another app (not the user's pause).
  private var isInterrupted: Bool = false
  private var captureChannel: FlutterMethodChannel?
  private var isMicMuted: Bool = false
  private var micEnabled: Bool = true
  private var pendingDocumentPickerResult: FlutterResult?
  private let keychainService = "com.voxbar.app.vault"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Meeting reminders (flutter_local_notifications): show them and
    // deliver their Record action to the app.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: AVAudioSession.sharedInstance()
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioRouteChange(_:)),
      name: AVAudioSession.routeChangeNotification,
      object: AVAudioSession.sharedInstance()
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  @objc private func handleAudioInterruption(_ notification: Notification) {
    guard let info = notification.userInfo,
          let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
    if type == .began {
      isInterrupted = true
      currentLevel = 0.0
      notifyInterruption(active: true)
    } else if type == .ended {
      // A recorder takes the microphone back whether or not the system
      // suggests it (after a phone call it often doesn't).
      isInterrupted = false
      if audioEngine != nil {
        try? AVAudioSession.sharedInstance().setActive(true)
        if audioEngine?.isRunning == false {
          try? audioEngine?.start()
        }
      }
      notifyInterruption(active: false)
    }
  }

  /// Tells Dart the microphone was taken (a call) or is back.
  private func notifyInterruption(active: Bool) {
    DispatchQueue.main.async { [weak self] in
      self?.captureChannel?.invokeMethod(
        "captureInterrupted", arguments: ["active": active, "reason": "call"])
    }
  }

  @objc private func handleAudioRouteChange(_ notification: Notification) {
    guard let engine = audioEngine, !engine.isRunning, !isPaused, !isInterrupted else { return }
    try? AVAudioSession.sharedInstance().setActive(true)
    try? engine.start()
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
    captureChannel = channel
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
        let started = self.startCapture(
          outputPath: outputPath,
          voiceProcessing: (args?["voiceProcessing"] as? Bool) ?? false
        )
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
      case "powerState":
        // Low Power Mode, and the thermal state (0 nominal ... 3 critical).
        let info = ProcessInfo.processInfo
        result([
          "saver": info.isLowPowerModeEnabled,
          "hot": info.thermalState == .serious || info.thermalState == .critical,
        ])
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
    backgroundChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "startBackgroundRecording":
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
          .playAndRecord,
          mode: .spokenAudio,
          options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .mixWithOthers]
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
      case "pickLocalFile":
        let exts = (args?["extensions"] as? [String]) ?? []
        self.presentDocumentPicker(extensions: exts, result: result)
      case "shareFileOrText":
        let filePath = (args?["filePath"] as? String) ?? ""
        let text = (args?["text"] as? String) ?? ""
        let subject = (args?["subject"] as? String) ?? "VoxBar Export"
        result(self.presentShareSheet(filePath: filePath, text: text, subject: subject))
      case "consumePendingQuickAction":
        let defaults = UserDefaults(suiteName: "group.com.voxbar.app") ?? UserDefaults.standard
        if let action = defaults.string(forKey: "voxbar_pending_quick_action"), !action.isEmpty {
          defaults.removeObject(forKey: "voxbar_pending_quick_action")
          result(["action": action])
        } else {
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let securityChannel = FlutterMethodChannel(
      name: "com.voxbar.app/security",
      binaryMessenger: messenger
    )
    securityChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "authenticateBiometric":
        let reason = (args?["reason"] as? String) ?? "Unlock VoxBar Vault"
        let ctx = LAContext()
        var authErr: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authErr) {
          let bioMethod: String
          switch ctx.biometryType {
          case .faceID:
            bioMethod = "face-id"
          case .touchID:
            bioMethod = "touch-id"
          default:
            bioMethod = "ios-biometric"
          }
          ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { ok, err in
            DispatchQueue.main.async {
              result([
                "authenticated": ok,
                "available": true,
                "method": bioMethod,
                "message": ok ? "Face ID / Touch ID verified." : (err?.localizedDescription ?? "Authentication cancelled.")
              ])
            }
          }
        } else {
          result([
            "authenticated": false,
            "available": false,
            "method": "pin-only",
            "message": authErr?.localizedDescription ?? "Biometrics unavailable on this device."
          ])
        }
      case "saveSecureSecret":
        let key = (args?["key"] as? String) ?? ""
        let value = (args?["value"] as? String) ?? ""
        result(self.saveKeychainSecret(key: key, value: value))
      case "readSecureSecret":
        let key = (args?["key"] as? String) ?? ""
        result(self.readKeychainSecret(key: key))
      case "deleteSecureSecret":
        let key = (args?["key"] as? String) ?? ""
        result(self.deleteKeychainSecret(key: key))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    return scene?.windows.first { $0.isKeyWindow }?.rootViewController
      ?? window?.rootViewController
  }

  private func presentDocumentPicker(extensions: [String], result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard let presenter = self.topViewController() else {
        result(nil)
        return
      }
      if let prev = self.pendingDocumentPickerResult {
        self.pendingDocumentPickerResult = nil
        prev(nil)
      }
      self.pendingDocumentPickerResult = result
      let picker: UIDocumentPickerViewController
      if #available(iOS 14.0, *) {
        let types: [UTType] = extensions.compactMap { ext in
          let clean = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
          return clean.isEmpty ? nil : UTType(filenameExtension: clean)
        }
        picker = UIDocumentPickerViewController(
          forOpeningContentTypes: types.isEmpty ? [.item] : types,
          asCopy: true
        )
      } else {
        picker = UIDocumentPickerViewController(documentTypes: ["public.item"], in: .import)
      }
      picker.delegate = self
      picker.allowsMultipleSelection = false
      presenter.present(picker, animated: true)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let cb = pendingDocumentPickerResult
    pendingDocumentPickerResult = nil
    cb?(urls.first?.path)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let cb = pendingDocumentPickerResult
    pendingDocumentPickerResult = nil
    cb?(nil)
  }

  private func presentShareSheet(filePath: String, text: String, subject: String) -> Bool {
    guard let presenter = topViewController() else { return false }
    var items: [Any] = []
    if !filePath.isEmpty && FileManager.default.fileExists(atPath: filePath) {
      items.append(URL(fileURLWithPath: filePath))
    }
    if !text.isEmpty {
      items.append(text)
    }
    guard !items.isEmpty else { return false }
    DispatchQueue.main.async {
      let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
      vc.setValue(subject, forKey: "subject")
      if let pop = vc.popoverPresentationController {
        pop.sourceView = presenter.view
        pop.sourceRect = CGRect(
          x: presenter.view.bounds.midX,
          y: presenter.view.bounds.midY,
          width: 1,
          height: 1
        )
      }
      presenter.present(vc, animated: true)
    }
    return true
  }

  private func saveKeychainSecret(key: String, value: String) -> Bool {
    guard !key.isEmpty, let data = value.data(using: .utf8) else { return false }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key
    ]
    SecItemDelete(query as CFDictionary)
    var attrs = query
    attrs[kSecValueData as String] = data
    attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
  }

  private func readKeychainSecret(key: String) -> String? {
    guard !key.isEmpty else { return nil }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private func deleteKeychainSecret(key: String) -> Bool {
    guard !key.isEmpty else { return false }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: key
    ]
    let status = SecItemDelete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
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

  private func startCapture(outputPath: String, voiceProcessing: Bool = false) -> Bool {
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
      // When asked: the system's voice processing (echo cancelling, noise
      // suppression, gain), with other apps' audio ducked as little as
      // possible. Before reading the format: enabling it changes it.
      if voiceProcessing {
        do {
          try input.setVoiceProcessingEnabled(true)
          if #available(iOS 17.0, *) {
            input.voiceProcessingOtherAudioDuckingConfiguration =
              AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                enableAdvancedDucking: false, duckingLevel: .min)
          }
        } catch {
          NSLog("VoxBar: voice processing unavailable: \(error)")
        }
      }
      let inputFormat = input.outputFormat(forBus: 0)
      guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
        _ = stopCapture()
        return false
      }
      guard let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16000,
        channels: 1,
        interleaved: true
      ) else {
        _ = stopCapture()
        return false
      }
      guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
        _ = stopCapture()
        return false
      }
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
      isInterrupted = false

      // 100 ms of audio per buffer at the hardware rate (as on Android):
      // each buffer wakes the app and crosses into Dart, and Apple's
      // supported range starts there (1600 frames was 33 ms at 48 kHz).
      let tapFrames = AVAudioFrameCount(max(1600, inputFormat.sampleRate / 10))
      input.installTap(onBus: 0, bufferSize: tapFrames, format: inputFormat) { [weak self] buffer, _ in
        guard let self = self,
              !self.isPaused,
              !self.isInterrupted,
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


