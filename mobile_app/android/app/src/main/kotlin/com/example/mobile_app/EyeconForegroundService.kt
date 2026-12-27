package com.example.mobile_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * Gözlük bağlantısını, mod durum makinesini ve düğme/SOS işlemeyi ekran kapalıyken
 * canlı tutan ön plan servisi (`connectedDevice` türü).
 *
 * Servis yalnızca süreci "ön plan" statüsünde tutar ve CPU'nun uyumasını
 * engeller; asıl iş Dart tarafında çalışmaya devam eder. Başlat'a basıldığında
 * başlatılır, durdurulunca kapatılır. Sistem servisi öldürürse kendiliğinden
 * yeniden başlamaz: Dart tarafı olmadan çalışmasının anlamı yoktur.
 */
class EyeconForegroundService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private val handler = Handler(Looper.getMainLooper())

    // The wake lock has a timeout so a leaked lock can never drain the battery;
    // while the service is alive it is renewed before it expires.
    private val renewWakeLock = object : Runnable {
        override fun run() {
            wakeLock?.let { if (it.isHeld) it.release() }
            wakeLock?.acquire(WAKE_LOCK_TIMEOUT_MS)
            handler.postDelayed(this, WAKE_LOCK_RENEW_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()

        createChannel()

        val notification = buildNotification()

        // startForeground can throw (e.g. Android 12+ background-start ban, missing
        // FGS permission). Never crash: stop quietly; Dart sees the service stop.
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            stopSelf()
            return
        }

        // Screen off: keep the CPU awake (link-loss detection, button/SOS latency)
        // and the Wi-Fi radio out of power save (glasses SoftAP link).
        try {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager

            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
                setReferenceCounted(false)
                acquire(WAKE_LOCK_TIMEOUT_MS)
            }
            handler.postDelayed(renewWakeLock, WAKE_LOCK_RENEW_MS)

            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

            // FULL_LOW_LATENCY is the non-deprecated mode on API 29+, but the system
            // only honours it with the screen on; below 29 HIGH_PERF works screen-off.
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                @Suppress("DEPRECATION")
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }

            wifiLock = wifi.createWifiLock(mode, WAKE_LOCK_TAG).apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: Exception) {
            // Locks are best-effort; the foreground service itself still runs.
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_NOT_STICKY

    /** App swiped from recents: Dart is gone, so the service has no purpose. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        handler.removeCallbacks(renewWakeLock)

        try {
            wakeLock?.let { if (it.isHeld) it.release() }
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            // Releasing must never throw out of onDestroy.
        }

        wakeLock = null
        wifiLock = null

        super.onDestroy()
    }

    private fun text(turkish: String, english: String) = if (englishText) english else turkish

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                text("Gözlük bağlantısı", "Glasses connection"),
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = text(
                    "EyeCon çalışırken gösterilir; gözlük bağlantısı ve SOS arka planda aktif kalır.",
                    "Shown while EyeCon is running; the glasses connection and SOS stay active in the background.",
                )
                setShowBadge(false)
            },
        )
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(text("EyeCon çalışıyor", "EyeCon is running"))
            .setContentText(
                if (glassesMode) {
                    text(
                        "Gözlük bağlantısı ve SOS arka planda aktif.",
                        "The glasses connection and SOS are active in the background.",
                    )
                } else {
                    text("EyeCon arka planda çalışıyor.", "EyeCon is running in the background.")
                },
            )
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "eyecon_link"
        private const val NOTIFICATION_ID = 4801
        private const val WAKE_LOCK_TAG = "eyecon:link"
        private const val WAKE_LOCK_TIMEOUT_MS = 30L * 60 * 1000
        private const val WAKE_LOCK_RENEW_MS = 25L * 60 * 1000

        // Set by the Dart side (single source: glassesEnvironmentProvider) right
        // before the service starts; same process, START_NOT_STICKY, so no stale
        // restart. Only the notification text depends on it.
        @Volatile
        private var glassesMode = false

        @Volatile
        private var englishText = false

        fun start(context: Context, glasses: Boolean = false, english: Boolean = false) {
            glassesMode = glasses
            englishText = english
            val intent = Intent(context, EyeconForegroundService::class.java)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, EyeconForegroundService::class.java))
        }
    }
}
