#!/usr/bin/env bash
# Installs Taskmania for the current user (no root needed). Works in two places:
#   - inside the prebuilt archive:  tar xzf taskmania-linux-x64.tar.gz && taskmania/install.sh
#   - in the source tree:           cd app && flutter build linux --release && linux/packaging/install.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
if [ -x "$here/taskmania" ]; then bundle="$here"; else bundle="${1:-$here/../../build/linux/x64/release/bundle}"; fi
dest="${XDG_DATA_HOME:-$HOME/.local/share}"
[ -x "$bundle/taskmania" ] || { echo "No bundle at $bundle (run: flutter build linux --release)"; exit 1; }

# Stop a running copy so its files can be replaced.
"$dest/taskmania/taskmania" --quit >/dev/null 2>&1 || true

mkdir -p "$HOME/.local/bin" "$dest/applications" "$dest/icons/hicolor/512x512/apps"
rm -rf "$dest/taskmania.new"
mkdir -p "$dest/taskmania.new"
cp -a "$bundle/taskmania" "$bundle/lib" "$bundle/data" "$dest/taskmania.new/"
rm -rf "$dest/taskmania"
mv "$dest/taskmania.new" "$dest/taskmania"
ln -sf "$dest/taskmania/taskmania" "$HOME/.local/bin/taskmania"
cp "$here/taskmania.desktop" "$dest/applications/taskmania.desktop"
cp "$bundle/data/flutter_assets/assets/app_icon.png" "$dest/icons/hicolor/512x512/apps/taskmania.png"
update-desktop-database "$dest/applications" 2>/dev/null || true
gtk-update-icon-cache -q "$dest/icons/hicolor" 2>/dev/null || true

echo "Installed to $dest/taskmania (command: taskmania, or Taskmania in the app menu)."
echo "Runtime needs: libgtk-3-0, libayatana-appindicator3-1 (tray) and a notification daemon."
echo "GNOME needs the 'AppIndicator and KStatusNotifierItem Support' extension for the tray icon."
