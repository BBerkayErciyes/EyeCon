package com.example.mobile_app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel

/**
 * S1 spike: joins the glasses' SoftAP with [WifiNetworkSpecifier] (Android 10+, API 29) and binds
 * the process to it. Independent of [NetworkJoiner] (which is what the app uses today); nothing
 * calls this class yet. See docs/softap_spike.md.
 *
 * The SSID and the passphrase are never logged and never put in an error message.
 *
 * Error codes returned to Dart: `unsupported_api`, `permission`, `invalid`, `unavailable`.
 * Android gives no finer reason than `onUnavailable` (rejected dialog, SSID not found, wrong
 * passphrase and timeout look the same).
 */
class SoftApConnector(
    context: Context,
    private val emit: (String) -> Unit,
) {
    private val connectivity =
        context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())

    private var callback: ConnectivityManager.NetworkCallback? = null

    fun connect(ssid: String?, passphrase: String?, timeoutMs: Int?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported_api", "WifiNetworkSpecifier needs Android 10 (API 29).", null)
            return
        }

        if (ssid.isNullOrBlank() || passphrase == null ||
            passphrase.length < 8 || passphrase.length > 63
        ) {
            result.error("invalid", "SSID and a WPA2 passphrase (8..63 characters) are required.", null)
            return
        }

        disconnect()

        var answered = false

        fun answer(block: () -> Unit) {
            main.post {
                if (!answered) {
                    answered = true
                    block()
                }
            }
        }

        val networkCallback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                connectivity.bindProcessToNetwork(network)

                main.post {
                    if (answered) {
                        emit("connected") // Android re-joined after a loss
                    } else {
                        answered = true
                        result.success("connected")
                    }
                }
            }

            override fun onUnavailable() {
                // Timeout, rejected dialog, SSID not found or wrong passphrase.
                answer { result.error("unavailable", "The network could not be joined.", null) }
            }

            override fun onLost(network: Network) {
                connectivity.bindProcessToNetwork(null)

                main.post {
                    if (answered) {
                        emit("lost")
                    } else {
                        // Lost before the first answer: report it as a failed attempt.
                        answered = true
                        result.error("unavailable", "The network was lost while connecting.", null)
                    }
                }
            }
        }

        callback = networkCallback

        try {
            val specifier = WifiNetworkSpecifier.Builder()
                .setSsid(ssid)
                .setWpa2Passphrase(passphrase)
                .build()

            // No NET_CAPABILITY_INTERNET: the SoftAP has no uplink, so the system must not
            // treat the network as unusable.
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifier)
                .build()

            connectivity.requestNetwork(request, networkCallback, timeoutMs ?: DEFAULT_TIMEOUT_MS)
        } catch (e: SecurityException) {
            callback = null
            answer { result.error("permission", "A required network permission is missing.", null) }
        } catch (e: Exception) {
            callback = null
            answer { result.error("unavailable", "The network request failed.", null) }
        }
    }

    fun disconnect() {
        callback?.let {
            try {
                connectivity.unregisterNetworkCallback(it)
            } catch (e: Exception) {
                // Already unregistered.
            }
        }
        callback = null

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) connectivity.bindProcessToNetwork(null)
    }

    companion object {
        private const val DEFAULT_TIMEOUT_MS = 30_000
    }
}
