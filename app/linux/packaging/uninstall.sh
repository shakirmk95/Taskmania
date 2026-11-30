#!/usr/bin/env bash
# Removes a per-user Taskmania install. Local task data and the sign-in are kept in
# ~/.local/share/com.codecompany.taskmania; delete that folder too for a clean slate.
set -u
dest="${XDG_DATA_HOME:-$HOME/.local/share}"
"$dest/taskmania/taskmania" --quit >/dev/null 2>&1 || true
rm -rf "$dest/taskmania" "$HOME/.local/bin/taskmania" "$dest/applications/taskmania.desktop" \
       "$dest/icons/hicolor/512x512/apps/taskmania.png" "$HOME/.config/autostart/taskmania.desktop"
update-desktop-database "$dest/applications" 2>/dev/null || true
echo "Taskmania removed."
