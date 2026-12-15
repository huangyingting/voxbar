#!/usr/bin/env bash
# CI: packs the Linux release bundle into an AppImage.
# Usage: linux_appimage.sh <bundle-dir> <output.AppImage>
set -euo pipefail
BUNDLE="$(cd "$1" && pwd)"
OUT="$2"
TOOL_VERSION=1.9.1
WORK="$(mktemp -d)"
APPDIR="$WORK/VoxBar.AppDir"

mkdir -p "$APPDIR/usr/bin"
cp -a "$BUNDLE/." "$APPDIR/usr/bin/"
# The installer is for the tarball; the AppImage is already the app.
rm -f "$APPDIR/usr/bin/install.sh"

cat > "$APPDIR/AppRun" <<'RUN'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/voxbar" "$@"
RUN
chmod +x "$APPDIR/AppRun"

sed 's|@EXEC@|voxbar|' "$BUNDLE/data/com.voxbar.voxbar.desktop" > "$APPDIR/com.voxbar.voxbar.desktop"
cp "$BUNDLE/data/com.voxbar.voxbar.png" "$APPDIR/com.voxbar.voxbar.png"
ln -s com.voxbar.voxbar.png "$APPDIR/.DirIcon"

curl -fsSL -o "$WORK/appimagetool" \
  "https://github.com/AppImage/appimagetool/releases/download/$TOOL_VERSION/appimagetool-x86_64.AppImage"
chmod +x "$WORK/appimagetool"
# No FUSE on CI runners: the tool unpacks itself instead of mounting.
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 "$WORK/appimagetool" --no-appstream "$APPDIR" "$OUT"
ls -lh "$OUT"
rm -rf "$WORK"
