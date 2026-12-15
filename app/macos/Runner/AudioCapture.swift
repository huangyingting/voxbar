import AudioToolbox
import AVFoundation
import Cocoa
import CoreAudio
import CoreMedia
import FlutterMacOS
import ScreenCaptureKit

/// Live audio on macOS: the microphone (AVAudioEngine) and what the Mac
/// plays (ScreenCaptureKit, which asks for the "Screen & System Audio
/// Recording" permission). Each is turned into 16 kHz mono PCM16 in 100 ms
/// frames for Dart, and the two are mixed into the session WAV.
final class AudioCapture: NSObject, FlutterStreamHandler, SCStreamOutput, SCStreamDelegate {
  static let frameSamples = 1600

  private let channel: FlutterMethodChannel
  private var sink: FlutterEventSink?

  /// Framing, levels and the WAV, in the order audio arrives.
  private let queue = DispatchQueue(label: "com.voxbar.audio-capture")
  /// ScreenCaptureKit's video, which isn't used (a 2x2 frame a second).
  private let screenQueue = DispatchQueue(label: "com.voxbar.audio-capture.screen")

  private var engine: AVAudioEngine?
  private var micDeviceId = ""
  private var stream: SCStream?
  private var outputPath = ""

  // On `queue`.
  private var pending: [String: [Int16]] = [:]
  private var mixQueue: [String: [[Int16]]] = [:]
  private var wavChannels = 0
  private var wav: WavWriter?
  private var systemConverter: PcmConverter?
  private var paused = false
  private var micMuted = false
  private var micEnabled = true
  private var systemEnabled = true

  private(set) var micLevel = 0.0
  private(set) var systemLevel = 0.0

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.voxbar.app/audio_capture", binaryMessenger: messenger)
    super.init()
    FlutterEventChannel(name: "com.voxbar.app/audio_pcm", binaryMessenger: messenger)
      .setStreamHandler(self)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      self.handle(call, result: result)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "startCapture":
      start(args: args, result: result)
    case "stopCapture":
      result(["filePath": stop()])
    case "pauseCapture":
      queue.async { self.paused = true }
      micLevel = 0
      systemLevel = 0
      result(nil)
    case "resumeCapture":
      queue.async { self.paused = false }
      result(nil)
    case "getAudioLevel":
      result(max(micLevel, systemLevel))
    case "getAudioLevels":
      result(["mic": micLevel, "system": systemLevel])
    case "setMicMuted":
      let muted = args["muted"] as? Bool ?? false
      queue.async { self.micMuted = muted }
      if muted { micLevel = 0 }
      result(muted)
    case "setCaptureStreamEnabled":
      let enabled = args["enabled"] as? Bool ?? true
      let mic = (args["channel"] as? String ?? "mic") == "mic"
      queue.async {
        if mic { self.micEnabled = enabled } else { self.systemEnabled = enabled }
      }
      result(enabled)
    case "listDevices":
      result(Self.listDevices())
    case "requestMicPermission":
      let denied = [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
      Task { @MainActor in
        let granted = await Self.micAllowed()
        result(["granted": granted, "canAsk": !denied])
      }
    case "openAppSettings":
      // The microphone is what VoxBar asks for first.
      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
        NSWorkspace.shared.open(url)
      }
      result(true)
    case "requestSystemAudioPermission":
      // Asked once: macOS shows its prompt, and applies the permission
      // after VoxBar is reopened.
      result(CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess())
    case "powerState":
      let info = ProcessInfo.processInfo
      result([
        "saver": info.isLowPowerModeEnabled,
        "hot": info.thermalState == .serious || info.thermalState == .critical,
      ])
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Start and stop

  private func start(args: [String: Any], result: @escaping FlutterResult) {
    _ = stop()
    let mode = args["mode"] as? String ?? "micAndSystem"
    let wantMic = (args["micEnabled"] as? Bool ?? true) && mode != "systemAudio"
    let wantSystem = (args["systemEnabled"] as? Bool ?? true) && mode != "microphone"
    let path = args["outputPath"] as? String ?? ""
    micDeviceId = args["micDeviceId"] as? String ?? ""
    outputPath = path
    queue.sync {
      pending = [:]
      mixQueue = [:]
      paused = false
      micMuted = false
      micEnabled = true
      systemEnabled = true
      systemConverter = nil
      wav = path.isEmpty ? nil : WavWriter(path: path)
      // Until a channel starts, each is written as it comes.
      wavChannels = 1
    }
    Task { @MainActor in
      var mic = false
      var system = false
      if wantMic {
        if await Self.micAllowed() {
          mic = self.startMic()
        } else {
          self.blocked("microphone")
        }
      }
      if wantSystem {
        if let error = await self.startSystem() {
          self.blocked("systemAudio", reason: error)
        } else {
          system = true
        }
      }
      let channels = (mic ? 1 : 0) + (system ? 1 : 0)
      self.queue.async { self.wavChannels = max(1, channels) }
      var engine: [String] = []
      if mic { engine.append("AVAudioEngine mic") }
      if system { engine.append("ScreenCaptureKit system audio") }
      result([
        "ok": mic || system,
        "filePath": path,
        "engine": "macOS \(engine.joined(separator: " + ")) (16kHz PCM)",
        "micStarted": mic,
        "systemStarted": system,
      ])
    }
  }

