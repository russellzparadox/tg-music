package com.amirhosin.tg_music

import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.audiofx.AudioEffect
import android.net.Uri
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private lateinit var backup: BackupChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MediaExporter(applicationContext).register(flutterEngine.dartExecutor.binaryMessenger)
        registerAudioFx(flutterEngine)
        registerLinks(flutterEngine)
        WidgetActionChannel.register(flutterEngine.dartExecutor.binaryMessenger)
        TrackAnalyzer().register(flutterEngine.dartExecutor.binaryMessenger)
        backup = BackupChannel(this)
        backup.register(flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!backup.onActivityResult(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
    }

    /// Opens http(s) and tg:// links, preferring the Telegram apps.
    private fun registerLinks(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LINKS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        result.success(url != null && openUrl(url))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// Tries each Telegram app in order, then any app that handles the link.
    /// False when nothing on the phone can open it.
    private fun openUrl(url: String): Boolean {
        val uri = Uri.parse(url)
        for (pkg in TELEGRAM_PACKAGES) {
            val intent = Intent(Intent.ACTION_VIEW, uri)
                .setPackage(pkg)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (intent.resolveActivity(packageManager) == null) continue
            try {
                startActivity(intent)
                return true
            } catch (e: ActivityNotFoundException) {
                // Fall through to the next candidate.
            }
        }
        val intent = Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    /// Bridges the player's audio session to the system equalizer: opening the
    /// system panel, and announcing the session so other equalizer apps see it.
    private fun registerAudioFx(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_FX_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "showSystemPanel" -> result.success(showSystemPanel(call))
                    "openSession" -> result.success(broadcastSession(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION, call))
                    "closeSession" -> result.success(broadcastSession(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION, call))
                    else -> result.notImplemented()
                }
            }
    }

    private fun sessionIntent(action: String, call: MethodCall): Intent? {
        val sessionId = call.argument<Int>("sessionId") ?: return null
        return Intent(action).apply {
            putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sessionId)
            putExtra(AudioEffect.EXTRA_PACKAGE_NAME, packageName)
            putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)
        }
    }

    /// False when there is no session or no app on this phone handles the panel.
    private fun showSystemPanel(call: MethodCall): Boolean {
        val intent = sessionIntent(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL, call) ?: return false
        return try {
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    private fun broadcastSession(action: String, call: MethodCall): Boolean {
        val intent = sessionIntent(action, call) ?: return false
        sendBroadcast(intent)
        return true
    }

    companion object {
        private const val AUDIO_FX_CHANNEL = "com.amirhosin.tg_music/audio_fx"
        private const val LINKS_CHANNEL = "com.amirhosin.tg_music/links"
        private val TELEGRAM_PACKAGES = listOf(
            "org.telegram.messenger",
            "org.telegram.messenger.web",
            "org.thunderdog.challegram",
        )
    }
}
