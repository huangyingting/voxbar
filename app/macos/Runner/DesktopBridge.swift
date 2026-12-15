import AVFoundation
import Carbon.HIToolbox
import Cocoa
import CoreAudio
import FlutterMacOS
import IOKit.pwr_mgt
import LocalAuthentication
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications

/// The Mac side of VoxBar's desktop features: the menu-bar item, global
/// hotkeys, launch at login, keeping the Mac awake while recording, the
/// file picker and share menu, notifications, Touch ID, playback, and
/// which apps use the microphone (call detection).
final class DesktopBridge: NSObject, FlutterStreamHandler {
  /// The bridge of the main window, for the app delegate.
  static weak var shared: DesktopBridge?

  private weak var window: NSWindow?
  private var events: FlutterEventSink?
  private var statusItem: NSStatusItem?
  private var recordItem: NSMenuItem?
  private var sleepAssertion: IOPMAssertionID = 0
  private var player: AVAudioPlayer?
  private var hotkeyHandler: EventHandlerRef?
  /// Registered hotkeys by id: the action and Carbon's reference.
  private var hotkeys: [UInt32: (action: String, ref: EventHotKeyRef)] = [:]
  private var nextHotkeyId: UInt32 = 1

  /// Whether VoxBar stays in the menu bar when its window is closed.
  var keepsRunning: Bool { statusItem != nil }

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    super.init()
    DesktopBridge.shared = self
    FlutterMethodChannel(name: "com.voxbar.app/desktop_platform", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self = self else { return result(nil) }
        self.handleDesktop(call, result: result)
      }
    FlutterEventChannel(name: "com.voxbar.app/hotkeys", binaryMessenger: messenger)
      .setStreamHandler(self)
    FlutterMethodChannel(name: "com.voxbar.app/security", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self = self else { return result(nil) }
        self.handleSecurity(call, result: result)
      }
    FlutterMethodChannel(name: "com.voxbar.app/audio_playback", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self = self else { return result(nil) }
        self.handlePlayback(call, result: result)
      }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.events = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    events = nil
    return nil
  }

  private func send(kind: String, action: String) {
    events?(["kind": kind, "action": action])
  }

  // MARK: Desktop

  private func handleDesktop(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "ping":
      result(true)
    case "configureTray":
      result(configureMenuBar(
        enabled: args["enabled"] as? Bool ?? true,
        tooltip: args["tooltip"] as? String ?? "VoxBar",
        recording: args["isRecording"] as? Bool ?? false))
    case "registerHotkey":
      result(registerHotkey(
        action: args["actionId"] as? String ?? "",
        shortcut: args["shortcut"] as? String ?? ""))
    case "setAutoStart":
      result(setLaunchAtLogin(args["enabled"] as? Bool ?? false))
    case "setKeepAwake":
      result(setKeepAwake(args["enabled"] as? Bool ?? false))
    case "pickLocalFile":
      pickFile(
        title: args["title"] as? String ?? "",
        extensions: args["extensions"] as? [String] ?? [],
        result: result)
    case "shareFileOrText":
      result(share(filePath: args["filePath"] as? String ?? "", text: args["text"] as? String ?? ""))
    case "showNotification":
      notify(title: args["title"] as? String ?? "VoxBar", body: args["body"] as? String ?? "", result: result)
    case "openPrivacySettings":
      result(openPrivacySettings(args["pane"] as? String ?? ""))
    case "listMicUsers":
      result(Self.audioUsers(input: true))
    case "listPlaybackApps":
      result(Self.audioUsers(input: false))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Menu bar

  private func configureMenuBar(enabled: Bool, tooltip: String, recording: Bool) -> Bool {
    guard enabled else {
      if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
      statusItem = nil
      recordItem = nil
      return true
    }
    let zh = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
    if statusItem == nil {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      let menu = NSMenu()
      menu.addItem(menuItem(zh ? "显示 VoxBar" : "Show VoxBar", #selector(showWindowAction)))
      let record = menuItem("", #selector(toggleRecordingAction))
      menu.addItem(record)
      menu.addItem(menuItem(zh ? "听写" : "Dictation", #selector(dictationAction)))
      menu.addItem(.separator())
      menu.addItem(menuItem(zh ? "退出 VoxBar" : "Quit VoxBar", #selector(quitAction)))
      item.menu = menu
      statusItem = item
      recordItem = record
    }
    recordItem?.title = recording
      ? (zh ? "停止录音" : "Stop Recording")
      : (zh ? "开始录音" : "Start Recording")
    if let button = statusItem?.button {
      button.image = NSImage(
        systemSymbolName: recording ? "record.circle.fill" : "waveform",
        accessibilityDescription: "VoxBar")
      button.image?.isTemplate = !recording
      button.contentTintColor = recording ? .systemRed : nil
      button.toolTip = tooltip
    }
    return true
  }

  private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  @objc private func showWindowAction() {
    showWindow()
  }

  @objc private func toggleRecordingAction() {
    send(kind: "tray", action: "toggle_recording")
  }

  @objc private func dictationAction() {
    showWindow()
    send(kind: "tray", action: "toggle_dictation")
  }

  @objc private func quitAction() {
    NSApp.terminate(nil)
  }

  func showWindow() {
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }

  // MARK: Global hotkeys

  /// Registers [shortcut] for [action], replacing that action's earlier
  /// one. "Ctrl" is ⌘ (as Windows shortcuts carry over); "Control" or
  /// "Win" is ⌃.
  private func registerHotkey(action: String, shortcut: String) -> [String: Any] {
    guard !action.isEmpty, let parsed = Self.parseShortcut(shortcut) else {
      return ["registered": false, "message": "Unsupported shortcut: \(shortcut)"]
    }
    let (key, modifiers) = parsed
    installHotkeyHandler()
    for (id, hotkey) in hotkeys where hotkey.action == action {
      UnregisterEventHotKey(hotkey.ref)
      hotkeys.removeValue(forKey: id)
    }
    let id = nextHotkeyId
    nextHotkeyId += 1
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      key, modifiers, EventHotKeyID(signature: OSType(0x5658_4252), id: id),  // 'VXBR'
      GetApplicationEventTarget(), 0, &ref)
    guard status == noErr, let ref = ref else {
      return ["registered": false, "message": "macOS refused \(shortcut) (in use by another app?)"]
    }
    hotkeys[id] = (action, ref)
    return ["registered": true, "message": ""]
  }

  private func installHotkeyHandler() {
    guard hotkeyHandler == nil else { return }
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, userData in
        guard let event = event, let userData = userData else { return noErr }
        var hotkey = EventHotKeyID()
        GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
          nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
        let bridge = Unmanaged<DesktopBridge>.fromOpaque(userData).takeUnretainedValue()
        if let action = bridge.hotkeys[hotkey.id]?.action {
          bridge.send(kind: "hotkey", action: action)
        }
        return noErr
      },
      1, &spec, Unmanaged.passUnretained(self).toOpaque(), &hotkeyHandler)
  }

  static func parseShortcut(_ shortcut: String) -> (UInt32, UInt32)? {
    var modifiers: UInt32 = 0
    var key: UInt32?
    for raw in shortcut.split(separator: "+") {
      let part = raw.trimmingCharacters(in: .whitespaces).lowercased()
      switch part {
      case "ctrl", "cmd", "command", "meta", "⌘":
        modifiers |= UInt32(cmdKey)
      case "alt", "option", "opt", "⌥":
        modifiers |= UInt32(optionKey)
      case "shift", "⇧":
        modifiers |= UInt32(shiftKey)
      case "control", "win", "super", "⌃":
        modifiers |= UInt32(controlKey)
      default:
        guard let code = keyCodes[part] else { return nil }
        key = UInt32(code)
      }
    }
    guard let key = key, modifiers != 0 else { return nil }
    return (key, modifiers)
  }

  private static let keyCodes: [String: Int] = {
    var codes: [String: Int] = [
      "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
      "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
      "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
      "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
      "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
      "z": kVK_ANSI_Z,
      "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
      "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
      "space": kVK_Space,
    ]
    let functionKeys = [
      kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
      kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
    ]
    for (i, code) in functionKeys.enumerated() { codes["f\(i + 1)"] = code }
    return codes
  }()

  // MARK: Launch at login, sleep

  private func setLaunchAtLogin(_ enabled: Bool) -> Bool {
    do {
      if enabled {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
      return true
    } catch {
      return false
    }
  }

  private func setKeepAwake(_ enabled: Bool) -> Bool {
    if enabled {
      guard sleepAssertion == 0 else { return true }
      return IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "VoxBar is recording" as CFString,
        &sleepAssertion) == kIOReturnSuccess
    }
    if sleepAssertion != 0 {
      IOPMAssertionRelease(sleepAssertion)
      sleepAssertion = 0
    }
    return true
  }

  // MARK: Files, sharing, notifications, settings

  private func pickFile(title: String, extensions: [String], result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    if !title.isEmpty { panel.message = title }
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    let types = extensions.compactMap { UTType(filenameExtension: $0) }
    if !types.isEmpty { panel.allowedContentTypes = types }
    panel.begin { response in
      result(response == .OK ? panel.url?.path : nil)
    }
  }

  private func share(filePath: String, text: String) -> Bool {
    var items: [Any] = []
    if !filePath.isEmpty, FileManager.default.fileExists(atPath: filePath) {
      items.append(URL(fileURLWithPath: filePath))
    }
    if !text.isEmpty { items.append(text) }
    guard !items.isEmpty, let view = window?.contentView else { return false }
    let picker = NSSharingServicePicker(items: items)
    let anchor = NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
    picker.show(relativeTo: anchor, of: view, preferredEdge: .minY)
    return true
  }

  private func notify(title: String, body: String, result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      guard granted else {
        DispatchQueue.main.async { result(false) }
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
      center.add(request) { error in
        DispatchQueue.main.async { result(error == nil) }
      }
    }
  }

  /// Opens System Settings at the privacy pane for [pane] ("microphone" or
  /// "systemAudio", which is Screen & System Audio Recording).
  private func openPrivacySettings(_ pane: String) -> Bool {
    let anchor = pane == "microphone" ? "Privacy_Microphone" : "Privacy_ScreenCapture"
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
      return false
    }
    return NSWorkspace.shared.open(url)
  }

  // MARK: Call detection

  /// The apps using the microphone ([input]) or playing audio, as
  /// "bundle id|name". Core Audio lists them on macOS 14.2+; before that,
  /// while anything uses the default microphone, the running apps that
  /// aren't browsers stand in (the meeting app among them is the one).
  static func audioUsers(input: Bool) -> [String] {
    if #available(macOS 14.2, *) {
      return processAudioUsers(input: input)
    }
    guard input, defaultInputInUse() else { return [] }
    let me = ProcessInfo.processInfo.processIdentifier
    let browsers = ["chrome", "safari", "firefox", "edge", "brave", "opera", "vivaldi", "thebrowser"]
    return NSWorkspace.shared.runningApplications.compactMap { app in
      guard app.activationPolicy == .regular, app.processIdentifier != me else { return nil }
      let id = "\(app.bundleIdentifier ?? "")|\(app.localizedName ?? "")"
      return browsers.contains { id.lowercased().contains($0) } ? nil : id
    }
  }

  @available(macOS 14.2, *)
  private static func processAudioUsers(input: Bool) -> [String] {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyProcessObjectList,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
      return []
    }
    var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
    let me = ProcessInfo.processInfo.processIdentifier
    var users: [String] = []
    for object in objects {
      let running: UInt32 = property(
        object, input ? kAudioProcessPropertyIsRunningInput : kAudioProcessPropertyIsRunningOutput) ?? 0
      guard running != 0 else { continue }
      let pid: pid_t = property(object, kAudioProcessPropertyPID) ?? -1
      guard pid != me else { continue }
      let bundle = stringProperty(object, kAudioProcessPropertyBundleID) ?? ""
      let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
      if !bundle.isEmpty || !name.isEmpty { users.append("\(bundle)|\(name)") }
    }
    return users
  }

  private static func defaultInputInUse() -> Bool {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard let device: AudioDeviceID = property(system, kAudioHardwarePropertyDefaultInputDevice),
          device != 0 else { return false }
    let running: UInt32 = property(device, kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 0
    return running != 0
  }

  private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
    defer { value.deallocate() }
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, value) == noErr else { return nil }
    return value.pointee
  }

  private static func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var value: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
  }

  // MARK: Touch ID

  private func handleSecurity(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "authenticateBiometric" else {
      return result(FlutterMethodNotImplemented)
    }
    let reason = (call.arguments as? [String: Any])?["reason"] as? String ?? "Unlock VoxBar"
    let context = LAContext()
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
      return result([
        "authenticated": false, "available": false, "method": "pin-only",
        "message": error?.localizedDescription ?? "Touch ID is unavailable on this Mac.",
      ])
    }
    context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { ok, err in
      DispatchQueue.main.async {
        result([
          "authenticated": ok, "available": true, "method": "touch-id",
          "message": ok ? "Touch ID verified." : (err?.localizedDescription ?? "Authentication cancelled."),
        ])
      }
    }
  }

  // MARK: Playback

  private func handlePlayback(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "play":
      let path = args["path"] as? String ?? ""
      let position = Double(args["positionMs"] as? Int ?? 0) / 1000
      let speed = Float(args["speed"] as? Double ?? 1)
      player?.stop()
      guard let p = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path)) else {
        player = nil
        return result(nil)
      }
      p.enableRate = true
      p.rate = max(0.5, min(2.5, speed))
      p.currentTime = position
      p.prepareToPlay()
      player = p
      result(p.play() ? true : nil)
    case "pause":
      player?.pause()
      result(true)
    case "stop":
      player?.stop()
      player = nil
      result(true)
    case "seek":
      player?.currentTime = Double(args["positionMs"] as? Int ?? 0) / 1000
      result(true)
    case "setSpeed":
      player?.rate = max(0.5, min(2.5, Float(args["speed"] as? Double ?? 1)))
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
