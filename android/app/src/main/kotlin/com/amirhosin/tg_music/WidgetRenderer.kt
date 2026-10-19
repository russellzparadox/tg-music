package com.amirhosin.tg_music

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.util.SizeF
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import java.util.Locale

internal enum class WidgetKind { SMALL, MEDIUM, LARGE }

internal class UpNext(val title: String, val artist: String, val id: String)

/** What the Dart WidgetBridge wrote (see WidgetBridge.payload). */
internal class WidgetState(prefs: SharedPreferences) {
    private val all: Map<String, *> = prefs.all

    private fun str(key: String): String = all[key] as? String ?: ""
    private fun num(key: String): Long = (all[key] as? Number)?.toLong() ?: 0L
    private fun flag(key: String): Boolean = all[key] as? Boolean ?: false

    val title = str("title")
    val artist = str("artist")
    val cover = str("cover")
    val trackId = str("trackId")
    val playing = flag("playing")
    val posMs = num("pos")
    val durMs = num("dur")
    val stampMs = num("stamp")
    val fav = flag("fav")
    val shuffle = flag("shuffle")
    val repeat = num("repeat").toInt()
    val apple = str("style") != "material"
    val theme = str("theme")
    // Accent overrides from the app (ARGB; 0 keeps the widget's own colour).
    val accentLight = num("accent_light").toInt()
    val accentDark = num("accent_dark").toInt()
    val ups: List<UpNext> = (0 until minOf(num("up_n").toInt(), 3)).map { i ->
        UpNext(str("up_title_$i"), str("up_artist_$i"), str("up_id_$i"))
    }

    /** Nothing has been played yet (or the player went idle). */
    val idle get() = trackId.isEmpty()
}

/** Colours applied over the XML defaults when the look is not the plain Material You one. */
internal class Pal(
    val text: Int,
    val dim: Int,
    val accent: Int,
    val inactive: Int,
    val fill: Int,
    val tint: Int,
    val tintAlpha: Int,
    val glass: Int,
    val glassAlpha: Int,
    val glyph: Int,
    val track: Int,
    val trackAlpha: Int,
)

internal object WidgetRenderer {
    private val APPLE_ACCENT = Color.parseColor("#FC3C44")
    private val APPLE_GREY = Color.parseColor("#C9C9CE")
    private val APPLE_FALLBACK_TINT = Color.parseColor("#2C2C2E")

    private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

    /** Draws widget [id]. Never throws: falls back to the plain layout without art. */
    fun update(ctx: Context, mgr: AppWidgetManager, id: Int, prefs: SharedPreferences) {
        val st = WidgetState(prefs)
        val views = try {
            buildAll(ctx, mgr, id, st, WidgetArt.load(st.cover))
        } catch (e: Exception) {
            try {
                buildAll(ctx, mgr, id, st, null)
            } catch (e2: Exception) {
                RemoteViews(ctx.packageName, R.layout.music_widget)
            }
        }
        mgr.updateAppWidget(id, views)
    }

