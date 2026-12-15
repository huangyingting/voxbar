#include "desktop_bridge.h"

#include <X11/Xlib.h>
#include <dlfcn.h>
#include <gdk/gdkx.h>

#include <cctype>
#include <map>
#include <string>
#include <vector>

// The tray icon is an AppIndicator (what Ubuntu, KDE and most desktops
// show), loaded when asked for: VoxBar starts without the library too.
// Global hotkeys are X11 key grabs; Wayland doesn't let apps set them.
namespace {

typedef void* (*IndicatorNew)(const gchar*, const gchar*, int);
typedef void (*IndicatorSetStatus)(void*, int);
typedef void (*IndicatorSetMenu)(void*, GtkMenu*);
typedef void (*IndicatorSetIcon)(void*, const gchar*, const gchar*);
typedef void (*IndicatorSetTitle)(void*, const gchar*);
typedef void (*IndicatorSetLabel)(void*, const gchar*, const gchar*);

constexpr int kCategoryApplicationStatus = 0;
constexpr int kStatusPassive = 0;
constexpr int kStatusActive = 1;

struct Indicator {
  IndicatorNew create = nullptr;
  IndicatorSetStatus set_status = nullptr;
  IndicatorSetMenu set_menu = nullptr;
  IndicatorSetIcon set_icon = nullptr;
  IndicatorSetTitle set_title = nullptr;
  IndicatorSetLabel set_label = nullptr;
};

struct Hotkey {
  std::string action;
  int keycode;
  unsigned int modifiers;
};

struct Bridge {
  GtkWindow* window = nullptr;
  FlMethodChannel* desktop = nullptr;
  FlEventChannel* events = nullptr;
  bool listening = false;
  Indicator api;
  bool api_loaded = false;
  void* indicator = nullptr;
  GtkWidget* record_item = nullptr;
  bool tray_active = false;
  std::vector<Hotkey> hotkeys;
  bool filter_installed = false;
};

Bridge* bridge = nullptr;

bool chinese() {
  const char* lang = g_getenv("LANG");
  return lang != nullptr && g_str_has_prefix(lang, "zh");
}

void send_event(const char* kind, const char* action) {
  if (bridge->events == nullptr || !bridge->listening) return;
  g_autoptr(FlValue) event = fl_value_new_map();
  fl_value_set_string_take(event, "kind", fl_value_new_string(kind));
  fl_value_set_string_take(event, "action", fl_value_new_string(action));
  fl_event_channel_send(bridge->events, event, nullptr, nullptr);
}

void show_window() {
  gtk_widget_show(GTK_WIDGET(bridge->window));
  gtk_window_present(bridge->window);
}

// MARK: Tray

bool load_indicator() {
  if (bridge->api_loaded) return bridge->api.create != nullptr;
  bridge->api_loaded = true;
  void* lib = nullptr;
  for (const char* name :
       {"libayatana-appindicator3.so.1", "libappindicator3.so.1"}) {
    lib = dlopen(name, RTLD_NOW | RTLD_GLOBAL);
    if (lib != nullptr) break;
  }
  if (lib == nullptr) return false;
  Indicator api;
  api.create = reinterpret_cast<IndicatorNew>(dlsym(lib, "app_indicator_new"));
  api.set_status = reinterpret_cast<IndicatorSetStatus>(
      dlsym(lib, "app_indicator_set_status"));
  api.set_menu =
      reinterpret_cast<IndicatorSetMenu>(dlsym(lib, "app_indicator_set_menu"));
  api.set_icon = reinterpret_cast<IndicatorSetIcon>(
      dlsym(lib, "app_indicator_set_icon_full"));
  api.set_title = reinterpret_cast<IndicatorSetTitle>(
      dlsym(lib, "app_indicator_set_title"));
  api.set_label = reinterpret_cast<IndicatorSetLabel>(
      dlsym(lib, "app_indicator_set_label"));
  if (api.create == nullptr || api.set_status == nullptr ||
      api.set_menu == nullptr) {
    return false;
  }
  bridge->api = api;
  return true;
}

GtkWidget* add_item(GtkWidget* menu, const char* label, GCallback callback) {
  GtkWidget* item = gtk_menu_item_new_with_label(label);
  g_signal_connect(item, "activate", callback, nullptr);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  return item;
}

std::string icon_path() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) return APPLICATION_ID;
  g_autofree gchar* dir = g_path_get_dirname(exe);
  g_autofree gchar* icon =
      g_build_filename(dir, "data", APPLICATION_ID ".png", nullptr);
  return g_file_test(icon, G_FILE_TEST_EXISTS) ? icon : APPLICATION_ID;
}

