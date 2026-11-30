# Taskmania prebuilt apps

Version **1.0.0**, built 2026-11-30 from branch `feature/android-app`.

| File | For |
|---|---|
| `taskmania-1.0.0-android-arm64.apk` | Android 7.0+ phones (64-bit ARM: every phone from about 2017 on, including Samsung Galaxy) |
| `taskmania-1.0.0-linux-x64.tar.gz` | 64-bit Linux with glibc 2.34+ (Ubuntu 22.04+, Debian 12+, Fedora 35+, Mint 21+) |

SHA-256:

```
f2bbaf0c2807fc93a3378a7f29ae171930b23ad4af80cfae6f9928ad7ecb32c5  taskmania-1.0.0-android-arm64.apk
6ea1f77efceb9b02312fdc40152ac12f4444ac7bc09a156c575a9c6266093395  taskmania-1.0.0-linux-x64.tar.gz
```

## Android

1. Copy the APK to the phone (or download it from GitHub on the phone) and open it.
2. Allow "Install unknown apps" for the app you opened it with, when asked.
3. Open Taskmania, sign in, and allow notifications, alarms and (optionally) calendar access.

The APK is signed with the Taskmania release key, so later versions install over it as
updates. A build from `flutter run` (debug key) cannot update it: uninstall one before
installing the other.

## Linux

```bash
tar xzf taskmania-1.0.0-linux-x64.tar.gz
taskmania/install.sh            # installs to ~/.local/share/taskmania, no root needed
taskmania                       # or "Taskmania" in the app menu
```

- Needs `libgtk-3-0` and, for the tray icon, `libayatana-appindicator3-1` (both preinstalled
  on most desktops; otherwise `sudo apt install libgtk-3-0 libayatana-appindicator3-1`).
- GNOME needs the *AppIndicator and KStatusNotifierItem Support* extension to show the tray icon.
- To update, extract the new archive and run its `install.sh` again (it stops the running copy).
- To remove: `taskmania/uninstall.sh`. Your local data stays in
  `~/.local/share/com.codecompany.taskmania` until you delete it.

## Rebuilding

On the Windows dev box: `powershell -ExecutionPolicy Bypass -File scripts\build_releases.ps1`.
It builds both files into this folder and prints their SHA-256. The Android signing key is
not in git (see `app/android/key.properties`).
