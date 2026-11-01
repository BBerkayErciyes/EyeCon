package com.example.mobile_app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel

/**
 * Gözlüğün SoftAP ağına katılır ve süreci o ağa bağlar (seçenek A,
 * docs/architecture_plan.md §5).
 *
 * - Android 10+: `WifiNetworkSpecifier` + `requestNetwork`. İnternetsiz bir ağ
 *   istenir (`NET_CAPABILITY_INTERNET` kaldırılır), böylece sistem ağı "internet
 *   yok" diye bırakmaz; ağ geldiğinde `bindProcessToNetwork` ile tüm soketler
 *   o ağdan gider (`dart:io` soketleri dahil).
 * - Android 9 ve altı: eski `WifiManager.addNetwork` yolu; yine ağa bağlanılır.
 *
 * `join` sonucu ilk "ağ hazır"da döner; sonraki kayıp/dönüşler olay kanalından
 * ("lost" / "joined") bildirilir. Tüm Flutter çağrıları ana iş parçacığındadır.
 */
class NetworkJoiner(
    context: Context,
    private val emit: (String) -> Unit,
) {
    private val app = context.applicationContext
    private val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())

    private var callback: ConnectivityManager.NetworkCallback? = null

    fun join(ssid: String?, passphrase: String?, result: MethodChannel.Result) {
        if (ssid.isNullOrBlank() || passphrase.isNullOrEmpty()) {
            result.error("invalid", "SSID ve parola gerekli.", null)
            return
        }

        leave()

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
                if (!isTargetNetwork(ssid)) return

                connectivity.bindProcessToNetwork(network)

                main.post {
                    if (answered) {
                        emit("joined")
                    } else {
                        answered = true
                        result.success("joined")
                    }
                }
            }

            override fun onUnavailable() {
                // Süre doldu ya da kullanıcı sistem penceresini reddetti.
                answer { result.error("unavailable", "Gözlük ağına katılınamadı.", null) }
            }

            override fun onLost(network: Network) {
                connectivity.bindProcessToNetwork(null)
                main.post { if (answered) emit("lost") }
            }
        }

        callback = networkCallback

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                requestWithSpecifier(ssid, passphrase, networkCallback)
            } else {
                requestLegacy(ssid, passphrase, networkCallback)
            }
        } catch (e: SecurityException) {
            callback = null
            answer { result.error("denied", "Ağ izni verilmedi.", null) }
        } catch (e: Exception) {
            callback = null
            answer { result.error("unavailable", e.message ?: "Ağ isteği başarısız.", null) }
        }
    }

    fun leave() {
        callback?.let {
            try {
                connectivity.unregisterNetworkCallback(it)
            } catch (e: Exception) {
                // Zaten kaldırılmış olabilir.
            }
        }
        callback = null

        connectivity.bindProcessToNetwork(null)
    }

    /** Eski API'de sistem herhangi bir Wi-Fi'yi verebilir; yalnızca hedef SSID kabul edilir. */
    @Suppress("DEPRECATION")
    private fun isTargetNetwork(ssid: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return true

        val wifi = app.getSystemService(Context.WIFI_SERVICE) as WifiManager

        return wifi.connectionInfo?.ssid == "\"$ssid\""
    }

    private fun requestWithSpecifier(
        ssid: String,
        passphrase: String,
        callback: ConnectivityManager.NetworkCallback,
    ) {
        val specifier = WifiNetworkSpecifier.Builder()
            .setSsid(ssid)
            .setWpa2Passphrase(passphrase)
            .build()

        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(specifier)
            .build()

        connectivity.requestNetwork(request, callback, JOIN_TIMEOUT_MS)
    }

    @Suppress("DEPRECATION")
    private fun requestLegacy(
        ssid: String,
        passphrase: String,
        callback: ConnectivityManager.NetworkCallback,
    ) {
        val wifi = app.getSystemService(Context.WIFI_SERVICE) as WifiManager

        val configuration = WifiConfiguration().apply {
            SSID = "\"$ssid\""
            preSharedKey = "\"$passphrase\""
        }

        val id = wifi.addNetwork(configuration)

        if (id == -1) throw IllegalStateException("Ağ yapılandırması eklenemedi.")

        wifi.disconnect()
        wifi.enableNetwork(id, true)
        wifi.reconnect()

        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .build()

        connectivity.requestNetwork(request, callback, JOIN_TIMEOUT_MS)
    }

    companion object {
        /** Sistem penceresinde kullanıcının onaylaması için tanınan süre. */
        private const val JOIN_TIMEOUT_MS = 30_000
    }
}
