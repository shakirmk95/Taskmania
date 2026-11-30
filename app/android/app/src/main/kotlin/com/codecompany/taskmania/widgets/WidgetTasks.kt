package com.codecompany.taskmania.widgets

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.graphics.Color
import android.text.format.DateFormat
import org.json.JSONArray
import java.util.Calendar
import java.util.Date

/** A task as published by Flutter (lib/services/widget_sync.dart). */
data class WTask(
    val id: String,
    val title: String,
    val due: Long,
    val start: Long,
    val allDay: Boolean,
    val priority: Int,
    val color: Int,
    val repeat: Boolean,
) {
    val sortTime: Long get() = if (due > 0) due else start
}

object WidgetTasks {
    private const val PREFS = "HomeWidgetPreferences" // owned by the home_widget plugin
    const val KEY_TASKS = "tasks_json"

    val priorityColors = intArrayOf(
        Color.parseColor("#9E9E9E"), Color.parseColor("#4A90E2"),
        Color.parseColor("#F5A623"), Color.parseColor("#E5484D"),
    )
    val overdueColor: Int = Color.parseColor("#E5484D")

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun signedIn(ctx: Context): Boolean = try {
        prefs(ctx).getBoolean("signed_in", false)
    } catch (_: ClassCastException) {
        false
    }

    fun load(ctx: Context): List<WTask> {
        val raw = prefs(ctx).getString(KEY_TASKS, null) ?: return emptyList()
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).map { i ->
                val o = arr.getJSONObject(i)
                WTask(
                    id = o.getString("id"),
                    title = o.optString("t"),
                    due = o.optLong("d"),
                    start = o.optLong("s"),
                    allDay = o.optBoolean("a"),
                    priority = o.optInt("p").coerceIn(0, 3),
                    color = o.optLong("c").toInt(),
                    repeat = o.optBoolean("r"),
                )
            }
        } catch (e: Exception) {
            emptyList()
        }
    }

    /** Optimistically hide a completed task until Flutter republishes. */
    fun remove(ctx: Context, id: String) {
        val raw = prefs(ctx).getString(KEY_TASKS, null) ?: return
        try {
            val arr = JSONArray(raw)
            val out = JSONArray()
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                if (o.optString("id") != id) out.put(o)
            }
            prefs(ctx).edit().putString(KEY_TASKS, out.toString()).apply()
        } catch (_: Exception) {
        }
    }

    private fun startOfDay(t: Long, plusDays: Int = 0): Long = Calendar.getInstance().run {
        timeInMillis = t
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        add(Calendar.DAY_OF_YEAR, plusDays)
        timeInMillis
    }

    fun isOverdue(t: WTask, now: Long = System.currentTimeMillis()): Boolean {
        if (t.due <= 0) return false
        return if (t.allDay) t.due < startOfDay(now) else t.due < now
    }

    fun today(all: List<WTask>, now: Long = System.currentTimeMillis()): List<WTask> {
        val sod = startOfDay(now)
        val eod = startOfDay(now, 1)
        return all.filter { (it.due in 1 until eod) || (it.start in sod until eod) }
            .sortedWith(compareBy<WTask>({ !isOverdue(it, now) }, { !it.allDay }, { it.sortTime }, { -it.priority }))
    }

    fun agenda(all: List<WTask>): List<WTask> =
        all.sortedWith(compareBy<WTask>({ it.sortTime }, { -it.priority }))

    private fun time(ctx: Context, ms: Long): String = DateFormat.getTimeFormat(ctx).format(Date(ms))

    private fun dayLabel(ms: Long, now: Long): String {
        val diff = ((startOfDay(ms) - startOfDay(now)) / 86_400_000L).toInt()
        return when {
            diff == 0 -> "Today"
            diff == 1 -> "Tomorrow"
            diff == -1 -> "Yesterday"
            diff in 2..6 -> DateFormat.format("EEEE", ms).toString()
            else -> DateFormat.format("EEE, d MMM", ms).toString()
        }
    }

    /** Subtitle for the Today widget: just the time (or overdue date). */
    fun todayLine(ctx: Context, t: WTask, now: Long = System.currentTimeMillis()): String = when {
        isOverdue(t, now) -> "Overdue · " + dayLabel(t.due, now) + (if (t.allDay) "" else " " + time(ctx, t.due))
        t.due > 0 && t.allDay -> "All day"
        t.due > 0 && t.start > 0 && !t.allDay -> time(ctx, t.start) + " – " + time(ctx, t.due)
        t.due > 0 -> time(ctx, t.due)
        t.start > 0 -> "Starts " + time(ctx, t.start)
        else -> ""
    } + (if (t.repeat) "  ↻" else "")

    /** Subtitle for the Agenda widget: date + time on every line. */
    fun agendaLine(ctx: Context, t: WTask, now: Long = System.currentTimeMillis()): String {
        val ms = t.sortTime
        val prefix = if (isOverdue(t, now)) "Overdue · " else ""
        val start = if (t.due <= 0 && t.start > 0) "Starts " else ""
        val timePart = if (t.allDay) "" else " · " + time(ctx, ms)
        return prefix + start + dayLabel(ms, now) + timePart + (if (t.repeat) "  ↻" else "")
    }

    /** Ask every widget of [cls] to rebuild (header + list). */
    fun refreshAll(ctx: Context, cls: Class<*>, listId: Int?) {
        val mgr = AppWidgetManager.getInstance(ctx)
        val ids = mgr.getAppWidgetIds(ComponentName(ctx, cls))
        if (ids.isEmpty()) return
        ctx.sendBroadcast(android.content.Intent(ctx, cls).apply {
            action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
        })
        if (listId != null) {
            @Suppress("DEPRECATION")
            mgr.notifyAppWidgetViewDataChanged(ids, listId)
        }
    }
}
