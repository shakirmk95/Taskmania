package com.codecompany.taskmania.widgets

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import com.codecompany.taskmania.MainActivity
import com.codecompany.taskmania.R
import es.antonborri.home_widget.HomeWidgetBackgroundReceiver
import es.antonborri.home_widget.HomeWidgetLaunchIntent

/**
 * Invisible trampoline for list-widget clicks (a single PendingIntent template can only target
 * one component):
 *  - taskmania://complete?id=…  → completes the task in Dart (home_widget background isolate)
 *    without opening the app; the row disappears immediately.
 *  - anything else               → opens the app at that uri.
 */
class WidgetActionActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent?.data
        if (uri != null) {
            if (uri.host == "complete") {
                uri.getQueryParameter("id")?.let { WidgetTasks.remove(this, it) }
                WidgetTasks.refreshAll(this, TodayWidgetProvider::class.java, R.id.widget_list)
                WidgetTasks.refreshAll(this, AgendaWidgetProvider::class.java, R.id.widget_list)
                sendBroadcast(Intent(this, HomeWidgetBackgroundReceiver::class.java).apply {
                    action = "es.antonborri.home_widget.action.BACKGROUND"
                    data = uri
                })
            } else {
                startActivity(Intent(this, MainActivity::class.java).apply {
                    action = HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION
                    data = uri
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                })
            }
        }
        finish()
    }
}
