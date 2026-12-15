#ifndef RUNNER_DESKTOP_BRIDGE_H_
#define RUNNER_DESKTOP_BRIDGE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// The Linux side of VoxBar's tray icon and global hotkeys
// (com.voxbar.app/desktop_platform and com.voxbar.app/hotkeys).

// Before Flutter's view: with the tray icon, closing [window] hides it
// (Flutter would otherwise handle the close and quit).
void desktop_bridge_attach_window(GtkWindow* window);

void desktop_bridge_register(FlBinaryMessenger* messenger);

#endif  // RUNNER_DESKTOP_BRIDGE_H_
