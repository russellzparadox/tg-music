package com.amirhosin.tg_music

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap

/// Whether the phone has an internet connection, independent of TDLib.
///
/// A method channel answers "isOnline" with the current value, and an event
/// channel streams a bool each time it changes. Only the phone's connectivity
/// is read: nothing is sent anywhere.
class NetworkChannel(private val ctx: Context) {
    private val main = Handler(Looper.getMainLooper())

    /// Networks that currently reach the internet.
    private val online = ConcurrentHashMap.newKeySet<Network>()
    private var sink: EventChannel.EventSink? = null
    private var started = false

    private val cm: ConnectivityManager?
        get() = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            update(network, true)
        }

        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
            update(network, caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET))
        }

        override fun onLost(network: Network) {
            update(network, false)
        }
    }

    fun register(m: BinaryMessenger) {
        MethodChannel(m, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isOnline" -> result.success(isOnline())
                else -> result.notImplemented()
            }
        }
        EventChannel(m, EVENT_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events
                ensureStarted()
                events.success(isOnline())
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
    }

    private fun isOnline(): Boolean = try {
        if (!started) ensureStarted()
        online.isNotEmpty() || activeHasInternet()
    } catch (e: Exception) {
        // Without the system service the phone is assumed online: the
        // TDLib state still reports a real loss of network.
        true
    }

    private fun activeHasInternet(): Boolean {
        val manager = cm ?: return false
        val net = manager.activeNetwork ?: return false
        val caps = manager.getNetworkCapabilities(net) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    private fun ensureStarted() {
        if (started) return
        val manager = cm ?: return
        try {
            val request = NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build()
            manager.registerNetworkCallback(request, callback)
            started = true
        } catch (e: SecurityException) {
            // No ACCESS_NETWORK_STATE: the active network is read instead.
        } catch (e: RuntimeException) {
            // The system refused the callback: the active network is read instead.
        }
    }

    private fun update(network: Network, hasInternet: Boolean) {
        val before = isOnline()
        if (hasInternet) online.add(network) else online.remove(network)
        val now = isOnline()
        if (now != before) main.post { sink?.success(now) }
    }

    companion object {
        const val METHOD_CHANNEL = "com.amirhosin.tg_music/network"
        const val EVENT_CHANNEL = "com.amirhosin.tg_music/network/events"
    }
}
