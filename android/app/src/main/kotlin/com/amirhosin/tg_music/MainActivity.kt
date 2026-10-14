package com.amirhosin.tg_music

import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.audiofx.AudioEffect
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MediaExporter(applicationContext).register(flutterEngine.dartExecutor.binaryMessenger)
        registerAudioFx(flutterEngine)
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
    }
}
