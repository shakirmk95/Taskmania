#!/usr/bin/env bash
# Builds the Linux release bundle and packs it as releases/taskmania-<version>-linux-x64.tar.gz
# (any distribution, per-user install) and releases/taskmania_<version>_amd64.deb (Debian/Ubuntu).
#   scripts/package_linux.sh [build-dir]
# On the Windows dev box this runs inside WSL (see build_releases.ps1): the source is copied to
# build-dir first, because building on /mnt/c is slow.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="${1:-$HOME/work/app}"
mkdir -p "$work"
rsync -a --delete --exclude build --exclude .dart_tool --exclude android/.gradle \
      --exclude android/key.properties "$repo/app/" "$work/"
cd "$work"
flutter build linux --release
version="$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)"
stage="$(mktemp -d)"
mkdir "$stage/taskmania"
cp -a build/linux/x64/release/bundle/. "$stage/taskmania/"
cp linux/packaging/install.sh linux/packaging/uninstall.sh linux/packaging/taskmania.desktop "$stage/taskmania/"
chmod +x "$stage/taskmania/install.sh" "$stage/taskmania/uninstall.sh"
out="$repo/releases/taskmania-$version-linux-x64.tar.gz"
mkdir -p "$repo/releases"
tar -C "$stage" --owner=0 --group=0 -czf "$out" taskmania
rm -rf "$stage"
echo "$out"

# Debian/Ubuntu package: /opt/taskmania, /usr/bin/taskmania, menu entry and icon.
deb="$(mktemp -d)"
mkdir -p "$deb/DEBIAN" "$deb/opt/taskmania" "$deb/usr/bin" "$deb/usr/share/applications" \
         "$deb/usr/share/icons/hicolor/512x512/apps"
cp -a build/linux/x64/release/bundle/. "$deb/opt/taskmania/"
ln -s /opt/taskmania/taskmania "$deb/usr/bin/taskmania"
cp linux/packaging/taskmania.desktop "$deb/usr/share/applications/"
cp assets/app_icon.png "$deb/usr/share/icons/hicolor/512x512/apps/taskmania.png"
# Files copied from a Windows checkout can carry the executable bit; mktemp dirs are 0700.
chmod 755 "$deb"
chmod 644 "$deb/usr/share/applications/taskmania.desktop" "$deb/usr/share/icons/hicolor/512x512/apps/taskmania.png"
cat > "$deb/DEBIAN/control" <<EOF
Package: taskmania
Version: $version
Section: utils
Priority: optional
Architecture: amd64
Depends: libgtk-3-0, libayatana-appindicator3-1 | libappindicator3-1
Installed-Size: $(du -sk "$deb/opt" | cut -f1)
Maintainer: Mohammed Shakir <shakirmk95@gmail.com>
Homepage: https://github.com/shakirmk95/Taskmania
Description: Task manager with reminders, sticky notes and sync
 Taskmania keeps tasks, deadlines, reminders and notes in sync between
 Android and Linux through Firebase. It runs in the tray, fires reminders
 with Done/Snooze buttons and shows Quick add, Today and Upcoming as
 sticky notes on the desktop.
EOF
debout="$repo/releases/taskmania_${version}_amd64.deb"
dpkg-deb --root-owner-group --build "$deb" "$debout" >/dev/null
rm -rf "$deb"
echo "$debout"
