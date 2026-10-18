package com.amirhosin.tg_music

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import java.io.File
import kotlin.math.max
import kotlin.math.min

/**
 * Cover art prepared for the home-screen widget: a small square bitmap, a tiny
 * pre-blurred copy used as the backdrop, and a dark tint taken from the art.
 *
 * Everything is small on purpose. RemoteViews are sent over binder, so the art
 * is capped at [ART_PX] pixels and the blurred backdrop is a few thousand
 * pixels that the ImageView scales up (which also smooths it further).
 */
internal object WidgetArt {
    class Data(val art: Bitmap, val backdrop: Bitmap, val tint: Int)

    private const val ART_PX = 256
    private const val BACKDROP_PX = 48
    private const val SAMPLE_PX = 32

    private var cachedPath: String? = null
    private var cachedSig: Long = 0
    private var cached: Data? = null

    /** The prepared art for the cover file at [path]; null when there is none or it cannot be decoded. */
    fun load(path: String): Data? {
        if (path.isEmpty()) return null
        val file = File(path)
        if (!file.isFile) return null
        val sig = file.lastModified() xor (file.length() shl 1)
        synchronized(this) {
            if (path == cachedPath && sig == cachedSig) return cached
        }
        val data = try {
            build(path)
        } catch (e: Exception) {
            null
        } catch (e: OutOfMemoryError) {
            null
        }
        synchronized(this) {
            cachedPath = path
            cachedSig = sig
            cached = data
        }
        return data
    }

    private fun build(path: String): Data? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        // Power-of-two subsampling while the result stays at least ART_PX on
        // both sides, so a huge cover never gets fully decoded.
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= ART_PX && bounds.outHeight / (sample * 2) >= ART_PX) {
            sample *= 2
        }
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val src = BitmapFactory.decodeFile(path, opts) ?: return null
        val side = min(src.width, src.height)
        if (side <= 0) return null
        val square = Bitmap.createBitmap(src, (src.width - side) / 2, (src.height - side) / 2, side, side)
        val artSize = min(side, ART_PX)
        val art = Bitmap.createScaledBitmap(square, artSize, artSize, true)
        val sample32 = Bitmap.createScaledBitmap(square, SAMPLE_PX, SAMPLE_PX, true)
        val tint = darkTint(sample32)
        val backdrop = blur(Bitmap.createScaledBitmap(square, BACKDROP_PX, BACKDROP_PX, true), 4)
        return Data(art, backdrop, tint)
    }

    /**
     * A dark, muted version of the art's most prominent colour: the hue bucket
     * with the most saturated, bright pixels wins; near-grey art falls back to
     * its average. Value is pulled into 0.16 to 0.34 so white text always reads.
     */
    private fun darkTint(b: Bitmap): Int {
        val n = b.width * b.height
        val px = IntArray(n)
        b.getPixels(px, 0, b.width, 0, 0, b.width, b.height)
        val hsv = FloatArray(3)
        val weight = FloatArray(12)
        val sr = FloatArray(12)
        val sg = FloatArray(12)
        val sb = FloatArray(12)
        var ar = 0L
        var ag = 0L
        var ab = 0L
        for (p in px) {
            val r = Color.red(p)
            val g = Color.green(p)
            val bl = Color.blue(p)
            ar += r
            ag += g
            ab += bl
            Color.RGBToHSV(r, g, bl, hsv)
            val w = hsv[1] * hsv[2]
            if (hsv[2] < 0.12f || w <= 0f) continue
            val bucket = (hsv[0] / 30f).toInt().coerceIn(0, 11)
            weight[bucket] += w
            sr[bucket] += w * r
            sg[bucket] += w * g
            sb[bucket] += w * bl
        }
        var best = 0
        for (i in 1 until 12) if (weight[i] > weight[best]) best = i
        val base = if (weight[best] >= n * 0.02f) {
            Color.rgb(
                (sr[best] / weight[best]).toInt().coerceIn(0, 255),
                (sg[best] / weight[best]).toInt().coerceIn(0, 255),
                (sb[best] / weight[best]).toInt().coerceIn(0, 255),
            )
        } else {
            Color.rgb((ar / n).toInt(), (ag / n).toInt(), (ab / n).toInt())
        }
        Color.colorToHSV(base, hsv)
        hsv[1] = min(hsv[1], 0.85f)
        hsv[2] = 0.16f + 0.18f * hsv[2]
        return Color.HSVToColor(hsv)
    }

    /** Cheap blur for a tiny bitmap: two rounds of horizontal and vertical box blur. */
    private fun blur(b: Bitmap, radius: Int): Bitmap {
        val w = b.width
        val h = b.height
        val a = IntArray(w * h)
        val c = IntArray(w * h)
        b.getPixels(a, 0, w, 0, 0, w, h)
        repeat(2) {
            boxPass(a, c, w, h, radius, horizontal = true)
            boxPass(c, a, w, h, radius, horizontal = false)
        }
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        out.setPixels(a, 0, w, 0, 0, w, h)
        return out
    }

    private fun boxPass(src: IntArray, dst: IntArray, w: Int, h: Int, r: Int, horizontal: Boolean) {
        val lines = if (horizontal) h else w
        val len = if (horizontal) w else h
        val div = 2 * r + 1
        for (line in 0 until lines) {
            fun at(i: Int): Int {
                val k = max(0, min(len - 1, i))
                return if (horizontal) line * w + k else k * w + line
            }
            var sr = 0
            var sg = 0
            var sb = 0
            for (i in -r..r) {
                val p = src[at(i)]
                sr += (p shr 16) and 0xFF
                sg += (p shr 8) and 0xFF
                sb += p and 0xFF
            }
            for (i in 0 until len) {
                dst[at(i)] = (0xFF shl 24) or ((sr / div) shl 16) or ((sg / div) shl 8) or (sb / div)
                val out = src[at(i - r)]
                val inn = src[at(i + r + 1)]
                sr += ((inn shr 16) and 0xFF) - ((out shr 16) and 0xFF)
                sg += ((inn shr 8) and 0xFF) - ((out shr 8) and 0xFF)
                sb += (inn and 0xFF) - (out and 0xFF)
            }
        }
    }
}
