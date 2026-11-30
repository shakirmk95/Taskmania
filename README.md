# Taskmania

A TickTick-style task manager for Android (and Linux, in progress). Flutter + Firebase, offline-first.
The design and roadmap are in [docs/PLAN.md](docs/PLAN.md).

**Install without building:** prebuilt Android APK, Debian/Ubuntu `.deb` and Linux archive are in
[releases/](releases/README.md).

## What works (Android, phase 1)

- **Accounts:** register / sign in with email and password. Email verification and password
  reset are included. Each user's data is stored separately in Firestore. **Settings → Delete account**
  (after re-entering the password) deletes all of the user's cloud data and then the account.
- **Offline-first sync:** a local SQLite database is the source of truth and syncs both ways
  with Firestore (`users/{uid}/…`). Conflicts are resolved last-write-wins.
- **Smart quick-add with voice:** the title is parsed for date/time, priority, category, tags,
  repeat, effort and reminders. Example:
  `Pay rent every month on 1st 9am !high #bills ~Finance for 30m remind me 1h before`.
  If no list is given, the app guesses one from each list's keywords and from your past choices.
- **Tasks:**
  - optional start time, due time, all-day, effort and time spent, with a stopwatch that adds
    to time spent
  - repeats (daily, weekdays, weekly on chosen days, monthly, yearly, custom; counted from the
    due date or the completion date)
  - tags, lists (categories), priority, and a Markdown description
  - **subtasks**: a checklist in the task (tick, rename, drag to reorder; progress such as 1/3
    shows in the list; a repeating task starts each occurrence with them unticked)
- **Notifications:**
  - reminders, plus repeated "nag" reminders until the task is done
  - start approaching, deadline approaching
  - **running out of time**: remaining effort no longer fits before the due time
  - Done / Snooze buttons, which work even when the app is closed
  - exact alarms, re-scheduled after a reboot
- **Views:** Today, Next 7 days, **Calendar** (month grid; repeating tasks and phone-calendar events
  included; double-tap a day to add), Inbox, All, per list, per tag, Completed, search,
  **Eisenhower matrix** (drag between quadrants), **Timeline** (Gantt; long-press a bar and drag
  to reschedule), **Countdown**, **Notes** (Markdown with tappable checklists).

- **Home-screen widgets** (Android, native `RemoteViews`):
  - **Quick add**: tap to type, or the mic to dictate. Opens a translucent quick-add window
    with the same live parsing.
  - **Today**: tick the circle to complete a task without opening the app; tap a row to open it.
  - **Upcoming**: every upcoming task, with the date and time on each line.
  - You can also pin widgets from Settings → Home-screen widgets.
- **Background:**
  - WorkManager syncs, re-plans reminders and refreshes the widgets about every 15 minutes, even
    when the app is closed.
  - Optional **Keep running** mode (Settings) adds a foreground service with a silent persistent
    notification.
  - After the first sign-in, the app asks once to be exempt from **battery optimisation** (also in
    Settings → Run in background), with a hint about Samsung's "Sleeping apps".

- **Phone calendar** (Settings → Phone calendar). This uses Android's calendar provider, so it
  works with Samsung Calendar and any account on the phone, without signing in to Google or
  Microsoft.
  - **Add dated tasks to the phone calendar.** Tasks go into a phone-only "Taskmania" calendar by
    default, or into any calendar you can write to. A task with only a due time becomes an
    event for its effort (or 30 minutes) ending at the due time. Completed and deleted tasks are
    removed, including when you tick them on a widget. Signing out removes the events too.
  - **Edit in either place.** Rename or move a task's event in your calendar app and the task follows
    (a longer or shorter event becomes the effort). Delete the event there and Taskmania stops
    adding it back until you change the task. When both changed, the task wins.
  - **Show calendar events.** Events from the calendars you pick appear in Today and in the
    Timeline, read-only. Tap one to open it in your calendar app.
  - Code: the local plugin in `app/packages/taskmania_calendar` (Java, `CalendarContract`).

## Linux desktop app

The same Flutter code base, with Linux-specific parts in `app/lib/desktop/`:

- **Sign-in and sync** use Firebase's REST APIs, because FlutterFire has no Linux support
  (`lib/backend/rest_backend.dart`). The refresh token is stored with mode 0600 in
  `~/.local/share/com.codecompany.taskmania/`. Changes from other devices are picked up about
  every 20 seconds, and immediately after a local change.