    private fun buildAll(
        ctx: Context,
        mgr: AppWidgetManager,
        id: Int,
        st: WidgetState,
        art: WidgetArt.Data?,
    ): RemoteViews {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Android 12+: the launcher picks the largest layout that fits the widget.
            val sized = LinkedHashMap<SizeF, RemoteViews>()
            sized[SizeF(110f, 110f)] = build(ctx, st, art, WidgetKind.SMALL)
            sized[SizeF(250f, 110f)] = build(ctx, st, art, WidgetKind.MEDIUM)
            sized[SizeF(250f, 240f)] = build(ctx, st, art, WidgetKind.LARGE)
            return RemoteViews(sized)
        }
        return build(ctx, st, art, kindFor(mgr.getAppWidgetOptions(id)))
    }

    /** Pre-Android 12: the layout for the widget's current size in dp. */
    private fun kindFor(options: Bundle?): WidgetKind {
        val w = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0) ?: 0
        val h = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0) ?: 0
        return when {
            w <= 0 -> WidgetKind.MEDIUM
            w >= 250 && h >= 240 -> WidgetKind.LARGE
            w >= 250 -> WidgetKind.MEDIUM
            else -> WidgetKind.SMALL
        }
    }

    private fun palette(ctx: Context, st: WidgetState, art: WidgetArt.Data?): Pal? {
        if (st.apple) {
            // Apple Music look: always an art-tinted dark glass, white text, red accent
            // (the phone's accent when the app uses the System accent).
            val appleAccent = if (st.accentDark != 0) st.accentDark else APPLE_ACCENT
            return Pal(
                text = Color.WHITE, dim = APPLE_GREY, accent = appleAccent, inactive = APPLE_GREY,
                fill = Color.WHITE,
                tint = art?.tint ?: APPLE_FALLBACK_TINT, tintAlpha = if (art != null) 0xA8 else 0xFF,
                glass = Color.WHITE, glassAlpha = 0x40, glyph = Color.WHITE,
                track = Color.WHITE, trackAlpha = 0x48,
            )
        }
        // Material You follows the system day/night on its own through the XML
        // colours. Only when the app's theme mode forces the other one, or the app
        // sends its own accent, are the colours of that mode applied by hand.
        val forced = when (st.theme) {
            "dark" -> true
            "light" -> false
            else -> null
        }
        val nightNow = (ctx.resources.configuration.uiMode and
            Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val dark = forced ?: nightNow
        val override = if (dark) st.accentDark else st.accentLight
        if (forced == null && override == 0) return null
        val cfg = Configuration(ctx.resources.configuration)
        cfg.uiMode = (cfg.uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or
            (if (dark) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO)
        val c = ctx.createConfigurationContext(cfg)
        val dim = c.getColor(R.color.widget_on_surface_variant)
        val accent = if (override != 0) override else c.getColor(R.color.widget_accent)
        return Pal(
            text = c.getColor(R.color.widget_on_surface), dim = dim, accent = accent, inactive = dim,
            fill = accent,
            tint = c.getColor(R.color.widget_surface), tintAlpha = 0xFF,
            glass = c.getColor(R.color.widget_container), glassAlpha = 0xFF,
            glyph = c.getColor(R.color.widget_on_container),
            track = dim, trackAlpha = 0x50,
        )
    }

    private fun build(ctx: Context, st: WidgetState, art: WidgetArt.Data?, kind: WidgetKind): RemoteViews {
        val layout = when (kind) {
            WidgetKind.SMALL -> R.layout.music_widget_small
            WidgetKind.MEDIUM -> R.layout.music_widget
            WidgetKind.LARGE -> R.layout.music_widget_large
        }
        val v = RemoteViews(ctx.packageName, layout)
        val pal = if (kind == WidgetKind.SMALL) null else palette(ctx, st, art)
        val idle = st.idle
        val big = kind != WidgetKind.SMALL

        v.setTextViewText(
            R.id.w_title,
            if (idle || st.title.isEmpty()) ctx.getString(R.string.widget_idle_title) else st.title,
        )
        if (big) {
            v.setTextViewText(
                R.id.w_artist,
                if (idle || st.artist.isEmpty()) ctx.getString(R.string.widget_idle_artist) else st.artist,
            )
        }

        // Cover.
        if (art != null) {
            v.setImageViewBitmap(R.id.w_cover, art.art)
            if (kind == WidgetKind.SMALL) v.setViewVisibility(R.id.w_cover_icon, View.GONE)
        }

        // Play / pause.
        v.setImageViewResource(R.id.w_play, if (st.playing) R.drawable.widget_pause else R.drawable.widget_play)
        v.setContentDescription(
            R.id.w_play,
            ctx.getString(if (st.playing) R.string.widget_pause else R.string.widget_play),
        )
        if (kind == WidgetKind.SMALL) {
            // Glass circle over the artwork, whatever the style.
            v.setInt(R.id.w_play_bg, "setColorFilter", Color.WHITE)
            v.setInt(R.id.w_play_bg, "setImageAlpha", 0x59)
            v.setInt(R.id.w_play, "setColorFilter", Color.WHITE)
        }

        if (big) {
            bindPlayer(ctx, v, st, art, kind, pal)
        }
        bindClicks(ctx, v, st, kind)
        return v
    }

    private fun bindPlayer(
        ctx: Context,
        v: RemoteViews,
        st: WidgetState,
        art: WidgetArt.Data?,
        kind: WidgetKind,
        pal: Pal?,
    ) {
        val large = kind == WidgetKind.LARGE

        // State icons.
        v.setImageViewResource(R.id.w_fav, if (st.fav) R.drawable.widget_heart_filled else R.drawable.widget_heart)
        v.setContentDescription(
            R.id.w_fav,
            ctx.getString(if (st.fav) R.string.widget_unfavorite else R.string.widget_favorite),
        )
        if (large) {
            v.setImageViewResource(
                R.id.w_shuffle,
                if (st.shuffle) R.drawable.widget_shuffle_on else R.drawable.widget_shuffle,
            )
            v.setImageViewResource(
                R.id.w_repeat,
                when (st.repeat) {
                    1 -> R.drawable.widget_repeat_on
                    2 -> R.drawable.widget_repeat_one_on
                    else -> R.drawable.widget_repeat
                },
            )
        }

        // Progress, worked out from the timestamp of the last write.
        val nowWall = System.currentTimeMillis()
        val dur = st.durMs
        var elapsed = st.posMs
        if (st.playing && st.stampMs > 0) elapsed += (nowWall - st.stampMs).coerceAtLeast(0L)
        elapsed = elapsed.coerceIn(0L, if (dur > 0) dur else 0L)
        val level = if (dur > 0 && !st.idle) (elapsed * 10000L / dur).toInt() else 0
        v.setInt(R.id.w_fill, "setImageLevel", level)

        if (large) {
            val live = st.playing && !st.idle && dur > 0 && elapsed < dur
            if (live) {
                // Chronometers count by themselves: no updates needed between writes.
                val clock = SystemClock.elapsedRealtime()
                v.setChronometer(R.id.w_elapsed_live, clock - elapsed, null, true)
                v.setChronometerCountDown(R.id.w_remaining_live, true)
                v.setChronometer(R.id.w_remaining_live, clock + (dur - elapsed), "-%s", true)
                v.setViewVisibility(R.id.w_elapsed, View.GONE)
                v.setViewVisibility(R.id.w_remaining, View.GONE)
                v.setViewVisibility(R.id.w_elapsed_live, View.VISIBLE)
                v.setViewVisibility(R.id.w_remaining_live, View.VISIBLE)
            } else {
                v.setTextViewText(R.id.w_elapsed, clockText(elapsed))
                v.setTextViewText(R.id.w_remaining, if (dur > 0) "-" + clockText(dur - elapsed) else "")
            }
            bindUpNext(v, st)
        }

        if (pal != null) applyPalette(v, st, art, large, pal)
    }

    private fun bindUpNext(v: RemoteViews, st: WidgetState) {
        val rows = intArrayOf(R.id.w_up_0, R.id.w_up_1, R.id.w_up_2)
        val titles = intArrayOf(R.id.w_up_title_0, R.id.w_up_title_1, R.id.w_up_title_2)
        val artists = intArrayOf(R.id.w_up_artist_0, R.id.w_up_artist_1, R.id.w_up_artist_2)
        val shown = if (st.idle) 0 else st.ups.size
        for (i in rows.indices) {
            if (i < shown) {
                v.setViewVisibility(rows[i], View.VISIBLE)
                v.setTextViewText(titles[i], st.ups[i].title)
                v.setTextViewText(artists[i], st.ups[i].artist)
            } else {
                v.setViewVisibility(rows[i], View.GONE)
            }
        }
        if (shown == 0) {
            v.setViewVisibility(R.id.w_up_label, View.GONE)
            v.setViewVisibility(R.id.w_divider, View.GONE)
        }
    }

    private fun applyPalette(v: RemoteViews, st: WidgetState, art: WidgetArt.Data?, large: Boolean, pal: Pal) {
        if (st.apple && art != null) {
            v.setImageViewBitmap(R.id.w_backdrop, art.backdrop)
            v.setViewVisibility(R.id.w_backdrop, View.VISIBLE)
        }
        v.setViewVisibility(R.id.w_tint, View.VISIBLE)
        v.setInt(R.id.w_tint, "setColorFilter", pal.tint)
        v.setInt(R.id.w_tint, "setImageAlpha", pal.tintAlpha)

        v.setTextColor(R.id.w_title, pal.text)
        v.setTextColor(R.id.w_artist, pal.dim)
        v.setInt(R.id.w_prev, "setColorFilter", pal.text)
        v.setInt(R.id.w_next, "setColorFilter", pal.text)
        v.setInt(R.id.w_play_bg, "setColorFilter", pal.glass)
        v.setInt(R.id.w_play_bg, "setImageAlpha", pal.glassAlpha)
        v.setInt(R.id.w_play, "setColorFilter", pal.glyph)
        v.setInt(R.id.w_fav, "setColorFilter", if (st.fav) pal.accent else pal.inactive)
        v.setInt(R.id.w_track, "setColorFilter", pal.track)
        v.setInt(R.id.w_track, "setImageAlpha", pal.trackAlpha)
        v.setInt(R.id.w_fill, "setColorFilter", pal.fill)

        if (large) {
            v.setInt(R.id.w_shuffle, "setColorFilter", if (st.shuffle) pal.accent else pal.inactive)
            v.setInt(R.id.w_repeat, "setColorFilter", if (st.repeat != 0) pal.accent else pal.inactive)
            v.setInt(R.id.w_divider, "setColorFilter", pal.track)
            v.setInt(R.id.w_divider, "setImageAlpha", pal.trackAlpha)
            for (idRes in intArrayOf(R.id.w_elapsed, R.id.w_remaining, R.id.w_elapsed_live, R.id.w_remaining_live, R.id.w_up_label)) {
                v.setTextColor(idRes, pal.dim)
            }
            for (idRes in intArrayOf(R.id.w_up_title_0, R.id.w_up_title_1, R.id.w_up_title_2)) {
                v.setTextColor(idRes, pal.text)
            }
            for (idRes in intArrayOf(R.id.w_up_artist_0, R.id.w_up_artist_1, R.id.w_up_artist_2)) {
                v.setTextColor(idRes, pal.dim)
            }
        }
    }

    private fun bindClicks(ctx: Context, v: RemoteViews, st: WidgetState, kind: WidgetKind) {
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
        val open = launch?.let { openApp(ctx, it) }
        if (open != null) v.setOnClickPendingIntent(android.R.id.background, open)

        // Nothing played yet: the app is not running, so media-button broadcasts
        // and action broadcasts would go nowhere. Open the app instead.
        val toApp = st.idle && open != null
        fun control(viewId: Int, pending: PendingIntent) {
            v.setOnClickPendingIntent(viewId, if (toApp) (open ?: pending) else pending)
        }

        control(R.id.w_play, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, 2))
        if (kind == WidgetKind.SMALL) return
        control(R.id.w_prev, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_PREVIOUS, 1))
        control(R.id.w_next, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_NEXT, 3))
        control(R.id.w_fav, action(ctx, WidgetActionChannel.ACTION_FAVORITE, 10, null))
        if (kind == WidgetKind.LARGE) {
            control(R.id.w_shuffle, action(ctx, WidgetActionChannel.ACTION_SHUFFLE, 11, null))
            control(R.id.w_repeat, action(ctx, WidgetActionChannel.ACTION_REPEAT, 12, null))
            val rows = intArrayOf(R.id.w_up_0, R.id.w_up_1, R.id.w_up_2)
            for (i in st.ups.indices) {
                if (i >= rows.size) break
                // A tap jumps to that song; the app looks it up by id, so a queue
                // that changed since the last draw cannot send it to the wrong one.
                v.setOnClickPendingIntent(
                    rows[i],
                    action(ctx, WidgetActionChannel.ACTION_JUMP, 20 + i, st.ups[i].id),
                )
            }
        }
    }

    private fun openApp(ctx: Context, launch: Intent): PendingIntent =
        PendingIntent.getActivity(ctx, 0, launch, FLAGS)

    private fun mediaButton(ctx: Context, key: Int, req: Int): PendingIntent {
        val i = Intent(Intent.ACTION_MEDIA_BUTTON)
            .setComponent(ComponentName(ctx, "com.ryanheise.audioservice.MediaButtonReceiver"))
            .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, key))
        return PendingIntent.getBroadcast(ctx, req, i, FLAGS)
    }

    private fun action(ctx: Context, action: String, req: Int, trackId: String?): PendingIntent {
        val i = Intent(ctx, WidgetActionReceiver::class.java).setAction(action)
        if (trackId != null) i.putExtra(WidgetActionChannel.EXTRA_TRACK_ID, trackId)
        return PendingIntent.getBroadcast(ctx, req, i, FLAGS)
    }

    /** mm:ss, or h:mm:ss from one hour; matches what a Chronometer shows. */
    private fun clockText(ms: Long): String {
        val total = (ms / 1000L).coerceAtLeast(0L)
        val h = total / 3600L
        val m = (total % 3600L) / 60L
        val s = total % 60L
        return if (h > 0) {
            String.format(Locale.US, "%d:%02d:%02d", h, m, s)
        } else {
            String.format(Locale.US, "%02d:%02d", m, s)
        }
    }
}
