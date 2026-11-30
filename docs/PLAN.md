# Taskmania — Product & Technical Plan

A TickTick-style personal task manager for **Android** and **Linux desktop**, backed by
**Firebase** with open registration and per-user data isolation.

## Status (2026-11-30)

**Scope changes agreed with the owner:**
- **Removed:** Google Calendar and Microsoft Outlook/365 cloud sync (§4.8). Only the phone's own
  calendar (Android `CalendarContract`, which includes Samsung Calendar) is in scope.
- **Removed:** voice input on Linux (Vosk, §4.5). Voice input on Android already works and stays.

**Built and pushed (branch `feature/android-app`):**
- Phases 0–4, notes, and Android voice: the Android app with widgets, the Linux desktop app with
  tray, sticky notes and reminders (REST Firebase backend), Timeline, Eisenhower, Countdown,
  Markdown notes.
- Phone-calendar sync, two-way: tasks exported to a phone calendar (edits there flow back); events shown in
  Today, Timeline and the month Calendar.
- Subtasks, month Calendar view, battery-optimisation prompt, delete account (1.1.0).
- App icon from `design/icon.svg`.
- Prebuilt apps in [`releases/`](../releases/README.md): signed Android APK, Linux .deb and tarball
  (version 1.1.0).

**Still open (in suggested order):**
1. ~~Battery-optimisation prompt on Android~~ (done).
2. ~~Subtasks~~ (done: checklist inside a task).
3. ~~Month calendar view~~ (done: drawer → Calendar).
4. ~~Two-way phone-calendar sync~~ (done).
5. Google sign-in (needs the release key SHA-1 in Firebase). ~~Account deletion~~ (done, client-side: no Cloud Function needed).
6. ~~.deb package~~ (done). Still open: Play Store listing, AppImage/Flatpak, crash reporting.
7. Real-account testing of Linux sign-in and sync; tray icon on a real desktop.

---

## 1. Technology choices

| Concern | Choice | Why |
|---|---|---|
| App framework | **Flutter (Dart)** — one codebase for Android + Linux | Only mainstream toolkit with first-class support for both targets. |
| Local storage | **Drift (SQLite)** | Offline-first: the app always reads/writes locally, sync runs in the background. Widgets and the Linux daemon read the same DB. |
| Auth | **Firebase Auth** — email/password + Google sign-in | Open registration, email verification, password reset for free. |
| Cloud DB | **Cloud Firestore** | Per-user subcollections, realtime listeners, security rules. |
| State mgmt | Riverpod | Testable, works the same in app UI and headless daemon. |
| Notifications | `flutter_local_notifications` (Android: exact alarms; Linux: freedesktop D-Bus) | Same API on both platforms. |
| Rich notes | `appflowy_editor` (stored as Markdown) | Checklists, bullets, numbered lists, headings, paragraphs, quotes, code. |

### ⚠ Firebase on Linux
The official FlutterFire plugins **do not support Linux**. To handle this, sync goes through
one `RemoteStore` / `AuthService` interface with two implementations:

- **Android:** `firebase_auth` + `cloud_firestore` (official).
- **Linux:** `firedart` (pure-Dart Auth + Firestore client), falling back to the Firebase
  REST APIs (Identity Toolkit + Firestore REST) if needed.

The local SQLite DB is the source of truth on both platforms, so the rest of the app doesn't
need to know which implementation is running.

---

## 2. Architecture

```
┌──────────────────────── Flutter app (shared Dart) ────────────────────────┐
│  UI: Today · Lists · Calendar · Timeline · Eisenhower · Countdown · Notes │
│  Domain: Task, List, Tag, Note, Countdown, TimeLog, SmartParser, RRule    │
│  Services: ReminderScheduler · DeadlineWatcher · SyncEngine · Voice       │
│  Data: Drift (SQLite)  ◄──►  SyncEngine  ◄──►  RemoteStore (Firestore)    │
└───────────────────────────────────────────────────────────────────────────┘
        │ Android                                   │ Linux
        ├─ Glance home-screen widgets (Kotlin)     ├─ taskmania --daemon (systemd user svc)
        ├─ QuickAdd translucent Activity           │    ├─ tray icon + quick-add hotkey
        ├─ AlarmManager exact alarms               │    ├─ sticky-note widget windows
        ├─ WorkManager periodic sync/checks        │    ├─ D-Bus notifications
        └─ optional foreground service             │    └─ local IPC (Unix socket) to UI
```

