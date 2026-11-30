#!/usr/bin/env bash
# Builds the Linux release bundle and packs it as releases/taskmania-<version>-linux-x64.tar.gz.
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
