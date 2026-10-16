package com.amirhosin.tg_music

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileNotFoundException

/// Serves the app's cover images as content://com.amirhosin.tg_music.covers/<name>.
///
/// The media session hands artwork to other apps by URI: Android Auto, car
/// head units (CarPlay adapters) and Bluetooth cover art read it from their
/// own process, where a file:// path into this app's private storage cannot
/// be opened. Read-only, and limited to files directly inside files/covers.
class CoverProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    private fun coverFile(uri: Uri): File {
        val name = uri.lastPathSegment
        if (name.isNullOrEmpty() || name.contains('/') || name.startsWith(".")) {
            throw FileNotFoundException("no such cover")
        }
        val dir = File(context!!.filesDir, "covers").canonicalFile
        val file = File(dir, name).canonicalFile
        if (file.parentFile != dir || !file.isFile) {
            throw FileNotFoundException("no such cover")
        }
        return file
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("covers are read-only")
        return ParcelFileDescriptor.open(coverFile(uri), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String = "image/jpeg"

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0
}