### Sync engine (offline-first)
- Every record has `updatedAt` (ms), `deleted` (tombstone), and `deviceId`.
- Local writes are marked `dirty`, then pushed in batches. A Firestore snapshot listener pulls
  remote changes where `updatedAt > lastSyncedAt`.
- Conflicts: **last-write-wins per document** at first, with field-level merge for
  `consumedMinutes` and `status` later.
- Tombstones are purged after 30 days.

---

## 3. Data model (Firestore)

```
users/{uid}                      profile, createdAt, plan
users/{uid}/settings/main        working hours, notification prefs, default reminders, parser hints
users/{uid}/lists/{listId}       name, color, icon, sortOrder, keywords[]        ← "categories"
users/{uid}/tags/{tagId}         name, color
users/{uid}/tasks/{taskId}       (see below)
users/{uid}/timeLogs/{logId}     taskId, startAt, endAt, minutes
users/{uid}/notes/{noteId}       title, bodyMd, listId, tags[], pinned
users/{uid}/countdowns/{id}      title, targetAt, repeatYearly, showOnWidget, color
users/{uid}/calendarLinks/{id}   provider, externalCalendarId, syncDirection
```

**Task**
```jsonc
{
  "title": "Submit tax report",
  "descriptionMd": "- [ ] collect receipts\n- [x] form 16",
  "listId": "finance", "tags": ["govt"], "parentId": null, "sortOrder": 1200,
  "priority": 3,                       // 0 none, 1 low, 2 medium, 3 high
  "status": "open",                    // open | done | wontDo
  "startAt": 1764400000000, "dueAt": 1764500000000, "isAllDay": false, "tz": "Asia/Kolkata",
  "effortMinutes": 120, "consumedMinutes": 45,
  "rrule": "FREQ=MONTHLY;BYMONTHDAY=1", "repeatFrom": "due",   // due | completion
  "reminders": [{ "anchor": "due", "offsetMin": -60 }, { "anchor": "start", "offsetMin": -10 }],
  "nagEveryMin": 15,                   // repeat the reminder until acknowledged
  "quadrantOverride": null,            // 1..4, else derived
  "external": { "google": "evtId", "msgraph": null, "device": null },
  "createdAt": 0, "updatedAt": 0, "completedAt": null, "deleted": false, "deviceId": "..."
}
```

Security: users can only read/write under `users/{their uid}` — see
[`firebase/firestore.rules`](../firebase/firestore.rules).

---

## 4. How each feature will work

### 4.1 Widgets
**Android:** home-screen widgets are built natively with Jetpack Glance (Kotlin). The `home_widget`
package lets Flutter push data snapshots to them.
| Widget | Behaviour |
|---|---|
| Quick Add | Android widgets can't contain a text box, so tapping it opens a translucent **QuickAdd Activity** with the keyboard and a mic button. The smart parser shows a live preview of the fields it found. |
| Today | Scrollable list of overdue and today's tasks, each with a tick-to-complete checkbox (a Glance action that runs without opening the app). |
| Agenda | All upcoming tasks grouped by date, with the time on each line. |
| Countdown | The next pinned countdown. |

