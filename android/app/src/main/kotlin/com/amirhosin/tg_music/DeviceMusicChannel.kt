package com.amirhosin.tg_music

import android.content.Context
import android.content.ContentUris
import android.os.Build
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Lists the music already on the phone, through MediaStore (device music).
/// Read-only: nothing here writes, moves or deletes a file.
class DeviceMusicChannel(private val ctx: Context) {
    fun register(m: BinaryMessenger) {
        MethodChannel(m, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "scan" -> try {
                    result.success(scan())
                } catch (e: SecurityException) {
                    result.error("PERMISSION", e.message, null)
                } catch (e: Exception) {
                    result.error("SCAN_FAILED", e.message, null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// Music tracks of at least 30 seconds (IS_MUSIC set, so ringtones and
    /// notification sounds are left out).
    @Suppress("DEPRECATION")
    private fun scan(): List<Map<String, Any?>> {
        val coll = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val columns = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.MediaColumns.DATA,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.MIME_TYPE,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.DATE_ADDED,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            columns.add(MediaStore.Audio.Media.RELATIVE_PATH)
        }
        val out = ArrayList<Map<String, Any?>>()
        val cursor = ctx.contentResolver.query(
            coll,
            columns.toTypedArray(),
            "${MediaStore.Audio.Media.IS_MUSIC} != 0 AND ${MediaStore.Audio.Media.DURATION} >= ?",
            arrayOf(MIN_DURATION_MS.toString()),
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE",
        ) ?: return out
        cursor.use { c ->
            val iId = c.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val iData = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATA)
            val iTitle = c.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val iArtist = c.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val iAlbum = c.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val iDuration = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            val iSize = c.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
            val iMime = c.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)
            val iName = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
            val iAdded = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_ADDED)
            val iRelative = c.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH)
            while (c.moveToNext()) {
                val id = c.getLong(iId)
                val path = c.getString(iData)
                out.add(
                    mapOf(
                        "id" to id,
                        "uri" to ContentUris.withAppendedId(coll, id).toString(),
                        "path" to path,
                        "folder" to path?.let { File(it).parent },
                        "relativePath" to
                            (if (iRelative >= 0) c.getString(iRelative) else null),
                        "title" to c.getString(iTitle),
                        "artist" to c.getString(iArtist),
                        "album" to c.getString(iAlbum),
                        "durationMs" to c.getLong(iDuration),
                        "size" to c.getLong(iSize),
                        "mime" to c.getString(iMime),
                        "displayName" to c.getString(iName),
                        // MediaStore keeps seconds; Dart wants milliseconds.
                        "dateAddedMs" to c.getLong(iAdded) * 1000L,
                    )
                )
            }
        }
        return out
    }

    companion object {
        const val CHANNEL = "com.amirhosin.tg_music/device_music"
        private const val MIN_DURATION_MS = 30_000
    }
}
