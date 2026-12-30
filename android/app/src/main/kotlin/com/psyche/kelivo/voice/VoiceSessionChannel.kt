package com.psyche.kelivo.voice

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Platform-channel bridge between the Dart VoiceSessionController
 * (`com.psyche.kelivo/voice_session`) and the Android call foreground service.
 *
 * Dart -> native: `start`, `update`, `stop`.
 * Native -> Dart: `onNativeAction` with an allowlisted action id
 * ("hangup" | "mute" | "speaker"). No user data crosses in this direction.
 */
object VoiceSessionChannel {
    const val CHANNEL = "com.psyche.kelivo/voice_session"

    private var channel: MethodChannel? = null
    private var appContext: Context? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        appContext = context.applicationContext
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
                else -> result.notImplemented()
            }
        }
    }

    fun invokeAction(action: String) {
        if (action != "hangup" && action != "mute" && action != "speaker") return
        Handler(Looper.getMainLooper()).post {
            channel?.invokeMethod("onNativeAction", action)
        }
    }
}
