package com.amirhosin.tg_music

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

/// Shares share cards and clips through the Android share sheet (feature S).
///
/// Files must sit in the app's cache folder `share/`. The FileProvider
/// (authority `<package>.share`, paths in res/xml/share_paths.xml) hands the
/// receiving app a read-only grant for them. Any other path is refused, so this
/// channel cannot be used to expose the rest of the app's files.
///
/// Methods:
/// - `shareFile` (path, mime, text?, preferTelegram?) shares a file, with an optional caption.
/// - `shareText` (text, preferTelegram?) shares plain text.
///
/// Both answer true once an app was opened. With `preferTelegram`, the first
/// installed Telegram app gets the share directly; without one, the system
/// chooser opens instead.
class ShareChannel(private val ctx: Context) {

    fun register(m: BinaryMessenger) {
        MethodChannel(m, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareFile" -> shareFile(call, result)
                "shareText" -> shareText(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun shareFile(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        if (path == null) {
            result.error(BAD_ARGS, "path is required", null)
            return
        }
        val mime = call.argument<String>("mime") ?: DEFAULT_MIME
        val text = call.argument<String>("text")
        val preferTelegram = call.argument<Boolean>("preferTelegram") ?: false

        val file = File(path)
        if (!file.isFile || !isInShareDir(file)) {
            result.error(NOT_SHAREABLE, "Only files in the share folder can be shared", null)
            return
        }
        val uri = try {
            FileProvider.getUriForFile(ctx, authority(), file)
        } catch (e: IllegalArgumentException) {
            result.error(NOT_SHAREABLE, e.message, null)
            return
        }
        result.success(send(buildIntent(mime, text, uri), preferTelegram))
    }

    private fun shareText(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("text")
        if (text.isNullOrEmpty()) {
            result.error(BAD_ARGS, "text is required", null)
            return
        }
        val preferTelegram = call.argument<Boolean>("preferTelegram") ?: false
        result.success(send(buildIntent("text/plain", text, null), preferTelegram))
    }

    private fun buildIntent(mime: String, text: String?, uri: Uri?): Intent =
        Intent(Intent.ACTION_SEND).apply {
            type = mime
            if (text != null) putExtra(Intent.EXTRA_TEXT, text)
            if (uri != null) {
                putExtra(Intent.EXTRA_STREAM, uri)
                // ClipData carries the read grant to the chooser and to the target app.
                clipData = ClipData.newRawUri("", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        }

    /// Opens the share target. False when nothing on the phone could open it.
    private fun send(intent: Intent, preferTelegram: Boolean): Boolean {
        if (preferTelegram) {
            for (pkg in TELEGRAM_PACKAGES) {
                // A copy per package, so each attempt keeps the clip grant but sets its own target.
                val direct = Intent(intent).setPackage(pkg).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (direct.resolveActivity(ctx.packageManager) == null) continue
                try {
                    ctx.startActivity(direct)
                    return true
                } catch (e: ActivityNotFoundException) {
                    // Fall through to the next Telegram app, then the chooser.
                }
            }
        }
        val chooser = Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            ctx.startActivity(chooser)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    private fun shareDir(): File = File(ctx.cacheDir, SHARE_DIR)

    /// Resolves symlinks and `..` first, so a crafted path cannot escape the folder.
    private fun isInShareDir(file: File): Boolean = try {
        file.canonicalPath.startsWith(shareDir().canonicalPath + File.separator)
    } catch (e: IOException) {
        false
    }

    private fun authority(): String = "${ctx.packageName}.share"

    companion object {
        const val CHANNEL = "com.amirhosin.tg_music/share"
        private const val SHARE_DIR = "share"
        private const val DEFAULT_MIME = "application/octet-stream"
        private const val BAD_ARGS = "BAD_ARGS"
        private const val NOT_SHAREABLE = "NOT_SHAREABLE"
        private val TELEGRAM_PACKAGES = listOf(
            "org.telegram.messenger",
            "org.telegram.messenger.web",
            "org.thunderdog.challegram",
        )
    }
}