  private func stop() -> String {
    stopMic()
    if let stream = stream {
      self.stream = nil
      stream.stopCapture { _ in }
    }
    queue.sync {
      for channel in ["mic", "system"] {
        for frame in mixQueue[channel] ?? [] { wav?.write(frame) }
      }
      mixQueue = [:]
      pending = [:]
      wav?.close()
      wav = nil
    }
    micLevel = 0
    systemLevel = 0
    return outputPath
  }

  /// Tells Dart a source can't be recorded: the user hasn't allowed it.
  private func blocked(_ source: String, reason: String = "") {
    channel.invokeMethod("captureBlocked", arguments: ["source": source, "reason": reason])
  }

  // MARK: Microphone

  static func micAllowed() async -> Bool {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      return true
    case .notDetermined:
      return await AVCaptureDevice.requestAccess(for: .audio)
    default:
      return false
    }
  }

  private func startMic() -> Bool {
    let engine = AVAudioEngine()
    let input = engine.inputNode
    if !micDeviceId.isEmpty, var device = Self.audioDeviceID(uid: micDeviceId), let unit = input.audioUnit {
      AudioUnitSetProperty(
        unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
        &device, UInt32(MemoryLayout<AudioDeviceID>.size))
    }
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0, let converter = PcmConverter(from: format) else {
      return false
    }
    input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
      let samples = converter.convert(buffer)
      self?.queue.async { self?.add(samples, channel: "mic") }
    }
    engine.prepare()
    do {
      try engine.start()
    } catch {
      input.removeTap(onBus: 0)
      return false
    }
    self.engine = engine
    // A headset plugged in or out (or AirPods connecting) stops the engine:
    // start it again on what is now the input.
    NotificationCenter.default.addObserver(
      self, selector: #selector(micConfigurationChanged),
      name: .AVAudioEngineConfigurationChange, object: engine)
    return true
  }

  private func stopMic() {
    guard let engine = engine else { return }
    NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange, object: engine)
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    self.engine = nil
  }

  @objc private func micConfigurationChanged(_ note: Notification) {
    DispatchQueue.main.async {
      guard self.engine != nil else { return }
      self.stopMic()
      // The input may now be another device: follow the system default.
      self.micDeviceId = ""
      if !self.startMic() { self.blocked("microphone", reason: "device") }
    }
  }

  /// The Core Audio device with this UID (AVCaptureDevice.uniqueID).
  static func audioDeviceID(uid: String) -> AudioDeviceID? {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var cfUID = uid as CFString
    var device = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = withUnsafePointer(to: &cfUID) { uidPointer in
      AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &address,
        UInt32(MemoryLayout<CFString>.size), uidPointer, &size, &device)
    }
    return status == noErr && device != 0 ? device : nil
  }

  static func listDevices() -> [[String: Any]] {
    let types: [AVCaptureDevice.DeviceType]
    if #available(macOS 14.0, *) {
      types = [.microphone, .external]
    } else {
      types = [.builtInMicrophone, .externalUnknown]
    }
    let devices = AVCaptureDevice.DiscoverySession(
      deviceTypes: types, mediaType: .audio, position: .unspecified
    ).devices
    let current = AVCaptureDevice.default(for: .audio)?.uniqueID
    return devices.map {
      ["id": $0.uniqueID, "name": $0.localizedName, "kind": "mic", "isDefault": $0.uniqueID == current]
    }
  }

  // MARK: System audio

  /// Starts ScreenCaptureKit's audio of the whole Mac, without VoxBar's
  /// own sound; returns why it couldn't, or nil.
  private func startSystem() async -> String? {
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
      guard let display = content.displays.first else { return "no display" }
      let pid = ProcessInfo.processInfo.processIdentifier
      let me = content.applications.filter { $0.processID == pid }
      let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
      let config = SCStreamConfiguration()
      config.capturesAudio = true
      config.excludesCurrentProcessAudio = true
      config.sampleRate = 48000
      config.channelCount = 2
      config.width = 2
      config.height = 2
      config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
      let stream = SCStream(filter: filter, configuration: config, delegate: self)
      try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
      try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: screenQueue)
      try await stream.startCapture()
      self.stream = stream
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .audio, sampleBuffer.isValid,
          let description = sampleBuffer.formatDescription,
          var asbd = description.audioStreamBasicDescription,
          let format = AVAudioFormat(streamDescription: &asbd) else { return }
    let frames = AVAudioFrameCount(sampleBuffer.numSamples)
    guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
    buffer.frameLength = frames
    guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
      sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList) == noErr else { return }
    if systemConverter?.input != format {
      systemConverter = PcmConverter(from: format)
    }
    if let samples = systemConverter?.convert(buffer) {
      add(samples, channel: "system")
    }
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    DispatchQueue.main.async {
      guard self.stream === stream else { return }
      self.stream = nil
      self.queue.async { self.wavChannels = 1 }
      self.blocked("systemAudio", reason: error.localizedDescription)
    }
  }

  // MARK: Frames

  /// On `queue`: 100 ms frames of [samples] go to Dart and the WAV.
  private func add(_ samples: [Int16], channel: String) {
    guard !samples.isEmpty else { return }
    var buffer = pending[channel, default: []]
    buffer.append(contentsOf: samples)
    var offset = 0
    while buffer.count - offset >= Self.frameSamples {
      var frame = Array(buffer[offset..<(offset + Self.frameSamples)])
      offset += Self.frameSamples
      if paused { continue }
      let silenced = channel == "mic" ? (micMuted || !micEnabled) : !systemEnabled
      if silenced { frame = [Int16](repeating: 0, count: Self.frameSamples) }
      emit(frame, channel: channel)
      queueForWav(frame, channel: channel)
    }
    pending[channel] = Array(buffer[offset...])
  }

  private func emit(_ frame: [Int16], channel: String) {
    var sum = 0.0
    for s in frame {
      let v = Double(s) / 32768.0
      sum += v * v
    }
    let rms = (sum / Double(frame.count)).squareRoot()
    let level = min(1.0, max(0.02, rms * 3.2))
    let data = frame.withUnsafeBufferPointer { Data(buffer: $0) }
    let payload: [String: Any] = [
      "channel": channel,
      "sampleRate": 16000,
      "rms": rms,
      "timestampMs": Int64(Date().timeIntervalSince1970 * 1000),
      "pcm16": FlutterStandardTypedData(bytes: data),
    ]
    DispatchQueue.main.async {
      if channel == "mic" { self.micLevel = level } else { self.systemLevel = level }
      self.sink?(payload)
    }
  }

  /// Mixes the channels frame by frame into the WAV.
  private func queueForWav(_ frame: [Int16], channel: String) {
    guard let wav = wav else { return }
    if wavChannels < 2 {
      wav.write(frame)
      return
    }
    mixQueue[channel, default: []].append(frame)
    while !(mixQueue["mic"]?.isEmpty ?? true) && !(mixQueue["system"]?.isEmpty ?? true) {
      let a = mixQueue["mic"]!.removeFirst()
      let b = mixQueue["system"]!.removeFirst()
      wav.write(zip(a, b).map { Int16(clamping: Int32($0) + Int32($1)) })
    }
    // One channel ahead by more than a second: the other is silent or gone.
    for key in ["mic", "system"] {
      while (mixQueue[key]?.count ?? 0) > 10 {
        wav.write(mixQueue[key]!.removeFirst())
      }
    }
  }
}