**Linux:** there's no standard desktop-widget API (GNOME has none; KDE has plasmoids). So the
daemon opens its own **sticky-note windows**: frameless, small, remember their position,
"keep below" or "keep above", and a translucency setting (via `window_manager`). One of each
type: Quick Add (a real text input), Today, and Agenda.
- On **X11** and **KDE Wayland** this works fully.
- On **GNOME Wayland**, apps can't place themselves or pin themselves below other windows. There
  the fallbacks are the tray menu plus a global quick-add shortcut (registered through the
  desktop's shortcut settings, which runs `taskmania --quick-add`).
- Optional later: a native KDE plasmoid / GNOME Shell extension that reads the daemon over D-Bus.

### 4.2 Time fields
`startAt`, `dueAt`, `effortMinutes`, `consumedMinutes` (all optional).
- `consumedMinutes` grows through a **focus/stopwatch timer** on the task, which writes `timeLogs`,
  or through manual entry.
- The progress bar shows consumed ÷ effort.

### 4.3 Smart notifications (`DeadlineWatcher`)
These run when a task changes, when the timer ticks, and on a 15-minute periodic check.
| Alert | Rule |
|---|---|
| Start approaching | `startAt - leadStart` (default 10 min) |
| Deadline approaching | `dueAt - leadDue` (default 1 h, plus a "due today" morning digest) |
| **Insufficient time** | `remaining = max(effort − consumed, 0)`; `available` = minutes left until `dueAt`, counting only **working hours** if they are set in Settings. Warn when `available < remaining × 1.2`, and say how far behind the task is. |
| Overload (later) | Sum of `remaining` for everything due today > working minutes left today |

Android schedules exact alarms (`SCHEDULE_EXACT_ALARM`), so alerts fire even when the app is
killed, and re-registers them after reboot (`BOOT_COMPLETED`). Linux timers live in the daemon.

### 4.4 Smart title parsing (`SmartParser`, rule-based, offline)
Example: `Pay rent every month on 1st 9am !high #bills ~Finance for 30m`
| Token | Meaning |
|---|---|
| `!high` `!!!` `!1` | priority |
| `#word` | tag (created if new) |
| `~List` / `^List` | list / category |
| `today`, `tmrw`, `next fri`, `on 12 dec`, `in 3 days`, `at 5pm`, `tonight` | due date and time |
| `from 2pm to 4pm`, `starts mon` | start (and end → effort) |
| `for 2h`, `takes 45m` | effort |
| `every day / weekday / 2 weeks / month on 1st / year`, `daily`, `weekly` | RRULE |
| `remind me 30m before` | reminder |

**Category inference** when there's no `~List` token:
1. Keywords stored on each list (e.g. Finance → rent, bill, tax).
2. A small learned word→list model (naive Bayes) trained from the user's past choices and
   synced through settings.
3. Suggestions are shown as chips; the user confirms or changes them.

Optional later: an LLM fallback for free-form sentences.

### 4.5 Voice input
- **Android:** `speech_to_text` (system recognizer).
- **Linux:** out of scope (removed 2026-11-30). The mic button is hidden on Linux.
- The transcript goes through `SmartParser`, so the voice command "remind me to call mom
  tomorrow at 6" becomes a task with a reminder.

### 4.6 Reminders
- Multiple reminders per task, relative to start or due, or at an absolute time.
- **Repeated reminders (nag mode):** re-notify every *N* minutes until the user marks the task
  done or taps "Got it".
- Notification actions: **Done**, **Snooze 10m / 1h / tomorrow**, **Start timer**.
- **Repeating tasks** use RFC 5545 RRULE (so they're compatible with calendars). Completing one
  creates the next occurrence, counted from the due date or the completion date.

### 4.7 Views
- **Today / Next 7 days / Inbox / per-list / per-tag / Completed**: the category and tag lists.
- **Timeline:** a horizontal Gantt chart (start → due bars, with effort shading), grouped by list.
  Drag to move, drag the edges to resize. Day / week / month zoom.
- **Calendar:** month / week / day views, including events from linked calendars.
- **Eisenhower matrix:** quadrants built from *Important* = priority ≥ 2 and *Urgent* = due within
  the next 48 h (both thresholds configurable). Dragging a task into another quadrant sets
  `quadrantOverride`, or optionally updates its priority/due date.
- **Countdown:** a list of upcoming dates (days/hours left), with a yearly-repeat option
  (birthdays) and a widget.
- **Notes:** Markdown notes (checklists, bullets, numbered lists, headings, paragraphs), stand-alone
  or attached to a task (`descriptionMd`).

### 4.8 Calendar sync
Only the **phone's own calendar**: the Android **CalendarContract** provider, through the local
plugin `app/packages/taskmania_calendar`. That covers Samsung Calendar and any account synced to
the phone (including Google and Exchange accounts added on the phone). Direct Google Calendar
and Microsoft Graph sync over OAuth was removed from scope on 2026-11-30.

- **Phase 1 (done):** one-way (tasks with a time → a phone-only "Taskmania" calendar or one the
  user picks), plus read-only import of events into Today and the Timeline.
- **Phase 2 (done):** two-way: renaming or moving an exported event in a calendar app updates
  the task (a changed length becomes the effort); deleting it there stops exporting that task
  until the task changes. If both sides changed, the task wins.

### 4.9 Background service
- **Android:** alarms + WorkManager (15-minute sync and deadline checks) cover everything
  without draining the battery. A **"Keep running" setting** adds a foreground service
  (`specialUse` type) with a persistent notification for users who want it always on. The app
  asks the user to exclude it from battery optimisation (important on Samsung/Xiaomi).
- **Linux:** `taskmania --daemon`, run as a **systemd user service** with an XDG autostart
  fallback. It owns notifications, the tray icon, widget windows and sync. The main UI window
  talks to it over a Unix socket.

### 4.10 Accounts
- Registration with email + password (email verification required) or Google sign-in.
  Password reset and account deletion (which deletes all of the user's data through a Cloud
  Function).
- All data is scoped by `uid`. A brand-new account gets an Inbox list, sample tasks and default
  settings.

---

## 5. Repository layout

```
app/                         Flutter project
  lib/
    core/        (db, sync, auth, di, platform)
    domain/      (models, smart_parser, rrule, deadline_rules)
    features/    (today, lists, timeline, calendar, matrix, countdown, notes, focus, settings, auth)
    daemon/      (linux headless entry, tray, widget windows, ipc)
  android/app/src/main/kotlin/.../widgets/   Glance widgets, QuickAddActivity, BootReceiver
  linux/packaging/            taskmania.service, .desktop, autostart, AppImage/Flatpak manifests
  test/                       parser, rrule, deadline rules, sync merge tests
firebase/
  firestore.rules  firestore.indexes.json  functions/ (account deletion, optional calendar webhooks)
docs/PLAN.md
```

---

## 6. Delivery phases

| Phase | Scope | Result |
|---|---|---|
| **0. Foundation** | Firebase project, Flutter scaffold, Auth (register/login), Drift schema, Task/List/Tag CRUD, sync engine | Log in on both devices and see the same tasks |
| **1. Smart capture** | SmartParser + tests, quick-add sheet, RRULE repeats, subtasks, priorities | TickTick-like task entry |
| **2. Reminders** | Notification scheduling, nag mode, notification actions, DeadlineWatcher incl. insufficient-time | Reliable alerts |
| **3. Always-on** | Android Glance widgets (Quick Add, Today, Agenda) + Linux daemon (systemd, tray, sticky widgets) | Capture without opening the app |
| **4. Views** | Today/Next 7, Calendar, Timeline, Eisenhower, Countdown, focus timer → consumed time | Planning views |
| **5. Notes & voice** | Markdown notes editor, Android STT | Rich notes and voice input |
| **6. Calendar sync** | Device calendar (Samsung and any phone account) — one-way, then two-way | Calendars in sync |
| **7. Ship** | APK / Play Store internal track; AppImage + .deb (+ Flatpak); crash reporting | Installable |

---

## 7. Known constraints and risks
- FlutterFire has no Linux support → the custom `RemoteStore` described in §1. Test sync on
  Linux early (Phase 0).
- GNOME Wayland blocks window positioning and "keep below" → the sticky widgets are degraded
  there (§4.1).
- Android 14+ restricts exact alarms and foreground services → needs permission prompts and a
  Play Store justification.
- OEM battery killers (Samsung, Xiaomi) → onboarding screen that walks the user through
  disabling battery optimisation.
- Firestore cost: per-user data is small and the free tier covers dozens of active users; this
  is controlled with incremental sync (`updatedAt` queries) rather than full reloads.
