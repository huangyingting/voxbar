#include "desktop_platform_bridge.h"

#include <mmsystem.h>
#include <shellapi.h>

#include <algorithm>
#include <cctype>
#include <sstream>
#include <vector>

namespace {

std::wstring Utf8ToWide(const std::string& str) {
  if (str.empty()) return L"";
  int needed = MultiByteToWideChar(CP_UTF8, 0, str.c_str(), -1, nullptr, 0);
  if (needed <= 0) return L"";
  std::wstring out(static_cast<size_t>(needed - 1), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, str.c_str(), -1, &out[0], needed);
  return out;
}

bool ParseShortcut(const std::string& shortcut, UINT* out_mods, UINT* out_vk) {
  UINT mods = 0;
  UINT vk = 0;
  std::stringstream ss(shortcut);
  std::string token;
  while (std::getline(ss, token, '+')) {
    std::string lower;
    for (char c : token) {
      if (!std::isspace(static_cast<unsigned char>(c))) {
        lower.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
      }
    }
    if (lower == "ctrl" || lower == "control") {
      mods |= MOD_CONTROL;
    } else if (lower == "alt") {
      mods |= MOD_ALT;
    } else if (lower == "shift") {
      mods |= MOD_SHIFT;
    } else if (lower == "win" || lower == "meta" || lower == "super") {
      mods |= MOD_WIN;
    } else if (lower == "space") {
      vk = VK_SPACE;
    } else if (lower.size() == 1 && lower[0] >= 'a' && lower[0] <= 'z') {
      vk = static_cast<UINT>('A' + (lower[0] - 'a'));
    } else if (lower.size() == 1 && lower[0] >= '0' && lower[0] <= '9') {
      vk = static_cast<UINT>(lower[0]);
    }
  }
  if (vk == 0) return false;
  *out_mods = mods | MOD_NOREPEAT;
  *out_vk = vk;
  return true;
}

}  // namespace

DesktopPlatformBridge::DesktopPlatformBridge() = default;

DesktopPlatformBridge::~DesktopPlatformBridge() {
  Dispose();
}

void DesktopPlatformBridge::RegisterChannels(
    flutter::BinaryMessenger* messenger, HWND hwnd) {
  hwnd_ = hwnd;

  desktop_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.voxbar.app/desktop_platform",
      &flutter::StandardMethodCodec::GetInstance());

  desktop_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() == "configureTray") {
          bool enabled = true;
          bool is_recording = false;
          std::string tooltip = "VoxBar";
          if (args) {
            auto it = args->find(flutter::EncodableValue("enabled"));
            if (it != args->end() && std::holds_alternative<bool>(it->second)) {
              enabled = std::get<bool>(it->second);
            }
            it = args->find(flutter::EncodableValue("isRecording"));
            if (it != args->end() && std::holds_alternative<bool>(it->second)) {
              is_recording = std::get<bool>(it->second);
            }
            it = args->find(flutter::EncodableValue("tooltip"));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              tooltip = std::get<std::string>(it->second);
            }
          }
          bool ok = ConfigureTray(enabled, Utf8ToWide(tooltip), is_recording);
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (call.method_name() == "registerHotkey") {
          std::string action_id;
          std::string shortcut;
          if (args) {
            auto it = args->find(flutter::EncodableValue("actionId"));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              action_id = std::get<std::string>(it->second);
            }
            it = args->find(flutter::EncodableValue("shortcut"));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              shortcut = std::get<std::string>(it->second);
            }
          }
          std::string msg;
          bool ok = RegisterGlobalHotkey(action_id, shortcut, &msg);
          flutter::EncodableMap map;
          map[flutter::EncodableValue("registered")] = flutter::EncodableValue(ok);
          map[flutter::EncodableValue("backend")] =
              flutter::EncodableValue("win32-RegisterHotKey");
          map[flutter::EncodableValue("message")] = flutter::EncodableValue(msg);
          result->Success(flutter::EncodableValue(map));
          return;
        }

        if (call.method_name() == "setAutoStart") {
          bool enabled = false;
          if (args) {
            auto it = args->find(flutter::EncodableValue("enabled"));
            if (it != args->end() && std::holds_alternative<bool>(it->second)) {
              enabled = std::get<bool>(it->second);
            }
          }
          result->Success(flutter::EncodableValue(SetAutoStart(enabled)));
          return;
        }

        if (call.method_name() == "setKeepAwake") {
          bool enabled = false;
          if (args) {
            auto it = args->find(flutter::EncodableValue("enabled"));
            if (it != args->end() && std::holds_alternative<bool>(it->second)) {
              enabled = std::get<bool>(it->second);
            }
          }
          result->Success(flutter::EncodableValue(SetKeepAwake(enabled)));
          return;
        }

        if (call.method_name() == "pasteIntoActiveWindow") {
          result->Success(flutter::EncodableValue(PasteIntoActiveWindow()));
          return;
        }

        result->NotImplemented();
      });

  playback_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.voxbar.app/audio_playback",
      &flutter::StandardMethodCodec::GetInstance());
  playback_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HandlePlaybackCall(call, std::move(result));
      });

  hotkey_channel_ = std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
      messenger, "com.voxbar.app/hotkeys",
      &flutter::StandardMethodCodec::GetInstance());

  auto handler = std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](const flutter::EncodableValue*,
             std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& sink)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        event_sink_ = std::move(sink);
        return nullptr;
      },
      [this](const flutter::EncodableValue*)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        event_sink_.reset();
        return nullptr;
      });
  hotkey_channel_->SetStreamHandler(std::move(handler));
}

