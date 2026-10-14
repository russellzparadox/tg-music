package com.amirhosin.tg_music

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/// Backup file picker bridge (package I). Saves and opens one backup file
/// through the system picker (Storage Access Framework, no permission
/// needed). File IO runs on [io]; every reply is posted to the main thread.
class BackupChannel(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(m: BinaryMessenger) {
        MethodChannel(m, CHANNEL).setMethodCallHandler { call, result ->
            if (pending != null) {
                result.error("BUSY", "Another backup action is running", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "saveFile" -> {
                    pending = result
                    pendingBytes = call.argument<ByteArray>("bytes")
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "tg-music-backup.tgmbackup")
                    }
                    activity.startActivityForResult(intent, REQ_SAVE)
                }
                "openFile" -> {
                    pending = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                    }
                    activity.startActivityForResult(intent, REQ_OPEN)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// Returns true when the request code belonged to this channel.
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_SAVE && requestCode != REQ_OPEN) return false
        val result = pending ?: return true
        val bytes = pendingBytes
        pending = null
        pendingBytes = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        io.execute {
            try {
                val reply: Any? = if (requestCode == REQ_SAVE) {
                    activity.contentResolver.openOutputStream(uri, "wt")!!.use { it.write(bytes ?: ByteArray(0)) }
                    displayName(uri)
                } else {
                    val size = activity.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
                    if (size.size > MAX_BYTES) throw IllegalStateException("The file is too large to be a backup")
                    size
                }
                main.post { result.success(reply) }
            } catch (e: Exception) {
                main.post { result.error("BACKUP_FAILED", e.message, null) }
            }
        }
        return true
    }

    private fun displayName(uri: Uri): String {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        return uri.lastPathSegment ?: "backup"
    }

    companion object {
        const val CHANNEL = "com.amirhosin.tg_music/backup"
        const val REQ_SAVE = 7301
        const val REQ_OPEN = 7302
        const val MAX_BYTES = 64 * 1024 * 1024
    }
}
