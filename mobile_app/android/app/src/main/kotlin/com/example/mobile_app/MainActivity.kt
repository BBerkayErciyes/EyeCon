package com.example.mobile_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EMERGENCY_CALL_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "call" -> placeCall(call.argument<String>("number"), result)
                    "prepare" -> prepare(result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasCallPermission() =
        ContextCompat.checkSelfPermission(this, Manifest.permission.CALL_PHONE) ==
            PackageManager.PERMISSION_GRANTED

    /**
     * "placed": ACTION_CALL ile onaysız arama başlatıldı.
     * "dialer": izin yok; numara çevirici ekranında hazır (kullanıcı arama tuşuna basar).
     * "failed": hiçbiri olmadı.
     */
    private fun placeCall(number: String?, result: MethodChannel.Result) {
        if (number.isNullOrBlank()) {
            result.success("failed")
            return
        }

        val uri = Uri.fromParts("tel", number, null)

        try {
            if (hasCallPermission()) {
                startActivity(Intent(Intent.ACTION_CALL, uri))
                result.success("placed")
            } else {
                startActivity(Intent(Intent.ACTION_DIAL, uri))
                result.success("dialer")
            }
        } catch (e: Exception) {
            result.success("failed")
        }
    }

    /** Acil durum kişisi kaydedilirken çağrılır; SOS anında izin sorulmasın diye. */
    private fun prepare(result: MethodChannel.Result) {
        if (hasCallPermission()) {
            result.success(true)
            return
        }

        pendingPermission?.success(false)
        pendingPermission = result

        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.CALL_PHONE),
            CALL_PERMISSION_REQUEST,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)

        if (requestCode == CALL_PERMISSION_REQUEST) {
            val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED

            pendingPermission?.success(granted)
            pendingPermission = null
        }
    }

    companion object {
        private const val EMERGENCY_CALL_CHANNEL = "eyecon/emergency_call"
        private const val CALL_PERMISSION_REQUEST = 4711
    }
}
