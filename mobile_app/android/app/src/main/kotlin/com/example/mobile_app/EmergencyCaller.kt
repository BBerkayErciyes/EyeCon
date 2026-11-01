package com.example.mobile_app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.telecom.TelecomManager
import androidx.core.content.ContextCompat

/**
 * SOS aramasını yerel taraftan yapar; görünür bir Activity gerektirmez.
 *
 * `TelecomManager.placeCall`, `CALL_PHONE` izni varsa aramayı doğrudan
 * başlatır ve arka plan etkinlik başlatma kısıtlamalarına (Android 10+)
 * takılmaz; ön plan servisi çalışırken ekran kapalıyken de işler.
 *
 * Sonuç kodları (Dart `AndroidCallAdapter` ile aynı):
 * - "placed": arama başlatıldı
 * - "dialer": izin yok; çevirici numarayla açıldı (yalnızca uygulama görünürken
 *   güvenilir çalışır)
 * - "failed": hiçbiri olmadı
 */
object EmergencyCaller {
    const val PLACED = "placed"
    const val DIALER = "dialer"
    const val FAILED = "failed"

    fun hasCallPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.CALL_PHONE) ==
            PackageManager.PERMISSION_GRANTED

    fun call(context: Context, number: String?): String {
        if (number.isNullOrBlank()) return FAILED

        val uri = Uri.fromParts("tel", number, null)

        if (hasCallPermission(context)) {
            try {
                val telecom = context.getSystemService(Context.TELECOM_SERVICE) as TelecomManager

                telecom.placeCall(uri, Bundle())

                return PLACED
            } catch (e: SecurityException) {
                // İzin çalışma anında geri alınmış olabilir: çeviriciye düş.
            } catch (e: Exception) {
                return FAILED
            }
        }

        return dial(context, uri)
    }

    private fun dial(context: Context, uri: Uri): String {
        return try {
            context.startActivity(
                Intent(Intent.ACTION_DIAL, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            DIALER
        } catch (e: Exception) {
            FAILED
        }
    }
}
