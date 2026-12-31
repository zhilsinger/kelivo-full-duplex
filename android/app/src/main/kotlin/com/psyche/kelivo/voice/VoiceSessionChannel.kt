package com.psyche.kelivo.voice

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Platform-channel bridge between the Dart VoiceSessionController
 * (`com.psyche.kelivo/voice_session`) and the Android call foreground service.
 *
 * Dart -> native: `start`, `update`, `stop`, `requestNotificationPermission`.
 * Native -> Dart: `onNativeAction` with an allowlisted action id
 * ("hangup" | "mute" | "speaker"). No user data crosses in this direction.
 *
 * On Android 13+ the call notification requires the POST_NOTIFICATIONS runtime
 * permission. Both an explicit Dart request and the FGS `start` flow ask for it
 * (deduplicated while the system dialog is pending) so the call notification
 * is not silently blocked; the call itself still starts if permission is
 * denied.
 */
object VoiceSessionChannel {
    const val CHANNEL = "com.psyche.kelivo/voice_session"
    const val NOTIFICATION_PERMISSION_REQUEST = 4302
    private const val POST_NOTIFICATIONS = Manifest.permission.POST_NOTIFICATIONS

    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var activityRef: WeakReference<Activity>? = null
    @Volatile private var notificationRequestPending = false

    fun attach(context: Context, messenger: BinaryMessenger) {
        appContext = context.applicationContext
        activityRef = WeakReference(context as? Activity)
        notificationRequestPending = false
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            val ctx = appContext
            if (ctx == null) {
                result.error("no_context", "Android context is not attached", null)
                return@setMethodCallHandler
            }
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
            when (call.method) {
                "start" -> {
                    try {
                        // The call screen is visible here; ask for the
                        // notification permission alongside the FGS start so
                        // the CallStyle notification can actually be shown.
                        requestNotificationPermission()
                        val intent = Intent(ctx, VoiceForegroundService::class.java).apply {
                            action = VoiceForegroundService.ACTION_START
                            putExtras(VoiceForegroundService.extrasFrom(args))
                        }
                        ctx.startForegroundService(intent)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("start_failed", error.message, null)
                    }
                }
                "update" -> {
                    try {
                        val intent = Intent(ctx, VoiceForegroundService::class.java).apply {
                            action = VoiceForegroundService.ACTION_UPDATE
                            putExtras(VoiceForegroundService.extrasFrom(args))
                        }
                        ctx.startService(intent)
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("update_failed", error.message, null)
                    }
                }
                "stop" -> {
                    try {
                        val intent = Intent(ctx, VoiceForegroundService::class.java).apply {
                            action = VoiceForegroundService.ACTION_STOP
                        }
                        ctx.startService(intent)
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("stop_failed", error.message, null)
                    }
                }
                "requestNotificationPermission" -> {
                    result.success(requestNotificationPermission())
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Requests POST_NOTIFICATIONS when running on Android 13+ with the
     * permission not yet granted and a foreground Activity attached. Returns
     * true when a new system permission request was launched.
     */
    @JvmStatic
    fun requestNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        val activity = activityRef?.get() ?: return false
        if (ContextCompat.checkSelfPermission(activity, POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED) {
            return false
        }
        if (notificationRequestPending) return false
        notificationRequestPending = true
        return try {
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST,
            )
            true
        } catch (error: Exception) {
            notificationRequestPending = false
            false
        }
    }

    /** Routes a POST_NOTIFICATIONS result back to this channel; true if consumed. */
    @JvmStatic
    fun permissionResult(requestCode: Int): Boolean {
        if (requestCode != NOTIFICATION_PERMISSION_REQUEST) return false
        notificationRequestPending = false
        return true
    }

    fun invokeAction(action: String) {
        if (action != "hangup" && action != "mute" && action != "speaker") return
        Handler(Looper.getMainLooper()).post {
            channel?.invokeMethod("onNativeAction", action)
        }
    }
}
