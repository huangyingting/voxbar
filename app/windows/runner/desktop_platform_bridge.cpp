#include "desktop_platform_bridge.h"

#include <flutter/event_stream_handler_functions.h>

#include <commdlg.h>
#include <mmsystem.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wincrypt.h>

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

std::string WideToUtf8(const std::wstring& str) {
  if (str.empty()) return "";
  int needed = WideCharToMultiByte(
      CP_UTF8, 0, str.c_str(), -1, nullptr, 0, nullptr, nullptr);
  if (needed <= 0) return "";
  std::string out(static_cast<size_t>(needed - 1), '\0');
  WideCharToMultiByte(
      CP_UTF8, 0, str.c_str(), -1, &out[0], needed, nullptr, nullptr);
  return out;
}

const wchar_t* kSecretsRegSubkey = L"Software\\VoxBar\\SecureSecrets";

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
        if (call.method_name() == "ping") {
          result->Success(flutter::EncodableValue(true));
          return;
        }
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

        if (call.method_name() == "showNotification") {
          std::string title = "VoxBar";
          std::string body;
          if (args) {
            auto it = args->find(flutter::EncodableValue("title"));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              title = std::get<std::string>(it->second);
            }
            it = args->find(flutter::EncodableValue("body"));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              body = std::get<std::string>(it->second);
            }
          }
          bool ok = ShowNotification(Utf8ToWide(title), Utf8ToWide(body));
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

        if (call.method_name() == "pickLocalFile") {
          std::string title = "Select file";
          std::vector<std::string> exts;
          if (args) {
            auto it = args->find(flutter::EncodableValue("title"));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              title = std::get<std::string>(it->second);
            }
            it = args->find(flutter::EncodableValue("extensions"));
            if (it == args->end()) {
              it = args->find(flutter::EncodableValue("allowedExtensions"));
            }
            if (it != args->end() && std::holds_alternative<flutter::EncodableList>(it->second)) {
              for (const auto& item : std::get<flutter::EncodableList>(it->second)) {
                if (std::holds_alternative<std::string>(item)) {
                  exts.push_back(std::get<std::string>(item));
                }
              }
            }
          }
          std::string picked = PickLocalFileWin32(title, exts);
          if (picked.empty()) {
            result->Success(flutter::EncodableValue());
          } else {
            result->Success(flutter::EncodableValue(picked));
          }
          return;
        }

        if (call.method_name() == "shareFileOrText") {
          std::string file_path;
          if (args) {
            auto it = args->find(flutter::EncodableValue("filePath"));
            if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
              file_path = std::get<std::string>(it->second);
            }
          }
          result->Success(flutter::EncodableValue(ShareOrRevealFileWin32(file_path)));
          return;
        }

        result->NotImplemented();
      });

  security_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.voxbar.app/security",
      &flutter::StandardMethodCodec::GetInstance());
  security_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HandleSecurityCall(call, std::move(result));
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
    if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK ||
        lparam == NIN_BALLOONUSERCLICK) {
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

// Shows [body] as a tray notification (a toast on Windows 10/11), adding
// the tray icon if it is not there yet.
bool DesktopPlatformBridge::ShowNotification(const std::wstring& title,
                                             const std::wstring& body) {
  if (!hwnd_) return false;
  if (!tray_added_ && !ConfigureTray(true, L"VoxBar", false)) return false;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_INFO;
  nid.dwInfoFlags = NIIF_INFO;
  wcsncpy_s(nid.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(nid.szInfo, body.c_str(), _TRUNCATE);
  return Shell_NotifyIconW(NIM_MODIFY, &nid) != FALSE;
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

std::string DesktopPlatformBridge::PickLocalFileWin32(
    const std::string& title,
    const std::vector<std::string>& allowed_extensions) {
  wchar_t file_buf[4096]{};
  std::wstring filter;
  std::wstring spec;
  for (const auto& raw_ext : allowed_extensions) {
    std::string clean;
    clean.reserve(raw_ext.size());
    for (unsigned char ch : raw_ext) {
      if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
          (ch >= '0' && ch <= '9')) {
        clean.push_back(static_cast<char>(ch));
      }
    }
    if (clean.empty()) continue;
    if (!spec.empty()) spec += L";";
    spec += L"*." + Utf8ToWide(clean);
  }
  if (!spec.empty()) {
    filter.append(L"Supported Files");
    filter.push_back(L'\0');
    filter.append(spec);
    filter.push_back(L'\0');
  }
  filter.append(L"All Files (*.*)");
  filter.push_back(L'\0');
  filter.append(L"*.*");
  filter.push_back(L'\0');
  filter.push_back(L'\0');
  std::wstring wtitle = Utf8ToWide(title);
  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(OPENFILENAMEW);
  ofn.hwndOwner = hwnd_;
  ofn.lpstrFilter = filter.c_str();
  ofn.lpstrFile = file_buf;
  ofn.nMaxFile = static_cast<DWORD>(sizeof(file_buf) / sizeof(wchar_t));
  ofn.lpstrTitle = wtitle.c_str();
  ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
  if (!GetOpenFileNameW(&ofn)) {
    return "";
  }
  return WideToUtf8(std::wstring(file_buf));
}

bool DesktopPlatformBridge::ShareOrRevealFileWin32(const std::string& file_path) {
  if (file_path.empty()) return false;
  for (unsigned char ch : file_path) {
    if (ch == '"' || ch < 0x20) return false;
  }
  std::wstring args = L"/select,\"" + Utf8ToWide(file_path) + L"\"";
  HINSTANCE res = ShellExecuteW(
      hwnd_, L"open", L"explorer.exe", args.c_str(), nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<intptr_t>(res) > 32;
}

bool DesktopPlatformBridge::SaveDpapiSecret(
    const std::string& key, const std::string& value) {
  if (key.empty()) return false;
  DATA_BLOB in_blob{};
  in_blob.pbData = reinterpret_cast<BYTE*>(const_cast<char*>(value.data()));
  in_blob.cbData = static_cast<DWORD>(value.size());
  DATA_BLOB out_blob{};
  if (!CryptProtectData(
          &in_blob, L"VoxBarSecret", nullptr, nullptr, nullptr,
          CRYPTPROTECT_UI_FORBIDDEN, &out_blob)) {
    return false;
  }
  HKEY hkey = nullptr;
  bool ok = false;
  if (RegCreateKeyExW(
          HKEY_CURRENT_USER, kSecretsRegSubkey, 0, nullptr, 0,
          KEY_SET_VALUE, nullptr, &hkey, nullptr) == ERROR_SUCCESS) {
    std::wstring wkey = Utf8ToWide(key);
    ok = RegSetValueExW(
             hkey, wkey.c_str(), 0, REG_BINARY,
             out_blob.pbData, out_blob.cbData) == ERROR_SUCCESS;
    RegCloseKey(hkey);
  }
  LocalFree(out_blob.pbData);
  return ok;
}

bool DesktopPlatformBridge::ReadDpapiSecret(
    const std::string& key, std::string* out_value) {
  if (key.empty() || !out_value) return false;
  HKEY hkey = nullptr;
  if (RegOpenKeyExW(
          HKEY_CURRENT_USER, kSecretsRegSubkey, 0, KEY_QUERY_VALUE, &hkey) !=
      ERROR_SUCCESS) {
    return false;
  }
  std::wstring wkey = Utf8ToWide(key);
  DWORD type = 0;
  DWORD size = 0;
  if (RegQueryValueExW(hkey, wkey.c_str(), nullptr, &type, nullptr, &size) !=
          ERROR_SUCCESS ||
      type != REG_BINARY || size == 0) {
    RegCloseKey(hkey);
    return false;
  }
  std::vector<BYTE> enc(size);
  bool read_ok = RegQueryValueExW(
                     hkey, wkey.c_str(), nullptr, &type, enc.data(), &size) ==
                 ERROR_SUCCESS;
  RegCloseKey(hkey);
  if (!read_ok) return false;

  DATA_BLOB in_blob{};
  in_blob.pbData = enc.data();
  in_blob.cbData = size;
  DATA_BLOB out_blob{};
  if (!CryptUnprotectData(
          &in_blob, nullptr, nullptr, nullptr, nullptr,
          CRYPTPROTECT_UI_FORBIDDEN, &out_blob)) {
    return false;
  }
  out_value->assign(
      reinterpret_cast<const char*>(out_blob.pbData), out_blob.cbData);
  SecureZeroMemory(out_blob.pbData, out_blob.cbData);
  LocalFree(out_blob.pbData);
  return true;
}

bool DesktopPlatformBridge::DeleteDpapiSecret(const std::string& key) {
  if (key.empty()) return false;
  HKEY hkey = nullptr;
  if (RegOpenKeyExW(
          HKEY_CURRENT_USER, kSecretsRegSubkey, 0, KEY_SET_VALUE, &hkey) !=
      ERROR_SUCCESS) {
    return true;
  }
  std::wstring wkey = Utf8ToWide(key);
  LSTATUS st = RegDeleteValueW(hkey, wkey.c_str());
  RegCloseKey(hkey);
  return st == ERROR_SUCCESS || st == ERROR_FILE_NOT_FOUND;
}

void DesktopPlatformBridge::HandleSecurityCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (call.method_name() == "authenticateBiometric") {
    flutter::EncodableMap map;
    map[flutter::EncodableValue("authenticated")] = flutter::EncodableValue(false);
    map[flutter::EncodableValue("available")] = flutter::EncodableValue(false);
    map[flutter::EncodableValue("method")] = flutter::EncodableValue("dpapi-passphrase");
    map[flutter::EncodableValue("message")] =
        flutter::EncodableValue("Use your VoxBar vault passphrase or Windows DPAPI key.");
    result->Success(flutter::EncodableValue(map));
    return;
  }
  if (call.method_name() == "saveSecureSecret") {
    std::string key, value;
    if (args) {
      auto it = args->find(flutter::EncodableValue("key"));
      if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
        key = std::get<std::string>(it->second);
      }
      it = args->find(flutter::EncodableValue("value"));
      if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
        value = std::get<std::string>(it->second);
      }
    }
    result->Success(flutter::EncodableValue(SaveDpapiSecret(key, value)));
    return;
  }
  if (call.method_name() == "readSecureSecret") {
    std::string key, value;
    if (args) {
      auto it = args->find(flutter::EncodableValue("key"));
      if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
        key = std::get<std::string>(it->second);
      }
    }
    if (ReadDpapiSecret(key, &value)) {
      result->Success(flutter::EncodableValue(value));
    } else {
      result->Success(flutter::EncodableValue());
    }
    return;
  }
  if (call.method_name() == "deleteSecureSecret") {
    std::string key;
    if (args) {
      auto it = args->find(flutter::EncodableValue("key"));
      if (it != args->end() && std::holds_alternative<std::string>(it->second)) {
        key = std::get<std::string>(it->second);
      }
    }
    result->Success(flutter::EncodableValue(DeleteDpapiSecret(key)));
    return;
  }
  result->NotImplemented();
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
