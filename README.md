# Taskmania

A TickTick-style task manager for Android (and Linux, in progress). Flutter + Firebase, offline-first.
The design and roadmap are in [docs/PLAN.md](docs/PLAN.md).

## What works (Android, phase 1)

- **Accounts:** register / sign in with email and password. Email verification and password
  reset are included. Each user's data is stored separately in Firestore.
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
- **Notifications:**
  - reminders, plus repeated "nag" reminders until the task is done
  - start approaching, deadline approaching
  - **running out of time**: remaining effort no longer fits before the due time
  - Done / Snooze buttons, which work even when the app is closed
  - exact alarms, re-scheduled after a reboot
- **Views:** Today, Next 7 days, Inbox, All, per list, per tag, Completed, search,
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

- **Phone calendar** (Settings → Phone calendar). This uses Android's calendar provider, so it
  works with Samsung Calendar and any account on the phone, without signing in to Google or
  Microsoft.
  - **Add dated tasks to the phone calendar.** Tasks go into a phone-only "Taskmania" calendar by
    default, or into any calendar you can write to. A task with only a due time becomes an
    event for its effort (or 30 minutes) ending at the due time. Completed and deleted tasks are
    removed, including when you tick them on a widget. Signing out removes the events too.
  - **Show calendar events.** Events from the calendars you pick appear in Today and in the
    Timeline, read-only. Tap one to open it in your calendar app.
  - Code: the local plugin in `app/packages/taskmania_calendar` (Java, `CalendarContract`).

Not built yet: Google/Microsoft calendar sync through their cloud APIs (this needs OAuth apps
registered with them), and the Linux app. See the phases in the plan.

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

## Layout

```
app/lib/domain/     models, SmartParser, Recurrence (RRULE subset), DeadlineRules (risk, Eisenhower)
app/lib/data/       LocalStore (sqflite), Repository, SyncEngine (Firestore)
app/lib/services/   notifications, settings
app/lib/ui/         screens
app/test/           parser, recurrence and rule tests
firebase/           Firestore security rules
```
