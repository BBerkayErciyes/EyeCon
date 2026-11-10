package com.example.mobile_app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.util.concurrent.Executors

/**
 * Product lookup HTTP over the MOBILE DATA network while the process is bound to
 * the glasses' SoftAP (`bindProcessToNetwork` in [NetworkJoiner]; that network has
 * no internet, so `dart:io` would get "no network").
 *
 * `get`: `requestNetwork(TRANSPORT_CELLULAR + NET_CAPABILITY_INTERNET)`, then a
 * plain `HttpURLConnection` opened from THAT [Network] (`network.openConnection`),
 * which ignores the process binding. The glasses traffic is untouched.
 *
 * The network request is always released: on success, error, timeout, `cancel`
 * or a newer `get` (the callback is unregistered in [Request.finish], which runs
 * exactly once per request). Nothing is logged: the URL carries the barcode.
 *
 * Error codes: `no_network` (no mobile data / host unreachable), `timeout`, `other`.
 * Not verified on a phone with a SIM (the test phone has none).
 */
class ProductHttp(context: Context) {
    private val app = context.applicationContext
    private val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newCachedThreadPool()

    /** Only touched on the main thread. */
    private var current: Request? = null

    /** Last time the default network changed (epoch ms), for the developer screen. */
    @Volatile
    private var lastChangeMs: Long? = null

    init {
        try {
            connectivity.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    lastChangeMs = System.currentTimeMillis()
                }

                override fun onLost(network: Network) {
                    lastChangeMs = System.currentTimeMillis()
                }
            })
        } catch (e: Exception) {
            // Status is a developer aid only.
        }
    }

    private inner class Request(val result: MethodChannel.Result) {
        var callback: ConnectivityManager.NetworkCallback? = null
        var timeout: Runnable? = null
        var done = false

        /** A mobile data network was handed out (so a later deadline is a real timeout). */
        var available = false

        /** Answers once and releases the mobile data request. Main thread. */
        fun finish(success: Map<String, Any?>?, code: String?) {
            if (done) return
            done = true

            timeout?.let { main.removeCallbacks(it) }
            callback?.let {
                try {
                    connectivity.unregisterNetworkCallback(it)
                } catch (e: Exception) {
                    // Already released.
                }
            }
            callback = null
            if (current === this) current = null

            if (success != null) result.success(success) else result.error(code ?: "other", code, null)
        }
    }

    fun get(url: String?, headers: Map<String, String>, timeoutMs: Int, result: MethodChannel.Result) {
        val target = try {
            if (url == null) null else URL(url)
        } catch (e: Exception) {
            null
        }

        if (target == null || target.protocol != "https") {
            result.error("other", "invalid_request", null)
            return
        }

        // No mobile data network at all (no SIM, data off): answer at once.
        if (!mobileAvailable()) {
            result.error("no_network", "no_mobile_data", null)
            return
        }

        // A newer query replaces an unfinished one.
        current?.finish(null, "other")

        val request = Request(result)

        current = request

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post { request.available = true }
                io.execute {
                    val outcome = fetch(network, target, headers, timeoutMs)

                    main.post { request.finish(outcome.first, outcome.second) }
                }
            }

            override fun onUnavailable() {
                main.post { request.finish(null, "no_network") }
            }
        }

        request.callback = callback
        request.timeout = Runnable {
            request.finish(null, if (request.available) "timeout" else "no_network")
        }
        main.postDelayed(request.timeout!!, timeoutMs.toLong())

        try {
            val networkRequest = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build()

            connectivity.requestNetwork(networkRequest, callback, timeoutMs)
        } catch (e: SecurityException) {
            request.finish(null, "other")
        } catch (e: Exception) {
            request.finish(null, "no_network")
        }
    }

    /** Releases an in-flight request (Dart side timed out or gave up). */
    fun cancel() {
        current?.finish(null, "other")
    }

    private fun fetch(
        network: Network,
        url: URL,
        headers: Map<String, String>,
        timeoutMs: Int,
    ): Pair<Map<String, Any?>?, String?> {
        var connection: HttpURLConnection? = null

        return try {
            connection = network.openConnection(url) as HttpURLConnection
            connection.requestMethod = "GET"
            connection.connectTimeout = timeoutMs
            connection.readTimeout = timeoutMs
            headers.forEach { (k, v) -> connection.setRequestProperty(k, v) }

            val status = connection.responseCode
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            val body = stream?.use { readLimited(it) } ?: ""

            Pair(mapOf("status" to status, "body" to body, "network" to "mobil"), null)
        } catch (e: SocketTimeoutException) {
            Pair(null, "timeout")
        } catch (e: java.io.IOException) {
            // Unknown host, refused, no route, TLS failure: all "no network" for the user.
            Pair(null, "no_network")
        } catch (e: Exception) {
            Pair(null, "other")
        } finally {
            connection?.disconnect()
        }
    }

    private fun readLimited(stream: java.io.InputStream): String {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(8192)

        while (out.size() < MAX_BODY_BYTES) {
            val n = stream.read(buffer)

            if (n < 0) break
            out.write(buffer, 0, n)
        }

        return out.toString("UTF-8")
    }

    private fun mobileAvailable(): Boolean = connectivity.allNetworks.any {
        val caps = connectivity.getNetworkCapabilities(it)

        caps != null &&
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    /** Developer screen: no SSID, no password, no addresses. */
    fun networkStatus(): Map<String, Any?> {
        val active = connectivity.activeNetwork
        val bound = connectivity.boundNetworkForProcess

        fun type(network: Network?): String {
            val caps = network?.let { connectivity.getNetworkCapabilities(it) } ?: return "yok"

            return when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobil"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                else -> "diğer"
            }
        }

        return mapOf(
            "defaultType" to type(active),
            "mobileAvailable" to mobileAvailable(),
            "processBoundToWifi" to (bound != null && type(bound) == "wifi"),
            "lastChangeMs" to lastChangeMs,
        )
    }

    companion object {
        private const val MAX_BODY_BYTES = 1_000_000
    }
}
