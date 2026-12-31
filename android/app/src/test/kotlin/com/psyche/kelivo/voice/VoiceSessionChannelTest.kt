package com.psyche.kelivo.voice

import android.Manifest
import android.app.Activity
import android.app.Application
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class VoiceSessionChannelTest {
    private class Messenger : BinaryMessenger {
        val handlers = mutableMapOf<String, BinaryMessenger.BinaryMessageHandler>()
        val events = mutableListOf<MethodCall>()

        override fun setMessageHandler(
            channel: String,
            handler: BinaryMessenger.BinaryMessageHandler?,
        ) {
            if (handler == null) handlers.remove(channel) else handlers[channel] = handler
        }

        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

        override fun send(
            channel: String,
            message: ByteBuffer?,
            callback: BinaryMessenger.BinaryReply?,
        ) {
            message?.flip()
            if (message != null) {
                events += StandardMethodCodec.INSTANCE.decodeMethodCall(message)
            }
            val reply = StandardMethodCodec.INSTANCE.encodeSuccessEnvelope(null)
            reply.flip()
            callback?.reply(reply)
        }

        fun call(
            method: String,
            args: Any? = null,
            channel: String = VoiceSessionChannel.CHANNEL,
            reply: (Any?) -> Unit = {},
        ) {
            val data = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall(method, args))
            data.flip()
            handlers.getValue(channel).onMessage(data) { response ->
                response?.flip()
                reply(response?.let { StandardMethodCodec.INSTANCE.decodeEnvelope(it) })
            }
        }
    }

    private val app: Application get() = RuntimeEnvironment.getApplication()
    private lateinit var activity: Activity
    private lateinit var messenger: Messenger

    @Before
    fun setUp() {
        messenger = Messenger()
        activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        VoiceSessionChannel.attach(activity, messenger)
    }

    @After
    fun tearDown() {
        // Clear the pending-request latch so static state never leaks.
        VoiceSessionChannel.permissionResult(
            VoiceSessionChannel.NOTIFICATION_PERMISSION_REQUEST,
        )
    }

    @Test
    fun deniedPostNotificationsRequestsOnceAndRoutesTheResult() {
        assertTrue(VoiceSessionChannel.requestNotificationPermission())

        val request = shadowOf(activity).lastRequestedPermission
        assertNotNull(request)
        assertEquals(
            VoiceSessionChannel.NOTIFICATION_PERMISSION_REQUEST,
            request.requestCode,
        )
        assertArrayEquals(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            request.requestedPermissions,
        )

        // Deduplicated while the system dialog is still pending.
        assertFalse(VoiceSessionChannel.requestNotificationPermission())

        // Unrelated request codes do not clear the latch.
        assertFalse(VoiceSessionChannel.permissionResult(4301))
        assertFalse(VoiceSessionChannel.requestNotificationPermission())

        // The matching result clears the latch, allowing a later request.
        assertTrue(
            VoiceSessionChannel.permissionResult(
                VoiceSessionChannel.NOTIFICATION_PERMISSION_REQUEST,
            ),
        )
        assertTrue(VoiceSessionChannel.requestNotificationPermission())
    }

    @Test
    fun alreadyGrantedPostNotificationsIsANoOp() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

        assertFalse(VoiceSessionChannel.requestNotificationPermission())
        assertNull(shadowOf(activity).lastRequestedPermission)
    }

    @Test
    @Config(sdk = [31])
    fun preAndroid13DoesNotRequestPostNotifications() {
        assertFalse(VoiceSessionChannel.requestNotificationPermission())
        assertNull(shadowOf(activity).lastRequestedPermission)
    }

    @Test
    fun channelMethodRequestsPermissionAndStartsTheService() {
        var reply: Any? = null
        messenger.call(
            method = "requestNotificationPermission",
            args = emptyMap<String, Any?>(),
        ) { reply = it }
        assertEquals(true, reply)
        assertNotNull(shadowOf(activity).lastRequestedPermission)

        // Clear the latch so the start flow is exercised on its own.
        assertTrue(
            VoiceSessionChannel.permissionResult(
                VoiceSessionChannel.NOTIFICATION_PERMISSION_REQUEST,
            ),
        )

        var startReply: Any? = null
        messenger.call(
            method = "start",
            args = mapOf(
                "stateLabel" to "Listening",
                "detail" to "",
                "muted" to false,
                "speakerMuted" to false,
                "elapsedMs" to 0L,
            ),
        ) { startReply = it }
        assertEquals(true, startReply)
        val request = shadowOf(activity).lastRequestedPermission
        assertNotNull(request)
        assertEquals(
            VoiceSessionChannel.NOTIFICATION_PERMISSION_REQUEST,
            request.requestCode,
        )
        assertEquals(
            VoiceForegroundService::class.java.name,
            shadowOf(app).nextStartedService?.component?.className,
        )
    }
}