bool DesktopPlatformBridge::HandleWindowMessage(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_HOTKEY) {
    int id = static_cast<int>(wparam);
    auto it = hotkey_id_to_action_.find(id);
    if (it != hotkey_id_to_action_.end()) {
      EmitEvent("hotkey", it->second);
      return true;
    }
  }
  if (message == kTrayCallbackMsg) {
    if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
      ShowWindow(hwnd, SW_RESTORE);
      SetForegroundWindow(hwnd);
      EmitEvent("tray", "show_window");
      return true;
    }
    if (lparam == WM_RBUTTONUP) {
      EmitEvent("tray", "toggle_recording");
      return true;
    }
  }
  return false;
}

bool DesktopPlatformBridge::ConfigureTray(
    bool enabled, const std::wstring& tooltip, bool is_recording) {
  if (!hwnd_) return false;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;

  if (!enabled) {
    if (tray_added_) {
      Shell_NotifyIconW(NIM_DELETE, &nid);
      tray_added_ = false;
    }
    return true;
  }

  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallbackMsg;
  nid.hIcon = LoadIconW(nullptr, is_recording ? IDI_WARNING : IDI_APPLICATION);
  std::wstring tip = is_recording ? (L"[REC] " + tooltip) : tooltip;
  wcsncpy_s(nid.szTip, tip.c_str(), _TRUNCATE);

  BOOL ok = Shell_NotifyIconW(tray_added_ ? NIM_MODIFY : NIM_ADD, &nid);
  if (ok) tray_added_ = true;
  return ok != FALSE;
}

bool DesktopPlatformBridge::RegisterGlobalHotkey(
    const std::string& action_id,
    const std::string& shortcut,
    std::string* out_message) {
  if (!hwnd_ || action_id.empty()) {
    *out_message = "Window handle unavailable.";
    return false;
  }
  auto prev = action_to_hotkey_id_.find(action_id);
  if (prev != action_to_hotkey_id_.end()) {
    UnregisterHotKey(hwnd_, prev->second);
    hotkey_id_to_action_.erase(prev->second);
    action_to_hotkey_id_.erase(prev);
  }
  UINT mods = 0, vk = 0;
  if (!ParseShortcut(shortcut, &mods, &vk)) {
    *out_message = "Unsupported shortcut syntax: " + shortcut;
    return false;
  }
  int id = next_hotkey_id_++;
  if (!RegisterHotKey(hwnd_, id, mods, vk)) {
    *out_message = "RegisterHotKey failed (shortcut may be in use by another app).";
    return false;
  }
  hotkey_id_to_action_[id] = action_id;
  action_to_hotkey_id_[action_id] = id;
  *out_message = "Global shortcut active across all Windows apps.";
  return true;
}

void DesktopPlatformBridge::UnregisterAllHotkeys() {
  if (!hwnd_) return;
  for (const auto& kv : hotkey_id_to_action_) {
    UnregisterHotKey(hwnd_, kv.first);
  }
  hotkey_id_to_action_.clear();
  action_to_hotkey_id_.clear();
}

