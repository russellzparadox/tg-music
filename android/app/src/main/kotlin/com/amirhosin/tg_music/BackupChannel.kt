package com.amirhosin.tg_music

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Backup file picker bridge (package I). Skeleton: every call is not
/// implemented yet and no activity result is consumed.
class BackupChannel(private val activity: Activity) {
    fun register(m: BinaryMessenger) {
        MethodChannel(m, "com.amirhosin.tg_music/backup").setMethodCallHandler { _, result ->
            result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean = false
}
