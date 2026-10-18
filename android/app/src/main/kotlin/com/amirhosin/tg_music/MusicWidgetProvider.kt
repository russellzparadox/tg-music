package com.amirhosin.tg_music

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.Bundle
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Home-screen widget (2x2 cover, 4x2 player, 4x4 player with Up Next). Data is
 * written by the Dart WidgetBridge through home_widget (SharedPreferences) and
 * drawn by [WidgetRenderer]. On Android 12+ one responsive RemoteViews carries
 * all three layouts; below that the layout is picked from the widget's size.
 *
 * Prev/play/next send media-button broadcasts to audio_service's
 * MediaButtonReceiver; favourite, shuffle, repeat and Up Next taps go through
 * [WidgetActionReceiver].
 */
class MusicWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        ctx: Context,
        mgr: AppWidgetManager,
        ids: IntArray,
        prefs: SharedPreferences,
    ) {
        ids.forEach { id -> WidgetRenderer.update(ctx, mgr, id, prefs) }
    }

    override fun onAppWidgetOptionsChanged(
        ctx: Context,
        mgr: AppWidgetManager,
        id: Int,
        newOptions: Bundle,
    ) {
        super.onAppWidgetOptionsChanged(ctx, mgr, id, newOptions)
        // Android 12+ switches layouts on its own; older versions need a redraw.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            WidgetRenderer.update(ctx, mgr, id, HomeWidgetPlugin.getData(ctx))
        }
    }
}
