package com.example.mobile_app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import android.provider.Settings
import android.speech.RecognizerIntent
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /** İzin istek kodu -> bekleyen Flutter sonucu. */
    private val pending = mutableMapOf<Int, MethodChannel.Result>()

    /** Açık konuşma penceresinin bekleyen Flutter sonucu. */
    private var voiceResult: MethodChannel.Result? = null

    private var networkEvents: EventChannel.EventSink? = null
    private var networkJoiner: NetworkJoiner? = null

    /**
     * Joiner bu Activity'nin alanında tutulur (ağ isteği uygulama bağlamıyla yapılır). Activity
     * yok edilirse (varsayılan FlutterActivity'de Flutter motoru ve Dart tarafı da onunla gider)
     * [onDestroy] ağ isteğini kaldırır ve süreç bağlamasını çözer; böylece eski geri çağrı kaydı
     * ve bekleyen sonuç kalmaz. Yapılandırma değişikliğinde (çoğu `configChanges` ile zaten
     * yeniden oluşturmaz) bırakılmaz. Telefonda doğrulanmadı.
     */
    private fun joiner(): NetworkJoiner =
        networkJoiner ?: NetworkJoiner(applicationContext) { event -> networkEvents?.success(event) }
            .also { networkJoiner = it }

    private var suggestionJoiner: SuggestionJoiner? = null

    /** DENEY D (varsayılan kapalı, yalnız `EYECON_NET_EXPERIMENT=suggestion`). */
    private fun suggestions(): SuggestionJoiner =
        suggestionJoiner ?: SuggestionJoiner(applicationContext) { event -> networkEvents?.success(event) }
            .also { suggestionJoiner = it }

    private var productHttpInstance: ProductHttp? = null

    private fun productHttp(): ProductHttp =
        productHttpInstance ?: ProductHttp(applicationContext).also { productHttpInstance = it }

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
                    call.argument<Int>("timeoutMs"),
                    result,
                )
                "leave" -> {
                    joiner().leave()
                    result.success(null)
                }
                "suggestJoin" -> suggestions().join(
                    call.argument<String>("ssid"),
                    call.argument<String>("passphrase"),
                    call.argument<Int>("timeoutMs"),
                    result,
                )
                "suggestLeave" -> {
                    suggestions().leave()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, PRODUCT_HTTP_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "get" -> productHttp().get(
                    call.argument<String>("url"),
                    call.argument<Map<String, String>>("headers") ?: emptyMap(),
                    call.argument<Int>("timeoutMs") ?: 5000,
                    result,
                )
                "cancel" -> {
                    productHttp().cancel()
                    result.success(null)
                }
                "networkStatus" -> result.success(productHttp().networkStatus())
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, VOICE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "listen" -> listen(
                    call.argument<String>("language"),
                    call.argument<String>("prompt"),
                    result,
                )
                else -> result.notImplemented()
            }
        }

        // Free space for the developer dataset recorder; null when it cannot be read.
        MethodChannel(messenger, STORAGE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "freeBytes" -> result.success(
                    try {
                        call.argument<String>("path")?.let { StatFs(it).availableBytes }
                    } catch (e: Exception) {
                        null
                    },
                )
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, BACKGROUND_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    try {
                        EyeconForegroundService.start(
                            applicationContext,
                            call.argument<Boolean>("glasses") ?: false,
                            call.argument<Boolean>("english") ?: false,
                        )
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
                "permissionPermanentlyDenied" -> result.success(
                    permissionPermanentlyDenied(
                        call.argument<String>("permission"),
                        call.argument<Boolean>("assumeAsked") ?: false,
                    ),
                )
                "openAppSettings" -> result.success(openAppSettings())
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

    /**
     * Telefonun kendi konuşma penceresini açar (mikrofon izni gerekmez). Sonuç: tahmin
     * listesi; boş = kullanıcı kapattı; null = konuşma hizmeti yok ya da çalışmadı.
     */
    private fun listen(language: String?, prompt: String?, result: MethodChannel.Result) {
        voiceResult?.success(emptyList<String>())
        voiceResult = result

        try {
            startActivityForResult(
                Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(
                        RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                        RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                    )
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                    .putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
                    .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5),
                VOICE_REQUEST,
            )
        } catch (e: Exception) {
            // Ör. ActivityNotFoundException: telefonda konuşma hizmeti yok.
            voiceResult = null
            result.success(null)
        }
    }

    @Deprecated("FlutterActivity still reports results this way")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode != VOICE_REQUEST) return

        val heard: List<String>? = when (resultCode) {
            Activity.RESULT_OK ->
                data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS) ?: listOf("")
            Activity.RESULT_CANCELED -> emptyList()
            // Konuşma var ama anlaşılmadı: komut değil.
            RecognizerIntent.RESULT_NO_MATCH -> listOf("")
            else -> null
        }

        voiceResult?.success(heard)
        voiceResult = null
    }

    override fun onDestroy() {
        // Dart tarafı bu Activity'nin motoruyla gider: ağ isteği ve süreç bağlaması kalmasın.
        if (!isChangingConfigurations) {
            networkJoiner?.leave()
            networkJoiner = null
        }
        productHttpInstance?.cancel()
        networkEvents = null

        super.onDestroy()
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

    private fun manifestPermission(name: String?): String? = when (name) {
        "camera" -> Manifest.permission.CAMERA
        "callPhone" -> Manifest.permission.CALL_PHONE
        "notifications" ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Manifest.permission.POST_NOTIFICATIONS
            } else {
                null
            }
        else -> null
    }

    /**
     * İzin verilmemiş, daha önce istenmiş ve sistem artık pencere göstermiyorsa
     * ("bir daha sorma" ya da iki kez ret) true. Telefonda doğrulanmadı.
     */
    private fun permissionPermanentlyDenied(name: String?, assumeAsked: Boolean): Boolean {
        val permission = manifestPermission(name) ?: return false

        if (ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED) {
            return false
        }

        val asked = assumeAsked ||
            getSharedPreferences(PERMISSION_PREFS, Context.MODE_PRIVATE).getBoolean("asked_$permission", false)

        return asked && !ActivityCompat.shouldShowRequestPermissionRationale(this, permission)
    }

    /** Uygulamanın sistem ayarları sayfasını açar. Telefonda doğrulanmadı. */
    private fun openAppSettings(): Boolean = try {
        startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.parse("package:$packageName")),
        )
        true
    } catch (e: Exception) {
        false
    }

    /** İzin zaten varsa hemen true; yoksa sistem penceresini açar, sonuç gelince döner. */
    private fun requestPermission(permission: String, code: Int, result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }

        getSharedPreferences(PERMISSION_PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean("asked_$permission", true).apply()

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
        private const val STORAGE_CHANNEL = "eyecon/storage"
        private const val NETWORK_CHANNEL = "eyecon/network"
        private const val PRODUCT_HTTP_CHANNEL = "eyecon/product_lookup_http"
        private const val VOICE_CHANNEL = "eyecon/voice"
        private const val NETWORK_EVENTS_CHANNEL = "eyecon/network_events"
        private const val PERMISSION_PREFS = "eyecon_permissions"
        private const val CALL_PERMISSION_REQUEST = 4711
        private const val NOTIFICATION_PERMISSION_REQUEST = 4712
        private const val VOICE_REQUEST = 4713
    }
}