bool configure_tray(bool enabled, const char* tooltip, bool recording) {
  if (!enabled) {
    if (bridge->indicator != nullptr) {
      bridge->api.set_status(bridge->indicator, kStatusPassive);
    }
    bridge->tray_active = false;
    return true;
  }
  if (!load_indicator()) return false;
  const bool zh = chinese();
  if (bridge->indicator == nullptr) {
    bridge->indicator = bridge->api.create(
        "voxbar", icon_path().c_str(), kCategoryApplicationStatus);
    if (bridge->indicator == nullptr) return false;
    GtkWidget* menu = gtk_menu_new();
    add_item(menu, zh ? "显示 VoxBar" : "Show VoxBar",
             G_CALLBACK(+[](GtkMenuItem*, gpointer) { show_window(); }));
    bridge->record_item = add_item(
        menu, "", G_CALLBACK(+[](GtkMenuItem*, gpointer) {
          send_event("tray", "toggle_recording");
        }));
    add_item(menu, zh ? "听写" : "Dictation",
             G_CALLBACK(+[](GtkMenuItem*, gpointer) {
               show_window();
               send_event("tray", "toggle_dictation");
             }));
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
    add_item(menu, zh ? "退出 VoxBar" : "Quit VoxBar",
             G_CALLBACK(+[](GtkMenuItem*, gpointer) {
               GtkApplication* app =
                   gtk_window_get_application(bridge->window);
               if (app != nullptr) g_application_quit(G_APPLICATION(app));
             }));
    gtk_widget_show_all(menu);
    bridge->api.set_menu(bridge->indicator, GTK_MENU(menu));
  }
  gtk_menu_item_set_label(
      GTK_MENU_ITEM(bridge->record_item),
      recording ? (zh ? "停止录音" : "Stop Recording")
                : (zh ? "开始录音" : "Start Recording"));
  if (bridge->api.set_title != nullptr) {
    bridge->api.set_title(bridge->indicator, tooltip);
  }
  if (bridge->api.set_label != nullptr) {
    bridge->api.set_label(bridge->indicator, recording ? "●" : "", "●");
  }
  bridge->api.set_status(bridge->indicator, kStatusActive);
  bridge->tray_active = true;
  return true;
}

// MARK: Global hotkeys

// The grabs also hold with Caps Lock and Num Lock on.
const unsigned int kLockVariants[] = {0, LockMask, Mod2Mask,
                                      LockMask | Mod2Mask};

GdkFilterReturn key_filter(GdkXEvent* xevent, GdkEvent*, gpointer) {
  XEvent* event = static_cast<XEvent*>(xevent);
  if (event->type != KeyPress) return GDK_FILTER_CONTINUE;
  const unsigned int state =
      event->xkey.state & ~(LockMask | Mod2Mask) &
      (ShiftMask | ControlMask | Mod1Mask | Mod4Mask);
  for (const Hotkey& hotkey : bridge->hotkeys) {
    if (static_cast<int>(event->xkey.keycode) == hotkey.keycode &&
        state == hotkey.modifiers) {
      send_event("hotkey", hotkey.action.c_str());
      return GDK_FILTER_REMOVE;
    }
  }
  return GDK_FILTER_CONTINUE;
}

void ungrab(Display* display, Window root, const Hotkey& hotkey) {
  for (unsigned int lock : kLockVariants) {
    XUngrabKey(display, hotkey.keycode, hotkey.modifiers | lock, root);
  }
}

