#!/usr/bin/env sh
# Installs VoxBar for the current user: the app goes to ~/.local/opt/voxbar,
# a launcher to the applications menu, and the icon to the icon theme.
# Run it from the unpacked release folder: ./install.sh
# Remove with: ./install.sh --uninstall
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DEST="$HOME/.local/opt/voxbar"
DESKTOP="$DATA/applications/com.voxbar.voxbar.desktop"
ICON="$DATA/icons/hicolor/512x512/apps/com.voxbar.voxbar.png"

if [ "${1:-}" = "--uninstall" ]; then
  rm -rf "$DEST" "$DESKTOP" "$ICON"
  echo "VoxBar removed. Your notes stay in $DATA/voxbar."
  exit 0
fi

if [ "$HERE" != "$DEST" ]; then
  rm -rf "$DEST"
  mkdir -p "$DEST"
  cp -a "$HERE"/. "$DEST"/
fi
mkdir -p "$(dirname "$DESKTOP")" "$(dirname "$ICON")"
cp "$DEST/data/com.voxbar.voxbar.png" "$ICON"
sed "s|@EXEC@|$DEST/voxbar|" "$DEST/data/com.voxbar.voxbar.desktop" > "$DESKTOP"
command -v update-desktop-database >/dev/null 2>&1 &&
  update-desktop-database "$DATA/applications" >/dev/null 2>&1 || true
command -v gtk-update-icon-cache >/dev/null 2>&1 &&
  gtk-update-icon-cache -q -t "$DATA/icons/hicolor" >/dev/null 2>&1 || true

echo "VoxBar installed: open it from your applications menu, or run $DEST/voxbar"
if ! command -v parec >/dev/null 2>&1 && ! command -v pw-record >/dev/null 2>&1; then
  echo "To record, install PulseAudio tools: sudo apt install pulseaudio-utils"
  echo "  (Fedora: sudo dnf install pulseaudio-utils; Arch: sudo pacman -S libpulse)"
fi
