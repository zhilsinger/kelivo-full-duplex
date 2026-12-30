package com.psyche.kelivo.voice

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Person
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import com.psyche.kelivo.MainActivity
import com.psyche.kelivo.R

/**
 * Ongoing-call foreground service for full-duplex voice.
 *
 * Declared as `microphone|mediaPlayback`; started from the visible call screen
 * by the Dart VoiceSessionController. The native AEC audio engine continues to
 * own AudioRecord/AudioTrack; this service owns the call notification and
 * routes notification actions back to Dart.
 *
 * Notification controls are limited to what CallStyle supports: required
 * hang-up plus two custom actions (mute, speaker). Tapping the notification
 * returns to MainActivity (where the call screen / minimized bar lives).
 */
class VoiceForegroundService : Service() {
    companion object {
        const val CHANNEL_ID = "kelivo_voice_call"
        const val NOTIFICATION_ID = 4210
        const val ACTION_START = "com.psyche.kelivo.voice.START"
        const val ACTION_UPDATE = "com.psyche.kelivo.voice.UPDATE"
        const val ACTION_STOP = "com.psyche.kelivo.voice.STOP"
        const val ACTION_HANGUP = "com.psyche.kelivo.voice.HANGUP"
        const val ACTION_MUTE = "com.psyche.kelivo.voice.MUTE"
        const val ACTION_SPEAKER = "com.psyche.kelivo.voice.SPEAKER"

        private const val EXTRA_STATE = "stateLabel"
        private const val EXTRA_DETAIL = "detail"
        private const val EXTRA_MUTED = "muted"
        private const val EXTRA_SPEAKER_MUTED = "speakerMuted"
        private const val EXTRA_ELAPSED_MS = "elapsedMs"

        fun extrasFrom(args: Map<*, *>): Bundle = Bundle().apply {
            putString(EXTRA_STATE, args[EXTRA_STATE] as? String ?: "Listening")
            putString(EXTRA_DETAIL, args[EXTRA_DETAIL] as? String ?: "")
            putBoolean(EXTRA_MUTED, args[EXTRA_MUTED] as? Boolean ?: false)
            putBoolean(EXTRA_SPEAKER_MUTED, args[EXTRA_SPEAKER_MUTED] as? Boolean ?: false)
            putLong(EXTRA_ELAPSED_MS, (args[EXTRA_ELAPSED_MS] as? Number)?.toLong() ?: 0L)
        }
    }

    private var startedAtMillis: Long = System.currentTimeMillis()
    private var stateLabel: String = "Listening"
    private var detail: String = ""
    private var muted: Boolean = false
    private var speakerMuted: Boolean = false
    private var foregroundStarted: Boolean = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_HANGUP -> {
                VoiceSessionChannel.invokeAction("hangup")
                return START_NOT_STICKY
            }
            ACTION_MUTE -> {
                VoiceSessionChannel.invokeAction("mute")
                return START_NOT_STICKY
            }
            ACTION_SPEAKER -> {
                VoiceSessionChannel.invokeAction("speaker")
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                stopCall()
                return START_NOT_STICKY
            }
        }
        if (intent != null) {
            if (intent.hasExtra(EXTRA_STATE)) stateLabel = intent.getStringExtra(EXTRA_STATE) ?: stateLabel
            if (intent.hasExtra(EXTRA_DETAIL)) detail = intent.getStringExtra(EXTRA_DETAIL) ?: ""
            muted = intent.getBooleanExtra(EXTRA_MUTED, muted)
            speakerMuted = intent.getBooleanExtra(EXTRA_SPEAKER_MUTED, speakerMuted)
        }
        if (intent?.action == ACTION_START) {
            val elapsed = intent.getLongExtra(EXTRA_ELAPSED_MS, 0L)
            startedAtMillis = System.currentTimeMillis() - elapsed
            foregroundStarted = true
        }
        if (!foregroundStarted) {
            // Update arrived after stop or without a valid start: ignore.
            stopSelf()
            return START_NOT_STICKY
        }
        return try {
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val types = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                startForeground(NOTIFICATION_ID, notification, types)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            START_NOT_STICKY
        } catch (error: RuntimeException) {
            foregroundStarted = false
            stopSelf()
            START_NOT_STICKY
        }
    }

    private fun stopCall() {
        foregroundStarted = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Voice call",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Ongoing full-duplex voice call controls"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    private fun actionIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, VoiceForegroundService::class.java).apply {
            this.action = action
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getService(this, requestCode, intent, flags)
    }

    private fun buildNotification(): Notification {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val contentIntent = PendingIntent.getActivity(
            this,
            9001,
            Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addCategory(Intent.CATEGORY_LAUNCHER)
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            },
            flags,
        )
        val hangupIntent = actionIntent(ACTION_HANGUP, 9002)
        val muteIntent = actionIntent(ACTION_MUTE, 9003)
        val speakerIntent = actionIntent(ACTION_SPEAKER, 9004)

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        val text = if (detail.isNotBlank()) "$stateLabel · $detail" else stateLabel
        builder
            .setSmallIcon(R.drawable.ic_background_generation)
            .setContentTitle("Kelivo Full Duplex")
            .setContentText(text)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(startedAtMillis)
            .setUsesChronometer(true)
            .setCategory(Notification.CATEGORY_CALL)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(
                if (muted) android.R.drawable.ic_lock_silent_mode_off else android.R.drawable.ic_lock_silent_mode,
                if (muted) "Unmute" else "Mute",
                muteIntent,
            )
            .addAction(
                if (speakerMuted) android.R.drawable.ic_lock_silent_mode else android.R.drawable.ic_lock_silent_mode_off,
                if (speakerMuted) "Speaker on" else "Speaker off",
                speakerIntent,
            )

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val caller = Person.Builder()
                .setName("Kelivo Full Duplex")
                .setImportant(true)
                .build()
            builder.setStyle(Notification.CallStyle.forOngoingCall(caller, hangupIntent))
        } else {
            builder.addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "Hang up",
                hangupIntent,
            )
        }
        return builder.build()
    }
}