/// Any PCM format to 16 kHz mono PCM16, keeping the resampler's state
/// between buffers.
final class PcmConverter {
  let input: AVAudioFormat
  private let output: AVAudioFormat
  private let converter: AVAudioConverter

  init?(from input: AVAudioFormat) {
    guard let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
          let converter = AVAudioConverter(from: input, to: output) else { return nil }
    converter.downmix = true
    self.input = input
    self.output = output
    self.converter = converter
  }

  func convert(_ buffer: AVAudioPCMBuffer) -> [Int16] {
    let ratio = output.sampleRate / input.sampleRate
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
    guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
    var given = false
    var error: NSError?
    let status = converter.convert(to: out, error: &error) { _, inputStatus in
      if given {
        inputStatus.pointee = .noDataNow
        return nil
      }
      given = true
      inputStatus.pointee = .haveData
      return buffer
    }
    guard status != .error, let data = out.int16ChannelData else { return [] }
    return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
  }
}

/// A 16 kHz mono PCM16 WAV written as it is recorded.
final class WavWriter {
  private let handle: FileHandle
  private var dataBytes: UInt32 = 0

  init?(path: String) {
    try? FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    guard FileManager.default.createFile(atPath: path, contents: nil),
          let handle = FileHandle(forWritingAtPath: path) else { return nil }
    self.handle = handle
    handle.write(Self.header(0))
  }

  func write(_ samples: [Int16]) {
    let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
    handle.write(data)
    dataBytes += UInt32(data.count)
  }

  func close() {
    handle.seek(toFileOffset: 0)
    handle.write(Self.header(dataBytes))
    handle.closeFile()
  }

  static func header(_ dataBytes: UInt32) -> Data {
    var d = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8))
    u32(36 + dataBytes)
    d.append(contentsOf: Array("WAVEfmt ".utf8))
    u32(16)
    u16(1)  // PCM
    u16(1)  // mono
    u32(16000)
    u32(32000)
    u16(2)
    u16(16)
    d.append(contentsOf: Array("data".utf8))
    u32(dataBytes)
    return d
  }
}