// "Ctrl+Shift+R": Ctrl, Shift, Alt and Win (Super) with a letter, digit,
// Space or F1-F12.
FlValue* register_hotkey(const std::string& action,
                         const std::string& shortcut) {
  auto reply = [](bool ok, const char* message) {
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "registered", fl_value_new_bool(ok));
    fl_value_set_string_take(map, "message", fl_value_new_string(message));
    return map;
  };
  GdkDisplay* gdk_display = gdk_display_get_default();
  if (!GDK_IS_X11_DISPLAY(gdk_display)) {
    return reply(false,
                 "Wayland doesn't let apps set global shortcuts: add one in "
                 "your desktop's keyboard settings.");
  }
  unsigned int modifiers = 0;
  KeySym keysym = NoSymbol;
  g_auto(GStrv) parts = g_strsplit(shortcut.c_str(), "+", -1);
  for (gchar** part = parts; *part != nullptr; part++) {
    g_autofree gchar* p = g_ascii_strdown(g_strstrip(*part), -1);
    if (g_strcmp0(p, "ctrl") == 0 || g_strcmp0(p, "control") == 0) {
      modifiers |= ControlMask;
    } else if (g_strcmp0(p, "shift") == 0) {
      modifiers |= ShiftMask;
    } else if (g_strcmp0(p, "alt") == 0) {
      modifiers |= Mod1Mask;
    } else if (g_strcmp0(p, "win") == 0 || g_strcmp0(p, "super") == 0 ||
               g_strcmp0(p, "meta") == 0) {
      modifiers |= Mod4Mask;
    } else {
      std::string key = p;
      if (key.size() > 1 && key[0] == 'f') key[0] = 'F';
      keysym = XStringToKeysym(key.c_str());
    }
  }
  Display* display = GDK_DISPLAY_XDISPLAY(gdk_display);
  const int keycode =
      keysym == NoSymbol ? 0 : XKeysymToKeycode(display, keysym);
  if (keycode == 0 || modifiers == 0) {
    return reply(false, ("Unsupported shortcut: " + shortcut).c_str());
  }
  Window root = DefaultRootWindow(display);
  for (auto it = bridge->hotkeys.begin(); it != bridge->hotkeys.end();) {
    if (it->action == action) {
      ungrab(display, root, *it);
      it = bridge->hotkeys.erase(it);
    } else {
      ++it;
    }
  }
  Hotkey hotkey{action, keycode, modifiers};
  gdk_x11_display_error_trap_push(gdk_display);
  for (unsigned int lock : kLockVariants) {
    XGrabKey(display, keycode, modifiers | lock, root, True, GrabModeAsync,
             GrabModeAsync);
  }
  XSync(display, False);
  if (gdk_x11_display_error_trap_pop(gdk_display) != 0) {
    ungrab(display, root, hotkey);
    return reply(false, ("Another app holds " + shortcut).c_str());
  }
  bridge->hotkeys.push_back(hotkey);
  if (!bridge->filter_installed) {
    gdk_window_add_filter(gdk_get_default_root_window(), key_filter, nullptr);
    bridge->filter_installed = true;
  }
  return reply(true, "");
}

// MARK: Channels

const char* string_arg(FlValue* args, const char* key, const char* fallback) {
  FlValue* v = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                   ? fl_value_lookup_string(args, key)
                   : nullptr;
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(v)
             : fallback;
}

bool bool_arg(FlValue* args, const char* key, bool fallback) {
  FlValue* v = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                   ? fl_value_lookup_string(args, key)
                   : nullptr;
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL
             ? fl_value_get_bool(v)
             : fallback;
}

void handle_desktop(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  g_autoptr(FlValue) result = nullptr;
  if (g_strcmp0(method, "ping") == 0) {
    result = fl_value_new_bool(TRUE);
  } else if (g_strcmp0(method, "configureTray") == 0) {
    result = fl_value_new_bool(configure_tray(
        bool_arg(args, "enabled", true), string_arg(args, "tooltip", "VoxBar"),
        bool_arg(args, "isRecording", false)));
  } else if (g_strcmp0(method, "registerHotkey") == 0) {
    result = register_hotkey(string_arg(args, "actionId", ""),
                             string_arg(args, "shortcut", ""));
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

// With the tray icon, closing the window keeps VoxBar running there.
gboolean on_delete(GtkWidget* widget, GdkEvent*, gpointer) {
  if (!bridge->tray_active) return FALSE;
  gtk_widget_hide(widget);
  return TRUE;
}

}  // namespace

void desktop_bridge_attach_window(GtkWindow* window) {
  if (bridge == nullptr) bridge = new Bridge();
  bridge->window = window;
  g_signal_connect(window, "delete-event", G_CALLBACK(on_delete), nullptr);
}

void desktop_bridge_register(FlBinaryMessenger* messenger) {
  if (bridge == nullptr) bridge = new Bridge();
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  bridge->desktop = fl_method_channel_new(
      messenger, "com.voxbar.app/desktop_platform", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(bridge->desktop, handle_desktop,
                                            nullptr, nullptr);
  bridge->events = fl_event_channel_new(messenger, "com.voxbar.app/hotkeys",
                                        FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(
      bridge->events,
      [](FlEventChannel*, FlValue*, gpointer) -> FlMethodErrorResponse* {
        bridge->listening = true;
        return nullptr;
      },
      [](FlEventChannel*, FlValue*, gpointer) -> FlMethodErrorResponse* {
        bridge->listening = false;
        return nullptr;
      },
      nullptr, nullptr);
}
