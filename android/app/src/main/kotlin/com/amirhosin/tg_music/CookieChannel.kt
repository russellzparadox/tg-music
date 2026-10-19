package com.amirhosin.tg_music

import android.net.Uri
import android.webkit.CookieManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Reads the cookies of the sign-in WebView for YouTube Music.
///
/// Dart cannot see HttpOnly cookies, so the cookie string comes from the
/// native CookieManager. Only music.youtube.com is readable, and the
/// sign-in cookies are never logged. "clearCookies" removes every cookie of
/// the app's WebView (the only WebView the app has), used on sign-out.
class CookieChannel {
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCookies" -> {
                    val url = call.argument<String>("url")
                    val host = url?.let { Uri.parse(it).host }
                    if (url == null || host != "music.youtube.com") {
                        result.error("bad_url", "Only music.youtube.com cookies can be read", null)
                    } else {
                        result.success(CookieManager.getInstance().getCookie(url) ?: "")
                    }
                }
                "clearCookies" -> {
                    val manager = CookieManager.getInstance()
                    manager.removeAllCookies { _ ->
                        manager.flush()
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    companion object {
        const val CHANNEL = "com.amirhosin.tg_music/cookies"
    }
}
