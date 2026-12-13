#ifndef RUNNER_DESKTOP_PLATFORM_BRIDGE_H_
#define RUNNER_DESKTOP_PLATFORM_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/event_channel.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

// Native Win32 desktop integration for VoxBar:
// - System Tray icon & menu (`Shell_NotifyIconW`)
// - Global Hotkeys (`RegisterHotKey` / `WM_HOTKEY`)
// - Launch at Windows login (HKCU\Software\Microsoft\Windows\CurrentVersion\Run)
// - Keep-awake (`SetThreadExecutionState`)
// - Direct dictation paste (`SendInput` Ctrl+V)
// - Local WAV playback (`mciSendStringW` via `com.voxbar.app/audio_playback`)
class DesktopPlatformBridge {
 public:
  DesktopPlatformBridge();
  ~DesktopPlatformBridge();

  void RegisterChannels(flutter::BinaryMessenger* messenger, HWND hwnd);
  bool HandleWindowMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);
  void Dispose();

 private:
  static constexpr UINT kTrayCallbackMsg = WM_APP + 101;
  static constexpr UINT kTrayIconId = 4201;

  bool ConfigureTray(bool enabled, const std::wstring& tooltip, bool is_recording);
  bool ShowNotification(const std::wstring& title, const std::wstring& body);
  bool RegisterGlobalHotkey(const std::string& action_id,
                            const std::string& shortcut,
                            std::string* out_message);
  void UnregisterAllHotkeys();
  bool SetAutoStart(bool enabled);
  bool SetKeepAwake(bool enabled);
  bool PasteIntoActiveWindow();

  void HandlePlaybackCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleSecurityCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::string PickLocalFileWin32(const std::string& title,
                                 const std::vector<std::string>& extensions);
  bool ShareOrRevealFileWin32(const std::string& file_path);
  bool SaveDpapiSecret(const std::string& key, const std::string& value);
  bool ReadDpapiSecret(const std::string& key, std::string* out_value);
  bool DeleteDpapiSecret(const std::string& key);

  void EmitEvent(const std::string& kind, const std::string& action);

  HWND hwnd_ = nullptr;
  bool tray_added_ = false;
  int next_hotkey_id_ = 9001;
  std::map<int, std::string> hotkey_id_to_action_;
  std::map<std::string, int> action_to_hotkey_id_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> desktop_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> playback_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> security_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> hotkey_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;
};

#endif  // RUNNER_DESKTOP_PLATFORM_BRIDGE_H_
