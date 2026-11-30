#!/usr/bin/env bash
# Installs a built Taskmania bundle for the current user (no root needed).
#   cd app && flutter build linux --release && linux/packaging/install.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
bundle="${1:-$here/../../build/linux/x64/release/bundle}"
dest="${XDG_DATA_HOME:-$HOME/.local/share}"
[ -x "$bundle/taskmania" ] || { echo "No bundle at $bundle (run: flutter build linux --release)"; exit 1; }

mkdir -p "$dest/taskmania" "$HOME/.local/bin" "$dest/applications" "$dest/icons/hicolor/512x512/apps"
rsync -a --delete "$bundle/" "$dest/taskmania/"
ln -sf "$dest/taskmania/taskmania" "$HOME/.local/bin/taskmania"
cp "$here/taskmania.desktop" "$dest/applications/taskmania.desktop"
cp "$here/../../assets/app_icon.png" "$dest/icons/hicolor/512x512/apps/taskmania.png"
gtk-update-icon-cache -q "$dest/icons/hicolor" 2>/dev/null || true
update-desktop-database "$dest/applications" 2>/dev/null || true

echo "Installed to $dest/taskmania (command: taskmania)."
echo "Runtime needs: libgtk-3-0, libsqlite3-0, libayatana-appindicator3-1 (tray), a notification daemon."
echo "GNOME needs the 'AppIndicator and KStatusNotifierItem Support' extension for the tray icon."
