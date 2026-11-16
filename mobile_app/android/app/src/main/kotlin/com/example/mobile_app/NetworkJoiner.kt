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
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.MethodChannel

/**
 * Gözlüğün SoftAP ağına katılır ve süreci o ağa bağlar (seçenek A,
 * docs/architecture_plan.md §5).
 *
 * - Yalnızca Android 10+ (API 29): `WifiNetworkSpecifier` + `requestNetwork`. İnternetsiz bir ağ
 *   istenir (`NET_CAPABILITY_INTERNET` kaldırılır), böylece sistem ağı "internet yok" diye
 *   bırakmaz; ağ geldiğinde `bindProcessToNetwork` ile tüm soketler o ağdan gider (`dart:io`
 *   soketleri dahil). API 29 altında `unsupported_api` döner (minSdk 24 kalır; eski
 *   `WifiManager` yolu kaldırıldı: konum izni olmadan SSID'yi doğrulayamıyordu).
 *
 * `join` sonucu ilk "ağ hazır"da döner; sonraki kayıp/dönüşler olay kanalından
 * ("lost" / "joined") bildirilir. Tüm Flutter çağrıları ana iş parçacığındadır.
 *
 * Her `join` bir [Attempt]'tir ve `Result`'ı **tam olarak bir kez** yanıtlanır: yeni bir `join` ya da
 * `leave()` bekleyen denemeyi `cancelled` ile kapatır (Dart tarafında sonsuza kadar bekleyen
 * future kalmaz). Eski denemenin geç gelen geri çağrıları hiçbir şeye dokunmaz.
 *
 * Hata kodları: `unsupported_api`, `invalid`, `denied`, `unavailable`, `cancelled`. Android
 * reddedilen pencereyi, bulunamayan SSID'yi, yanlış parolayı ve zaman aşımını ayırt etmez
 * (hepsi `onUnavailable` → `unavailable`). Mesajlar sabittir: SSID ve parola hiçbir zaman hata
 * mesajına ya da günlüğe girmez.
 *
 * Telefonda doğrulanmadı (2026-11-08).
 */
class NetworkJoiner(
    context: Context,
    private val emit: (String) -> Unit,
) {
    private val app = context.applicationContext
    private val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())

    /** Bir `join` çağrısı: geri çağrısı ve bir kez yanıtlanacak sonucu. */
    private inner class Attempt(val result: MethodChannel.Result) {
        var callback: ConnectivityManager.NetworkCallback? = null
        var answered = false

        fun succeed() {
            if (answered) return
            answered = true
            result.success("joined")
        }

        fun fail(code: String, message: String) {
            if (answered) return
            answered = true
            result.error(code, message, null)
        }
    }

    /** Geçerli deneme; yalnızca ana iş parçacığında okunur/yazılır. */
    private var current: Attempt? = null

    fun join(ssid: String?, passphrase: String?, timeoutMs: Int?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported_api", "Gözlük ağına katılma Android 10 (API 29) gerektirir.", null)
            return
        }

        // Dart doğrulamasıyla aynı kural (wifi_credentials.dart): WPA2 parolası 8..63 karakter.
        if (ssid.isNullOrBlank() || passphrase == null || passphrase.length !in 8..63) {
            result.error("invalid", "Ağ adı ve 8-63 karakterlik parola gerekli.", null)
            return
        }

        // Önceki deneme (bekliyorsa `cancelled` ile yanıtlanır) bırakılır.
        leave()

        val attempt = Attempt(result)

        current = attempt

        val networkCallback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post {
                    if (current !== attempt) return@post

                    connectivity.bindProcessToNetwork(network)

                    if (attempt.answered) emit("joined") else attempt.succeed()
                }
            }

            override fun onUnavailable() {
                // Süre doldu, kullanıcı sistem penceresini reddetti, SSID yok ya da parola yanlış.
                main.post {
                    if (current === attempt) attempt.fail("unavailable", "Gözlük ağına katılınamadı.")
                }
            }

            override fun onLost(network: Network) {
                main.post {
                    if (current !== attempt) return@post

                    connectivity.bindProcessToNetwork(null)

                    if (attempt.answered) {
                        emit("lost")
                    } else {
                        // İlk yanıttan önce kayıp: başarısız deneme sayılır.
                        attempt.fail("unavailable", "Gözlük ağı bağlanırken kayboldu.")
                    }
                }
            }
        }

        attempt.callback = networkCallback

        try {
            requestWithSpecifier(ssid, passphrase, timeoutMs?.takeIf { it > 0 } ?: JOIN_TIMEOUT_MS, networkCallback)
        } catch (e: SecurityException) {
            attempt.callback = null
            current = null
            attempt.fail("denied", "Ağ izni verilmedi.")
        } catch (e: IllegalArgumentException) {
            // Ör. SSID 32 bayttan uzun: WifiNetworkSpecifier reddeder.
            attempt.callback = null
            current = null
            attempt.fail("invalid", "Ağ adı veya parola geçersiz.")
        } catch (e: Exception) {
            attempt.callback = null
            current = null
            attempt.fail("unavailable", "Ağ isteği başarısız.")
        }
    }

    /**
     * Ağ isteğini kaldırır ve süreç bağlamasını çözer. Bekleyen bir deneme varsa `cancelled` ile
     * yanıtlanır. Her zaman güvenlidir.
     */
    fun leave() {
        val attempt = current

        current = null

        attempt?.callback?.let {
            try {
                connectivity.unregisterNetworkCallback(it)
            } catch (e: Exception) {
                // Zaten kaldırılmış olabilir.
            }
        }
        attempt?.callback = null
        attempt?.fail("cancelled", "Ağ isteği iptal edildi.")

        connectivity.bindProcessToNetwork(null)
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun requestWithSpecifier(
        ssid: String,
        passphrase: String,
        timeoutMs: Int,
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

        connectivity.requestNetwork(request, callback, timeoutMs)
    }

    companion object {
        /** Sistem penceresinde kullanıcının onaylaması için tanınan varsayılan süre (`timeoutMs` verilmezse). */
        private const val JOIN_TIMEOUT_MS = 30_000
    }
}
