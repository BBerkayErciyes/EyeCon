package com.example.mobile_app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /** İzin istek kodu -> bekleyen Flutter sonucu. */
    private val pending = mutableMapOf<Int, MethodChannel.Result>()

    private var networkEvents: EventChannel.EventSink? = null
    private var networkJoiner: NetworkJoiner? = null

    // S1 spike (docs/softap_spike.md): not used by the app yet.
    private var softApEvents: EventChannel.EventSink? = null
    private var softApConnector: SoftApConnector? = null

    private fun softAp(): SoftApConnector =
        softApConnector ?: SoftApConnector(applicationContext) { event -> softApEvents?.success(event) }
            .also { softApConnector = it }

    /** Uygulama bağlamıyla çalışır; Activity yeniden oluşsa da ağ isteği sürer. */
    private fun joiner(): NetworkJoiner =
        networkJoiner ?: NetworkJoiner(applicationContext) { event -> networkEvents?.success(event) }
            .also { networkJoiner = it }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, EMERGENCY_CALL_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                // Arama Activity'ye değil uygulama bağlamına bağlıdır (ekran kapalıyken de çalışır).
                "call" -> result.success(EmergencyCaller.call(applicationContext, call.argument<String>("number")))
                "hasPermission" -> result.success(EmergencyCaller.hasCallPermission(this))
                "prepare" -> requestPermission(
                    Manifest.permission.CALL_PHONE,
                    CALL_PERMISSION_REQUEST,
                    result,
                )
                else -> result.notImplemented()
            }
        }

        // Gözlük ağına katılım (WifiNetworkSpecifier + bindProcessToNetwork).
        EventChannel(messenger, NETWORK_EVENTS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    networkEvents = events
                }

                override fun onCancel(arguments: Any?) {
                    networkEvents = null
                }
            },
        )

        MethodChannel(messenger, NETWORK_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "join" -> joiner().join(
                    call.argument<String>("ssid"),
                    call.argument<String>("passphrase"),
                    result,
                )
                "leave" -> {
                    joiner().leave()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, SOFTAP_EVENTS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    softApEvents = events
                }

                override fun onCancel(arguments: Any?) {
                    softApEvents = null
                }
            },
        )

        MethodChannel(messenger, SOFTAP_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "connect" -> softAp().connect(
                    call.argument<String>("ssid"),
                    call.argument<String>("passphrase"),
                    call.argument<Int>("timeoutMs"),
                    result,
                )
                "disconnect" -> {
                    softAp().disconnect()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, BACKGROUND_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    try {
                        EyeconForegroundService.start(applicationContext)
                        result.success(true)
                    } catch (e: Exception) {
                        // Ör. Android 12+ arka plandan başlatma yasağı.
                        result.success(false)
                    }
                }
                "stop" -> {
                    EyeconForegroundService.stop(applicationContext)
                    result.success(null)
                }
                "notificationStatus" -> result.success(notificationStatus())
                "batteryOptimizationStatus" -> result.success(batteryOptimizationStatus())
                "requestBatteryExemption" -> result.success(requestBatteryExemption())
                "requestNotification" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                        result.success(true)
                    } else {
                        requestPermission(
                            Manifest.permission.POST_NOTIFICATIONS,
                            NOTIFICATION_PERMISSION_REQUEST,
                            result,
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** "notRequired" (Android 12 ve altı), "granted" veya "denied". */
    private fun notificationStatus(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return "notRequired"

        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED

        return if (granted) "granted" else "denied"
    }

    /** "notRequired" (Android 5 ve altı), "exempt" veya "restricted". */
    private fun batteryOptimizationStatus(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return "notRequired"

        val power = getSystemService(Context.POWER_SERVICE) as PowerManager

        return if (power.isIgnoringBatteryOptimizations(packageName)) "exempt" else "restricted"
    }

    /**
     * Sistemin "pil kısıtlamasını kaldır" penceresini açar (kullanıcı onaylar).
     * Doğrudan istek açılamazsa genel pil iyileştirme ayarları açılır.
     */
    private fun requestBatteryExemption(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true

        return try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.parse("package:$packageName")),
            )
            true
        } catch (e: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                true
            } catch (e2: Exception) {
                false
            }
        }
    }

    /** İzin zaten varsa hemen true; yoksa sistem penceresini açar, sonuç gelince döner. */
    private fun requestPermission(permission: String, code: Int, result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }

        pending.remove(code)?.success(false)
        pending[code] = result

        ActivityCompat.requestPermissions(this, arrayOf(permission), code)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)

        pending.remove(requestCode)?.success(
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED,
        )
    }

    companion object {
        private const val EMERGENCY_CALL_CHANNEL = "eyecon/emergency_call"
        private const val BACKGROUND_CHANNEL = "eyecon/background"
        private const val NETWORK_CHANNEL = "eyecon/network"
        private const val NETWORK_EVENTS_CHANNEL = "eyecon/network_events"
        private const val SOFTAP_CHANNEL = "eyecon/softap"
        private const val SOFTAP_EVENTS_CHANNEL = "eyecon/softap_events"
        private const val CALL_PERMISSION_REQUEST = 4711
        private const val NOTIFICATION_PERMISSION_REQUEST = 4712
    }
}
