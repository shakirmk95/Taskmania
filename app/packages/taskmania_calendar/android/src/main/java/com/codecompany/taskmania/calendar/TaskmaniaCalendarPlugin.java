package com.codecompany.taskmania.calendar;

import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.CalendarContract;
import android.provider.CalendarContract.Calendars;
import android.provider.CalendarContract.Events;
import android.provider.CalendarContract.Instances;

import androidx.annotation.NonNull;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TimeZone;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Thin bridge to the system calendar provider (CalendarContract). Every calendar on the phone
 * is reachable through it: Samsung Calendar, and Google/Exchange accounts synced to the device.
 * All provider work runs off the main thread.
 */
public class TaskmaniaCalendarPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private static final ExecutorService IO = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private MethodChannel channel;
    private Context context;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "taskmania/calendar");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
    }

    private interface Job {
        Object run() throws Exception;
    }

    private void async(MethodChannel.Result result, Job job) {
        IO.execute(() -> {
            try {
                Object value = job.run();
                main.post(() -> result.success(value));
            } catch (SecurityException e) {
                main.post(() -> result.error("permission", e.getMessage(), null));
            } catch (Exception e) {
                main.post(() -> result.error("calendar", String.valueOf(e), null));
            }
        });
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "listCalendars":
                async(result, this::listCalendars);
                break;
            case "ensureLocalCalendar":
                async(result, () -> ensureLocalCalendar(
                        call.argument("name"), call.argument("account"), ((Number) call.argument("color")).intValue()));
                break;
            case "upsertEvent":
                async(result, () -> upsertEvent(call.arguments()));
                break;
            case "deleteEvent":
                async(result, () -> deleteEvent(((Number) call.argument("eventId")).longValue()));
                break;
            case "getEvents":
                async(result, () -> getEvents(call.argument("eventIds")));
                break;
            case "instances":
                async(result, () -> instances(
                        ((Number) call.argument("from")).longValue(),
                        ((Number) call.argument("to")).longValue(),
                        call.argument("calendarIds")));
                break;
            case "openEvent": {
                long id = ((Number) call.argument("eventId")).longValue();
                Intent i = new Intent(Intent.ACTION_VIEW, ContentUris.withAppendedId(Events.CONTENT_URI, id));
                Number begin = call.argument("begin");
                Number end = call.argument("end");
                if (begin != null) i.putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, begin.longValue());
                if (end != null) i.putExtra(CalendarContract.EXTRA_EVENT_END_TIME, end.longValue());
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                try {
                    context.startActivity(i);
                    result.success(true);
                } catch (Exception e) {
                    result.success(false);
                }
                break;
            }
            default:
                result.notImplemented();
        }
    }

    private ContentResolver cr() {
        return context.getContentResolver();
    }

    private List<Map<String, Object>> listCalendars() {
        String[] proj = {
                Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME, Calendars.ACCOUNT_NAME, Calendars.ACCOUNT_TYPE,
                Calendars.CALENDAR_COLOR, Calendars.CALENDAR_ACCESS_LEVEL, Calendars.VISIBLE,
        };
        List<Map<String, Object>> out = new ArrayList<>();
        try (Cursor c = cr().query(Calendars.CONTENT_URI, proj, null, null, null)) {
            while (c != null && c.moveToNext()) {
                Map<String, Object> m = new HashMap<>();
                m.put("id", c.getLong(0));
                m.put("name", c.getString(1));
                m.put("account", c.getString(2));
                m.put("accountType", c.getString(3));
                m.put("color", c.getInt(4));
                m.put("writable", c.getInt(5) >= Calendars.CAL_ACCESS_CONTRIBUTOR);
                m.put("visible", c.getInt(6) == 1);
                out.add(m);
            }
        }
        return out;
    }

    /** Finds or creates a phone-only ("local") calendar; returns its id. */
    private long ensureLocalCalendar(String name, String account, int color) {
        String sel = Calendars.ACCOUNT_TYPE + "=? AND " + Calendars.ACCOUNT_NAME + "=?";
        String[] args = {CalendarContract.ACCOUNT_TYPE_LOCAL, account};
        try (Cursor c = cr().query(Calendars.CONTENT_URI, new String[]{Calendars._ID}, sel, args, null)) {
            if (c != null && c.moveToFirst()) return c.getLong(0);
        }
        Uri uri = Calendars.CONTENT_URI.buildUpon()
                .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
                .appendQueryParameter(Calendars.ACCOUNT_NAME, account)
                .appendQueryParameter(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
                .build();
        ContentValues v = new ContentValues();
        v.put(Calendars.ACCOUNT_NAME, account);
        v.put(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL);
        v.put(Calendars.NAME, name);
        v.put(Calendars.CALENDAR_DISPLAY_NAME, name);
        v.put(Calendars.CALENDAR_COLOR, color);
        v.put(Calendars.CALENDAR_ACCESS_LEVEL, Calendars.CAL_ACCESS_OWNER);
        v.put(Calendars.OWNER_ACCOUNT, account);
        v.put(Calendars.VISIBLE, 1);
        v.put(Calendars.SYNC_EVENTS, 1);
        v.put(Calendars.CALENDAR_TIME_ZONE, TimeZone.getDefault().getID());
        Uri created = cr().insert(uri, v);
        if (created == null) throw new IllegalStateException("could not create calendar");
        return ContentUris.parseId(created);
    }

    /**
     * Updates the event if it still exists, otherwise inserts it. Returns the event id.
     * All-day events must be given as UTC midnights (CalendarContract requirement).
     */
    private long upsertEvent(Map<String, Object> a) {
        boolean allDay = Boolean.TRUE.equals(a.get("allDay"));
        ContentValues v = new ContentValues();
        v.put(Events.TITLE, (String) a.get("title"));
        v.put(Events.DESCRIPTION, (String) a.get("description"));
        v.put(Events.DTSTART, ((Number) a.get("start")).longValue());
        v.put(Events.DTEND, ((Number) a.get("end")).longValue());
        v.put(Events.ALL_DAY, allDay ? 1 : 0);
        v.put(Events.EVENT_TIMEZONE, allDay ? "UTC" : TimeZone.getDefault().getID());
        v.put(Events.HAS_ALARM, 0); // Taskmania raises its own reminders
        Number eventId = (Number) a.get("eventId");
        if (eventId != null) {
            int n = cr().update(ContentUris.withAppendedId(Events.CONTENT_URI, eventId.longValue()), v, null, null);
            if (n > 0) return eventId.longValue();
        }
        v.put(Events.CALENDAR_ID, ((Number) a.get("calendarId")).longValue());
        Uri created = cr().insert(Events.CONTENT_URI, v);
        if (created == null) throw new IllegalStateException("could not insert event");
        return ContentUris.parseId(created);
    }

    private boolean deleteEvent(long id) {
        return cr().delete(ContentUris.withAppendedId(Events.CONTENT_URI, id), null, null) > 0;
    }

    /**
     * Current state of the given events (to notice edits made in a calendar app). Events that
     * no longer exist, or are deleted and waiting for their account to sync, are left out.
     */
    private List<Map<String, Object>> getEvents(List<Object> ids) {
        List<Map<String, Object>> out = new ArrayList<>();
        if (ids == null || ids.isEmpty()) return out;
        String[] proj = {Events._ID, Events.TITLE, Events.DTSTART, Events.DTEND, Events.ALL_DAY, Events.CALENDAR_ID};
        // Chunked so the IN (...) list stays well under SQLite's parameter limit.
        for (int from = 0; from < ids.size(); from += 500) {
            List<Object> part = ids.subList(from, Math.min(ids.size(), from + 500));
            StringBuilder sel = new StringBuilder(Events._ID + " IN (");
            String[] args = new String[part.size()];
            for (int i = 0; i < part.size(); i++) {
                sel.append(i == 0 ? "?" : ",?");
                args[i] = String.valueOf(((Number) part.get(i)).longValue());
            }
            sel.append(") AND ").append(Events.DELETED).append("=0");
            try (Cursor c = cr().query(Events.CONTENT_URI, proj, sel.toString(), args, null)) {
                while (c != null && c.moveToNext()) {
                    Map<String, Object> m = new HashMap<>();
                    long start = c.getLong(2);
                    m.put("eventId", c.getLong(0));
                    m.put("title", c.getString(1));
                    m.put("start", start);
                    // DTEND is empty for events stored with a DURATION; treat them as 30 minutes.
                    m.put("end", c.isNull(3) ? start + 30 * 60 * 1000L : c.getLong(3));
                    m.put("allDay", c.getInt(4) == 1);
                    m.put("calendarId", c.getLong(5));
                    out.add(m);
                }
            }
        }
        return out;
    }

    private List<Map<String, Object>> instances(long from, long to, List<Object> calendarIds) {
        List<Map<String, Object>> out = new ArrayList<>();
        if (calendarIds == null || calendarIds.isEmpty()) return out;
        Uri.Builder b = Instances.CONTENT_URI.buildUpon();
        ContentUris.appendId(b, from);
        ContentUris.appendId(b, to);
        StringBuilder sel = new StringBuilder(Instances.CALENDAR_ID + " IN (");
        String[] args = new String[calendarIds.size()];
        for (int i = 0; i < calendarIds.size(); i++) {
            sel.append(i == 0 ? "?" : ",?");
            args[i] = String.valueOf(((Number) calendarIds.get(i)).longValue());
        }
        sel.append(") AND ").append(Instances.STATUS).append("!=").append(Events.STATUS_CANCELED);
        String[] proj = {
                Instances.EVENT_ID, Instances.CALENDAR_ID, Instances.TITLE, Instances.BEGIN, Instances.END,
                Instances.ALL_DAY, Instances.DISPLAY_COLOR, Instances.EVENT_LOCATION, Instances.CALENDAR_DISPLAY_NAME,
        };
        try (Cursor c = cr().query(b.build(), proj, sel.toString(), args, Instances.BEGIN + " ASC")) {
            while (c != null && c.moveToNext()) {
                Map<String, Object> m = new HashMap<>();
                m.put("eventId", c.getLong(0));
                m.put("calendarId", c.getLong(1));
                m.put("title", c.getString(2));
                m.put("begin", c.getLong(3));
                m.put("end", c.getLong(4));
                m.put("allDay", c.getInt(5) == 1);
                m.put("color", c.getInt(6));
                m.put("location", c.getString(7));
                m.put("calendar", c.getString(8));
                out.add(m);
            }
        }
        return out;
    }
}
