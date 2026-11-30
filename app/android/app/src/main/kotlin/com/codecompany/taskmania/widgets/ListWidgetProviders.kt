package com.codecompany.taskmania.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import com.codecompany.taskmania.MainActivity
import com.codecompany.taskmania.QuickAddActivity
import com.codecompany.taskmania.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent

/** Shared implementation for the Today and Agenda list widgets. */
abstract class ListWidgetProvider : AppWidgetProvider() {
    abstract val mode: String
    abstract val title: String
    abstract val openUri: String

    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
        val all = WidgetTasks.load(ctx)
        val count = if (mode == MODE_TODAY) WidgetTasks.today(all).size else all.size
        for (id in ids) mgr.updateAppWidget(id, build(ctx, id, count))
        @Suppress("DEPRECATION")
        mgr.notifyAppWidgetViewDataChanged(ids, R.id.widget_list)
    }

    private fun build(ctx: Context, widgetId: Int, count: Int): RemoteViews {
        val v = RemoteViews(ctx.packageName, R.layout.widget_list)
        v.setTextViewText(R.id.widget_title, title)
        v.setTextViewText(R.id.widget_count, if (count > 0) count.toString() else "")
        val signedIn = WidgetTasks.signedIn(ctx)
        v.setTextViewText(
            R.id.widget_empty,
            when {
                !signedIn -> "Open Taskmania and sign in"
                mode == MODE_TODAY -> "Nothing due today 🎉"
                else -> "No upcoming tasks"
            },
        )

        // list adapter (unique data uri per widget so each gets its own factory)
        val svc = Intent(ctx, TaskListWidgetService::class.java).apply {
            putExtra(TaskListWidgetService.EXTRA_MODE, mode)
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
            data = Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
        }
        @Suppress("DEPRECATION")
        v.setRemoteAdapter(R.id.widget_list, svc)
        v.setEmptyView(R.id.widget_list, R.id.widget_empty)

        // row/checkbox clicks: mutable template, items fill in the taskmania:// uri
        val template = PendingIntent.getActivity(
            ctx, widgetId,
            Intent(ctx, WidgetActionActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
        )
        v.setPendingIntentTemplate(R.id.widget_list, template)

        // header opens the matching view in the app, + opens quick add
        v.setOnClickPendingIntent(
            R.id.widget_header,
            HomeWidgetLaunchIntent.getActivity(ctx, MainActivity::class.java, Uri.parse(openUri)),
        )
        v.setOnClickPendingIntent(R.id.widget_add, quickAddIntent(ctx, voice = false))
        v.setViewVisibility(R.id.widget_add, if (signedIn) View.VISIBLE else View.GONE)
        return v
    }

    companion object {
        const val MODE_TODAY = "today"
        const val MODE_AGENDA = "agenda"

        fun quickAddIntent(ctx: Context, voice: Boolean): PendingIntent {
            val i = Intent(ctx, QuickAddActivity::class.java).apply {
                putExtra(QuickAddActivity.EXTRA_VOICE, voice)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
            }
            return PendingIntent.getActivity(
                ctx, if (voice) 9002 else 9001, i,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}

class TodayWidgetProvider : ListWidgetProvider() {
    override val mode = MODE_TODAY
    override val title = "Today"
    override val openUri = "taskmania://today"
}

class AgendaWidgetProvider : ListWidgetProvider() {
    override val mode = MODE_AGENDA
    override val title = "Upcoming"
    override val openUri = "taskmania://agenda"
}

/** Sticky-note style input bar: tap to type, mic to dictate. */
class QuickAddWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
        for (id in ids) {
            val v = RemoteViews(ctx.packageName, R.layout.widget_quick_add)
            v.setOnClickPendingIntent(R.id.quick_add_text, ListWidgetProvider.quickAddIntent(ctx, voice = false))
            v.setOnClickPendingIntent(R.id.quick_add_mic, ListWidgetProvider.quickAddIntent(ctx, voice = true))
            mgr.updateAppWidget(id, v)
        }
    }
}
