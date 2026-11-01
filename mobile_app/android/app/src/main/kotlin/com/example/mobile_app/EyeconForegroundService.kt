package com.example.mobile_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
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

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()

        createChannel()

        val notification = buildNotification()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        // Ekran kapalıyken CPU uyumasın: bağlantı kopuş algısı ve düğme/SOS gecikmesi.
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager

        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_NOT_STICKY

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null

        super.onDestroy()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Gözlük bağlantısı",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "EyeCon çalışırken gösterilir; gözlük bağlantısı ve SOS arka planda aktif kalır."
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
            .setContentTitle("EyeCon çalışıyor")
            .setContentText("Gözlük bağlantısı ve SOS arka planda aktif.")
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

        fun start(context: Context) {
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
