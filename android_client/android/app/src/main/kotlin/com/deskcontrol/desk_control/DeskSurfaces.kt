package com.deskcontrol.desk_control

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.RemoteViews

private fun open(context: Context, page: String) = Intent(context, MainActivity::class.java).apply {
    action = "com.deskcontrol.OPEN_" + page
    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
}

private fun target(context: Context, page: String): PendingIntent = PendingIntent.getActivity(
    context, page.hashCode(), open(context, page), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
)

class DeskWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) {
            val view = RemoteViews(context.packageName, R.layout.desk_widget)
            view.setOnClickPendingIntent(R.id.music, target(context, "HOME"))
            view.setOnClickPendingIntent(R.id.remote, target(context, "REMOTE"))
            view.setOnClickPendingIntent(R.id.volume, target(context, "AUDIO"))
            view.setOnClickPendingIntent(R.id.actions, target(context, "ACTIONS"))
            manager.updateAppWidget(id, view)
        }
    }
}

abstract class DeskTile(private val page: String) : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply {
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    @Suppress("DEPRECATION")
    override fun onClick() {
        super.onClick()
        unlockAndRun {
            if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(target(this, page))
            else startActivityAndCollapse(open(this, page))
        }
    }
}

class RemoteTile : DeskTile("REMOTE")
class DeskHomeTile : DeskTile("HOME")
