package com.amirhosin.tg_music

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.view.KeyEvent
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Home-screen widget. Data is written by the Dart WidgetBridge through
 * home_widget (SharedPreferences). Buttons send media-button broadcasts to
 * audio_service's MediaButtonReceiver, so they work while the playback
 * notification (audio service) is alive.
 */
class MusicWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        ctx: Context,
        mgr: AppWidgetManager,
        ids: IntArray,
        prefs: SharedPreferences,
    ) {
        ids.forEach { id ->
            val v = RemoteViews(ctx.packageName, R.layout.music_widget)
            v.setTextViewText(
                R.id.w_title,
                prefs.getString("title", null) ?: ctx.getString(R.string.widget_idle_title),
            )
            v.setTextViewText(
                R.id.w_artist,
                prefs.getString("artist", null) ?: ctx.getString(R.string.widget_idle_artist),
            )
            v.setImageViewResource(
                R.id.w_play,
                if (prefs.getBoolean("playing", false)) R.drawable.widget_pause else R.drawable.widget_play,
            )
            val cover = prefs.getString("cover", "") ?: ""
            val bmp = if (cover.isNotEmpty()) decodeScaled(cover, 256) else null
            if (bmp != null) {
                v.setImageViewBitmap(R.id.w_cover, bmp)
            } else {
                v.setImageViewResource(R.id.w_cover, R.drawable.widget_cover_placeholder)
            }
            val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
            // Nothing is playing (no title saved): the app is not running, so
            // media-button broadcasts would go nowhere. Open the app instead.
            val idle = prefs.getString("title", null).isNullOrEmpty()
            if (idle && launch != null) {
                val open = openApp(ctx, launch)
                v.setOnClickPendingIntent(R.id.w_prev, open)
                v.setOnClickPendingIntent(R.id.w_play, open)
                v.setOnClickPendingIntent(R.id.w_next, open)
            } else {
                v.setOnClickPendingIntent(R.id.w_prev, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_PREVIOUS, 1))
                v.setOnClickPendingIntent(R.id.w_play, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, 2))
                v.setOnClickPendingIntent(R.id.w_next, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_NEXT, 3))
            }
            if (launch != null) {
                v.setOnClickPendingIntent(R.id.w_root, openApp(ctx, launch))
            }
            mgr.updateAppWidget(id, v)
        }
    }

    private fun openApp(ctx: Context, launch: Intent): PendingIntent =
        PendingIntent.getActivity(
            ctx, 0, launch,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    private fun mediaButton(ctx: Context, key: Int, req: Int): PendingIntent {
        val i = Intent(Intent.ACTION_MEDIA_BUTTON)
            .setComponent(ComponentName(ctx, "com.ryanheise.audioservice.MediaButtonReceiver"))
            .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, key))
        return PendingIntent.getBroadcast(
            ctx, req, i,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    /** Decodes a cover downscaled so its longest side is about [size] px; null on failure. */
    private fun decodeScaled(path: String, size: Int): Bitmap? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= size && bounds.outHeight / (sample * 2) >= size) {
                sample *= 2
            }
            BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
        } catch (e: Exception) {
            null
        } catch (e: OutOfMemoryError) {
            null
        }
    }
}
