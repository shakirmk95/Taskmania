package com.codecompany.taskmania.widgets

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import com.codecompany.taskmania.R

/** Supplies the rows of the Today / Agenda widgets. */
class TaskListWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        Factory(applicationContext, intent.getStringExtra(EXTRA_MODE) ?: ListWidgetProvider.MODE_TODAY)

    private class Factory(val ctx: Context, val mode: String) : RemoteViewsFactory {
        private var items: List<WTask> = emptyList()

        override fun onCreate() {}
        override fun onDestroy() {}

        override fun onDataSetChanged() {
            val all = WidgetTasks.load(ctx)
            items = if (mode == ListWidgetProvider.MODE_TODAY) WidgetTasks.today(all) else WidgetTasks.agenda(all)
        }

        override fun getCount() = items.size
        override fun getLoadingView(): RemoteViews? = null
        override fun getViewTypeCount() = 1
        override fun getItemId(position: Int) = items.getOrNull(position)?.id?.hashCode()?.toLong() ?: position.toLong()
        override fun hasStableIds() = true

        override fun getViewAt(position: Int): RemoteViews {
            val t = items.getOrNull(position) ?: return RemoteViews(ctx.packageName, R.layout.widget_list_item)
            val v = RemoteViews(ctx.packageName, R.layout.widget_list_item)
            v.setTextViewText(R.id.item_title, t.title)
            val line = if (mode == ListWidgetProvider.MODE_TODAY) WidgetTasks.todayLine(ctx, t) else WidgetTasks.agendaLine(ctx, t)
            v.setTextViewText(R.id.item_subtitle, line)
            v.setViewVisibility(R.id.item_subtitle, if (line.isBlank()) View.GONE else View.VISIBLE)
            if (WidgetTasks.isOverdue(t)) {
                v.setTextColor(R.id.item_subtitle, WidgetTasks.overdueColor)
            } else {
                v.setTextColor(R.id.item_subtitle, ctx.getColor(R.color.widget_text_secondary))
            }
            v.setInt(R.id.item_check, "setColorFilter", WidgetTasks.priorityColors[t.priority])
            if (t.color != 0) {
                v.setViewVisibility(R.id.item_list_color, View.VISIBLE)
                v.setInt(R.id.item_list_color, "setColorFilter", t.color)
            } else {
                v.setViewVisibility(R.id.item_list_color, View.INVISIBLE)
            }
            v.setOnClickFillInIntent(R.id.item_check, Intent().setData(Uri.parse("taskmania://complete?id=${Uri.encode(t.id)}")))
            v.setOnClickFillInIntent(R.id.item_root, Intent().setData(Uri.parse("taskmania://task?id=${Uri.encode(t.id)}")))
            return v
        }
    }

    companion object {
        const val EXTRA_MODE = "mode"
    }
}
