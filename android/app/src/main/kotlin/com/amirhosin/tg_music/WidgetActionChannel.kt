package com.amirhosin.tg_music

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Route from the home-screen widget's buttons (favourite, shuffle, repeat, jump
 * to an Up Next song) to the Dart player.
 *
 * The widget's PendingIntents broadcast to [WidgetActionReceiver], which calls
 * the "action" method of this channel. That only works while the app's Flutter
 * engine is alive (the engine is kept by the playback service while music
 * plays). Without it, or when Dart does not answer, the app is opened instead.
 */
internal object WidgetActionChannel {
    const val NAME = "com.amirhosin.tg_music/widget"

    const val ACTION_FAVORITE = "com.amirhosin.tg_music.widget.FAVORITE"
    const val ACTION_SHUFFLE = "com.amirhosin.tg_music.widget.SHUFFLE"
    const val ACTION_REPEAT = "com.amirhosin.tg_music.widget.REPEAT"
    const val ACTION_JUMP = "com.amirhosin.tg_music.widget.JUMP"
    const val EXTRA_TRACK_ID = "trackId"

    @Volatile
    private var channel: MethodChannel? = null

    /** Called from MainActivity.configureFlutterEngine; replaces an older engine's channel. */
    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, NAME)
    }

    fun dispatch(ctx: Context, action: String, trackId: String?) {
        val ch = channel
        if (ch == null) {
            openApp(ctx)
            return
        }
        val args = HashMap<String, Any?>()
        args["action"] = action
        args["trackId"] = trackId
        try {
            ch.invokeMethod(
                "action",
                args,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {}

                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                        openApp(ctx)
                    }

                    override fun notImplemented() {
                        // Dart has not started listening yet (not logged in, or still starting).
                        openApp(ctx)
                    }
                },
            )
        } catch (e: Exception) {
            openApp(ctx)
        }
    }

    fun openApp(ctx: Context) {
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: return
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            ctx.startActivity(launch)
        } catch (e: Exception) {
            // Background activity starts can be refused; nothing more to do.
        }
    }
}

/** Receives the widget's explicit action broadcasts (see [WidgetActionChannel]). */
class WidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = when (intent.action) {
            WidgetActionChannel.ACTION_FAVORITE -> "favorite"
            WidgetActionChannel.ACTION_SHUFFLE -> "shuffle"
            WidgetActionChannel.ACTION_REPEAT -> "repeat"
            WidgetActionChannel.ACTION_JUMP -> "jump"
            else -> return
        }
        WidgetActionChannel.dispatch(
            context.applicationContext,
            action,
            intent.getStringExtra(WidgetActionChannel.EXTRA_TRACK_ID),
        )
    }
}