- **Always running:** closing the window hides Taskmania to the tray; quit it from the tray menu.
  It registers itself in `~/.config/autostart` so that it starts hidden at login. You can turn
  both off in Settings → Desktop.
- **Reminders:** Linux has no scheduled notifications, so the background process fires them
  itself. Notifications have **Done** and **Snooze** buttons.
- **Sticky notes**, the desktop version of the widgets: **Quick add**, **Today** and **Upcoming**
  (with the date and time on each line). Open them from the tray menu or Settings → Desktop, or
  with `taskmania --sticky=today`. Drag the header to move a note, and use the pin to keep it on
  top. Open notes come back at the next start.
- **Command line:** `taskmania` (open or focus), `--quick-add`, `--sticky=today|agenda|quickadd`,
  `--hidden`, `--quit`. A second launch hands the command to the running copy over a unix
  socket.
- **Not on Linux:** voice input (out of scope; `speech_to_text` has no Linux backend) and
  phone-calendar sync.

Build and install on a Linux machine (Ubuntu/Debian):

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libx11-dev libxi-dev \
                 libsqlite3-dev libayatana-appindicator3-dev
cd app && flutter build linux --release && linux/packaging/install.sh
```

GNOME needs the *AppIndicator and KStatusNotifierItem Support* extension to show the tray icon.
Sticky notes run under X11 (XWayland on Wayland desktops), so that keeping them on top and
remembering their position work.

For testing without an account, debug builds accept `TASKMANIA_DEBUG_UID=<any id>`, as an
environment variable on Linux or as `flutter run --dart-define=TASKMANIA_DEBUG_UID=<id>` on
Android. It gives an offline, signed-in local user and is ignored in release builds.

Google/Microsoft cloud calendar sync and Linux voice input are out of scope. What is still open
is listed under "Status" in the plan.

### Testing on the emulator without a login

Debug builds export `QuickAddActivity` and `WidgetActionActivity` (`app/android/app/src/debug`),
so the widget paths can be driven with adb:

```powershell
adb shell am start -n com.codecompany.taskmania/.QuickAddActivity
adb shell am start -n com.codecompany.taskmania/.widgets.WidgetActionActivity -d "taskmania://complete?id=<taskId>"
```

They work against the local database of the last signed-in user (`flutter.lastUid` in
`FlutterSharedPreferences`).

## One-time Firebase setup

1. Firebase console → **Authentication** → Sign-in method → enable **Email/Password**.
2. **Firestore Database** → create a database (production mode).
3. Firestore → **Rules**: paste [firebase/firestore.rules](firebase/firestore.rules) and **Publish**.

## Build and run (Windows host)

```powershell
cd app
flutter pub get
flutter run            # with a phone connected (USB debugging) or an emulator
flutter build apk      # build/app/outputs/flutter-apk/app-release.apk
```

Windows needs **Developer Mode** turned on (Settings → System → For developers) so Flutter can
create symlinks for plugins.

Smart App Control blocks Flutter's test runner on this PC, so run the unit tests in WSL:

```bash
cd ~/work/app && flutter test   # after copying the project into WSL (rsync, excluding build/ and .dart_tool/)
```

## Release builds

`scripts\build_releases.ps1` builds the signed APK and the Linux archive into `releases/`.
Release signing reads `app/android/key.properties` (git-ignored):

```
storePassword=…
keyPassword=…
keyAlias=taskmania
storeFile=C:/Workspace/keys/taskmania-release.jks
```

Without that file, release builds are signed with the debug key. Keep the keystore and its
password backed up: Android only installs updates signed with the same key.

## App icon

The source is [design/icon.svg](design/icon.svg). After changing it, regenerate every icon on Windows:

```powershell
powershell -ExecutionPolicy Bypass -File design\make_icons.ps1
```

It renders the SVG with headless Edge and writes the Android launcher icons (legacy and adaptive),
the white notification icon, and `app/assets/app_icon.png` and `tray_icon.png` for Linux. The tray
and notification icons use the logo without the word mark, which is unreadable at that size.

## Layout

```
app/lib/domain/     models, SmartParser, Recurrence (RRULE subset), DeadlineRules (risk, Eisenhower)
app/lib/data/       LocalStore (sqflite), Repository, SyncEngine (Firestore)
app/lib/services/   notifications, settings
app/lib/ui/         screens
app/test/           parser, recurrence and rule tests
firebase/           Firestore security rules
```
