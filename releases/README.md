# Taskmania prebuilt apps

Version **1.1.0**, built 2026-11-30 from branch `feature/android-app`.

| File | For |
|---|---|
| `taskmania-1.1.0-android-arm64.apk` | Android 7.0+ phones (64-bit ARM: every phone from about 2017 on, including Samsung Galaxy) |
| `taskmania_1.1.0_amd64.deb` | Ubuntu 22.04+, Debian 12+, Linux Mint 21+ (installs system-wide) |
| `taskmania-1.1.0-linux-x64.tar.gz` | Any 64-bit Linux with glibc 2.34+, e.g. Fedora 35+ (installs for your user, no root) |

SHA-256:

```
751ca2eabc48a56ca83fd153f4a6f71db8e582a9c2016d56d565509bf0b8bfac  taskmania-1.1.0-android-arm64.apk
7167cb9bea47056439b076b3b5752a58d859ee5cf8530baa03e0a96547008afb  taskmania_1.1.0_amd64.deb
d56f38e899cf7ce5d2cce91453529e49e4e5a3bca5c92aa6a4cf1d2d6ad3be27  taskmania-1.1.0-linux-x64.tar.gz
```

New in 1.1.0: subtasks, month calendar view, two-way phone-calendar sync, battery-optimisation
prompt, delete account, new app icon, `.deb` package.

## Android

1. Copy the APK to the phone (or download it from GitHub on the phone) and open it.
2. Allow "Install unknown apps" for the app you opened it with, when asked.
3. Open Taskmania, sign in, and allow notifications, alarms and (optionally) calendar access.

The APK is signed with the Taskmania release key, so later versions install over it as
updates. A build from `flutter run` (debug key) cannot update it: uninstall one before
installing the other.

## Linux

**Ubuntu / Debian (.deb):**

```bash
sudo apt install ./taskmania_1.1.0_amd64.deb      # pulls in GTK and the tray library if missing
taskmania                                          # or "Taskmania" in the app menu
```

Remove with `sudo apt remove taskmania`. Update by installing a newer `.deb`.

**Other distributions (.tar.gz, no root):**

```bash
tar xzf taskmania-1.1.0-linux-x64.tar.gz
taskmania/install.sh            # installs to ~/.local/share/taskmania
taskmania                       # or "Taskmania" in the app menu
```

- Needs `libgtk-3-0` and, for the tray icon, `libayatana-appindicator3-1` (preinstalled on most
  desktops).
- To update, extract the new archive and run its `install.sh` again (it stops the running copy).
- To remove: `taskmania/uninstall.sh`.

Either way, your local data stays in `~/.local/share/com.codecompany.taskmania` until you delete
it. GNOME needs the *AppIndicator and KStatusNotifierItem Support* extension to show the tray icon.

## Rebuilding

On the Windows dev box: `powershell -ExecutionPolicy Bypass -File scripts\build_releases.ps1`.
It builds all three files into this folder and prints their SHA-256. Bump `version:` in
`app/pubspec.yaml` first (the number after `+` must grow so Android accepts the update), and
delete the previous version's files. The Android signing key is not in git (see
`app/android/key.properties`).
