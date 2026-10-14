package com.amirhosin.tg_music

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/// Copies a downloaded audio file into the shared Music collection (feature A).
/// Android 10+ uses MediaStore with RELATIVE_PATH; Android 9 and below writes
/// under the public Music folder and scans the file.
class MediaExporter(private val ctx: Context) {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(m: BinaryMessenger) {
        MethodChannel(m, "com.amirhosin.tg_music/media_export").setMethodCallHandler { call, result ->
            when (call.method) {
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "exportAudio" -> io.execute {
                    try {
                        val r = export(call)
                        main.post { result.success(r) }
                    } catch (e: Exception) {
                        main.post { result.error("EXPORT_FAILED", e.message, null) }
                    }
                }
                "exists" -> io.execute {
                    try {
                        val r = exists(call.argument<String>("uri")!!)
                        main.post { result.success(r) }
                    } catch (e: Exception) {
                        main.post { result.error("EXISTS_FAILED", e.message, null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** True when an exported copy is still there: a content:// row or a file path. */
    private fun exists(uri: String): Boolean {
        if (uri.startsWith("content://")) {
            ctx.contentResolver.query(
                Uri.parse(uri),
                arrayOf(MediaStore.Audio.Media._ID),
                null,
                null,
                null
            )?.use { c -> return c.count > 0 }
            return false
        }
        return File(uri).exists()
    }

    private fun export(call: MethodCall): Map<String, Any> {
        val src = File(call.argument<String>("sourcePath")!!)
        val name = call.argument<String>("displayName")!!
        val relDir = call.argument<String>("relativeDir")!!
        val mime = call.argument<String>("mimeType")!!
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val coll = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            // Same name already in MediaStore: reuse it instead of duplicating.
            ctx.contentResolver.query(
                coll,
                arrayOf(MediaStore.Audio.Media._ID),
                "${MediaStore.Audio.Media.RELATIVE_PATH}=? AND ${MediaStore.Audio.Media.DISPLAY_NAME}=?",
                arrayOf("$relDir/", name),
                null
            )?.use { c ->
                if (c.moveToFirst()) {
                    val existing = ContentUris.withAppendedId(coll, c.getLong(0))
                    return mapOf("uri" to existing.toString(), "existing" to true)
                }
            }
            val values = ContentValues().apply {
                put(MediaStore.Audio.Media.DISPLAY_NAME, name)
                put(MediaStore.Audio.Media.MIME_TYPE, mime)
                put(MediaStore.Audio.Media.RELATIVE_PATH, relDir)
                put(MediaStore.Audio.Media.IS_PENDING, 1)
                put(MediaStore.Audio.Media.TITLE, call.argument<String>("title"))
                put(MediaStore.Audio.Media.ARTIST, call.argument<String>("artist"))
                put(MediaStore.Audio.Media.ALBUM, call.argument<String>("album"))
                call.argument<Int>("year")?.let { put(MediaStore.Audio.Media.YEAR, it) }
                call.argument<Int>("trackNumber")?.let { put(MediaStore.Audio.Media.TRACK, it) }
                call.argument<Number>("durationMs")?.let { put(MediaStore.Audio.Media.DURATION, it.toLong()) }
                put(MediaStore.Audio.Media.IS_MUSIC, 1)
            }
            val uri = ctx.contentResolver.insert(coll, values) ?: error("MediaStore insert failed")
            try {
                ctx.contentResolver.openOutputStream(uri)!!.use { out ->
                    src.inputStream().use { it.copyTo(out, 256 * 1024) }
                }
                val done = ContentValues().apply { put(MediaStore.Audio.Media.IS_PENDING, 0) }
                ctx.contentResolver.update(uri, done, null, null)
            } catch (e: Exception) {
                ctx.contentResolver.delete(uri, null, null)
                throw e
            }
            return mapOf("uri" to uri.toString(), "existing" to false)
        }
        // Android 9 and below: write under public Music and scan so apps see it.
        val dest = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC),
            relDir.removePrefix("Music/") + "/" + name
        )
        dest.parentFile!!.mkdirs()
        if (!dest.exists()) {
            // Copy to a temp name first so a half-written file never sits at dest.
            val tmp = File(dest.absolutePath + ".tmp")
            try {
                src.copyTo(tmp, overwrite = true)
                if (!tmp.renameTo(dest)) error("Could not rename to ${dest.name}")
            } catch (e: Exception) {
                tmp.delete()
                throw e
            }
        }
        MediaScannerConnection.scanFile(ctx, arrayOf(dest.absolutePath), arrayOf(mime), null)
        return mapOf("uri" to dest.absolutePath, "existing" to false)
    }
}
