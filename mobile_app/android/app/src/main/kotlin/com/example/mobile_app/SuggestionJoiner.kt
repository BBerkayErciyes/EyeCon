package com.example.mobile_app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSuggestion
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel

/**
 * DENEY D (`EYECON_NET_EXPERIMENT=suggestion`, varsayılan kapalı): gözlüğün SoftAP ağına
 * `WifiNetworkSuggestion` ile katılır; "Cihaza bağlanın [Bağlan]" sistem penceresi çıkmaz.
 *
 * **Telefonda ve kartla DENENMEDİ.** Kanıtlanacak iki soru (docs/sdd/02, "deney sonucu"):
 *  1. İnternetsiz ağda sistem bağlantıyı bırakıyor mu (doğrulama başarısız, ağ "internet yok"
 *     diye kara listeye alınır mı, otomatik katılım kapanır mı)?
 *  2. `bindProcessToNetwork` / WebSocket ile uyumlu mu? Öneri ağları kendi `Network`'ünü
 *     isteğe bağlı vermez; bu yüzden internetsiz bir Wi-Fi ağı için `registerNetworkCallback`
 *     dinlenir ve ağ geçidi 192.168.4.1 (protokol v2 sabiti) olan ağ gözlük sayılır; SSID
 *     okumak konum izni ister, onu istemeyiz.
 *
 * Bilinen riskler (tahmin, doğrulanmadı): ilk öneri için sistem bir kez onay bildirimi
 * gösterir; öneri ağı başka bir ağ varken otomatik seçilmeyebilir; `join` sonucu
 * "ağ geldi" olayından gelir, yani bağlanma süresi sistemin takdirindedir.
 *
 * Sonuç/hata kodları `NetworkJoiner` ile aynı: `unsupported_api`, `invalid`, `denied`,
 * `unavailable`, `cancelled`. SSID ve parola günlüğe/hata mesajına girmez.
 */
class SuggestionJoiner(
    context: Context,
    private val emit: (String) -> Unit,
) {
    private val app = context.applicationContext
    private val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val wifi = app.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val main = Handler(Looper.getMainLooper())

    private var suggestion: WifiNetworkSuggestion? = null
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var pending: MethodChannel.Result? = null
    private var timeout: Runnable? = null
    private var glasses: Network? = null

    fun join(ssid: String?, passphrase: String?, timeoutMs: Int?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported_api", "Gözlük ağına katılma Android 10 (API 29) gerektirir.", null)
            return
        }

        if (ssid.isNullOrBlank() || passphrase == null || passphrase.length !in 8..63) {
            result.error("invalid", "Ağ adı ve 8-63 karakterlik parola gerekli.", null)
            return
        }

        leave()

        val built = try {
            WifiNetworkSuggestion.Builder()
                .setSsid(ssid)
                .setWpa2Passphrase(passphrase)
                .setIsAppInteractionRequired(false)
                .build()
        } catch (e: IllegalArgumentException) {
            result.error("invalid", "Ağ adı veya parola geçersiz.", null)
            return
        }

        val status = try {
            wifi.addNetworkSuggestions(listOf(built))
        } catch (e: SecurityException) {
            result.error("denied", "Ağ izni verilmedi.", null)
            return
        }

        if (status != WifiManager.STATUS_NETWORK_SUGGESTIONS_SUCCESS &&
            status != WifiManager.STATUS_NETWORK_SUGGESTIONS_ERROR_ADD_DUPLICATE
        ) {
            // Ör. kullanıcı öneri iznini reddetti (ERROR_APP_DISALLOWED).
            result.error("denied", "Ağ önerisi kabul edilmedi.", null)
            return
        }

        suggestion = built
        pending = result

        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post {
                    if (!isGlassesNetwork(network)) return@post

                    glasses = network
                    connectivity.bindProcessToNetwork(network)

                    val waiting = pending

                    if (waiting != null) {
                        pending = null
                        timeout?.let { main.removeCallbacks(it) }
                        waiting.success("joined")
                    } else {
                        emit("joined")
                    }
                }
            }

            override fun onLost(network: Network) {
                main.post {
                    if (network != glasses) return@post

                    glasses = null
                    connectivity.bindProcessToNetwork(null)
                    emit("lost")
                }
            }
        }

        callback = cb

        try {
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build()

            connectivity.registerNetworkCallback(request, cb)
        } catch (e: Exception) {
            callback = null
            fail("unavailable", "Ağ dinlenemedi.")
            return
        }

        val limit = timeoutMs?.takeIf { it > 0 } ?: JOIN_TIMEOUT_MS
        val timer = Runnable { fail("unavailable", "Gözlük ağına katılınamadı.") }

        timeout = timer
        main.postDelayed(timer, limit.toLong())
    }

    fun leave() {
        timeout?.let { main.removeCallbacks(it) }
        timeout = null

        callback?.let {
            try {
                connectivity.unregisterNetworkCallback(it)
            } catch (e: Exception) {
                // Zaten kaldırılmış olabilir.
            }
        }
        callback = null

        suggestion?.let {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) wifi.removeNetworkSuggestions(listOf(it))
            } catch (e: Exception) {
                // Kaldırılamazsa önemsiz: öneri uygulama silinince de gider.
            }
        }
        suggestion = null

        glasses = null
        connectivity.bindProcessToNetwork(null)

        pending?.error("cancelled", "Ağ isteği iptal edildi.", null)
        pending = null
    }

    private fun fail(code: String, message: String) {
        val waiting = pending

        pending = null
        timeout = null

        waiting?.error(code, message, null)
    }

    /** Ağ geçidi 192.168.4.1 olan internetsiz Wi-Fi ağı gözlüktür (SSID okumadan). */
    private fun isGlassesNetwork(network: Network): Boolean {
        val properties = connectivity.getLinkProperties(network) ?: return false

        return properties.routes.any { it.gateway?.hostAddress == GLASSES_GATEWAY }
    }

    companion object {
        private const val JOIN_TIMEOUT_MS = 30_000

        /** Protokol v2 sabiti (docs/device_protocol_v2.md §1). */
        private const val GLASSES_GATEWAY = "192.168.4.1"
    }
}
