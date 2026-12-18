package org.discourse.nativeapp

import android.content.ContextWrapper
import android.content.SharedPreferences
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.BinaryMessenger.BinaryMessageHandler
import io.flutter.plugin.common.BinaryMessenger.BinaryReply
import io.flutter.plugin.common.BinaryMessenger.TaskQueue
import io.flutter.plugin.common.BinaryMessenger.TaskQueueOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class CredentialStorageTest {
    @Test
    fun startupRegistersOneSerialBackgroundQueueWithoutOpeningPreferences() {
        var opened = false
        val context = object : ContextWrapper(RuntimeEnvironment.getApplication()) {
            override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
                opened = true
                return super.getSharedPreferences(name, mode)
            }
        }
        val messenger = RecordingMessenger()
        CredentialStorage(context).attach(messenger)

        assertFalse(opened)
        assertSame(messenger.background, messenger.registered)
        val codec = StandardMethodCodec.INSTANCE
        val read = codec.encodeMethodCall(MethodCall("read", mapOf("key" to "missing")))
        var replied = false
        read.flip()
        messenger.handler.onMessage(read) { reply ->
            requireNotNull(reply).flip()
            assertNull(codec.decodeEnvelope(reply))
            replied = true
        }
        assertTrue(replied)
        assertTrue(opened)
    }

    private class RecordingMessenger : BinaryMessenger {
        val background = object : TaskQueue {}
        var registered: TaskQueue? = null
        lateinit var handler: BinaryMessageHandler

        override fun makeBackgroundTaskQueue(options: TaskQueueOptions): TaskQueue {
            assertTrue(options.isSerial)
            return background
        }

        override fun setMessageHandler(channel: String, handler: BinaryMessageHandler?, queue: TaskQueue?) {
            assertEquals("org.discourse.native/credentials", channel)
            registered = queue
            this.handler = requireNotNull(handler)
        }

        override fun setMessageHandler(channel: String, handler: BinaryMessageHandler?) =
            fail("Credential access must not run on the platform thread")

        override fun send(channel: String, message: ByteBuffer?) = fail()
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryReply?) = fail()
    }
}