bool DesktopPlatformBridge::SetAutoStart(bool enabled) {
  HKEY key = nullptr;
  const wchar_t* subkey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
  if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_SET_VALUE, &key) != ERROR_SUCCESS) {
    return false;
  }
  bool ok = false;
  if (enabled) {
    wchar_t exe_path[MAX_PATH]{};
    DWORD len = GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
    if (len > 0) {
      std::wstring cmd = L"\"" + std::wstring(exe_path, len) + L"\"";
      ok = RegSetValueExW(
               key, L"VoxBar", 0, REG_SZ,
               reinterpret_cast<const BYTE*>(cmd.c_str()),
               static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
    }
  } else {
    LSTATUS st = RegDeleteValueW(key, L"VoxBar");
    ok = (st == ERROR_SUCCESS || st == ERROR_FILE_NOT_FOUND);
  }
  RegCloseKey(key);
  return ok;
}

bool DesktopPlatformBridge::SetKeepAwake(bool enabled) {
  EXECUTION_STATE flags = ES_CONTINUOUS;
  if (enabled) {
    flags |= ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED;
  }
  return SetThreadExecutionState(flags) != 0;
}

bool DesktopPlatformBridge::PasteIntoActiveWindow() {
  INPUT inputs[4]{};
  inputs[0].type = INPUT_KEYBOARD;
  inputs[0].ki.wVk = VK_CONTROL;

  inputs[1].type = INPUT_KEYBOARD;
  inputs[1].ki.wVk = 'V';

  inputs[2].type = INPUT_KEYBOARD;
  inputs[2].ki.wVk = 'V';
  inputs[2].ki.dwFlags = KEYEVENTF_KEYUP;

  inputs[3].type = INPUT_KEYBOARD;
  inputs[3].ki.wVk = VK_CONTROL;
  inputs[3].ki.dwFlags = KEYEVENTF_KEYUP;

  return SendInput(4, inputs, sizeof(INPUT)) == 4;
}

void DesktopPlatformBridge::HandlePlaybackCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (call.method_name() == "play") {
    std::string path;
    int pos_ms = 0;
    if (args) {
      auto it = args->find(flutter::EncodableValue("path"));
      if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
        path = std::get<std::string>(it->second);
      }
      it = args->find(flutter::EncodableValue("positionMs"));
      if (it != args->end() && std::holds_alternative<int>(it->second)) {
        pos_ms = std::get<int>(it->second);
      }
    }
    mciSendStringW(L"close voxbar_play", nullptr, 0, nullptr);
    std::wstring open_cmd = L"open \"" + Utf8ToWide(path) + L"\" alias voxbar_play";
    if (mciSendStringW(open_cmd.c_str(), nullptr, 0, nullptr) == 0) {
      std::wstring play_cmd = L"play voxbar_play from " + std::to_wstring(pos_ms);
      mciSendStringW(play_cmd.c_str(), nullptr, 0, nullptr);
      result->Success(flutter::EncodableValue(true));
      return;
    }
    result->Success(flutter::EncodableValue(false));
    return;
  }
  if (call.method_name() == "pause") {
    mciSendStringW(L"pause voxbar_play", nullptr, 0, nullptr);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (call.method_name() == "stop") {
    mciSendStringW(L"stop voxbar_play", nullptr, 0, nullptr);
    mciSendStringW(L"close voxbar_play", nullptr, 0, nullptr);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (call.method_name() == "seek") {
    int pos_ms = 0;
    if (args) {
      auto it = args->find(flutter::EncodableValue("positionMs"));
      if (it != args->end() && std::holds_alternative<int>(it->second)) {
        pos_ms = std::get<int>(it->second);
      }
    }
    std::wstring cmd = L"seek voxbar_play to " + std::to_wstring(pos_ms);
    mciSendStringW(cmd.c_str(), nullptr, 0, nullptr);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (call.method_name() == "setSpeed") {
    result->Success(flutter::EncodableValue(true));
    return;
  }
  result->NotImplemented();
}

void DesktopPlatformBridge::EmitEvent(
    const std::string& kind, const std::string& action) {
  if (!event_sink_) return;
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("kind")] = flutter::EncodableValue(kind);
  payload[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
  event_sink_->Success(flutter::EncodableValue(payload));
}

void DesktopPlatformBridge::Dispose() {
  mciSendStringW(L"close voxbar_play", nullptr, 0, nullptr);
  SetKeepAwake(false);
  UnregisterAllHotkeys();
  ConfigureTray(false, L"", false);
  event_sink_.reset();
  hwnd_ = nullptr;
}
