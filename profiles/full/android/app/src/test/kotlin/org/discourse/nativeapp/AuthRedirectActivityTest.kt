package org.discourse.nativeapp

import android.app.ActivityManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import com.linusu.flutter_web_auth_2.CallbackActivity
import com.linusu.flutter_web_auth_2.FlutterWebAuth2Plugin
import io.flutter.plugin.common.MethodChannel
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowAppTask

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], shadows = [AuthRedirectActivityTest.RecordingTask::class])
class AuthRedirectActivityTest {
    private val app = RuntimeEnvironment.getApplication()
    private val redirect = Intent(Intent.ACTION_VIEW, Uri.parse("discourse://auth_redirect?payload=x"))
        .addCategory(Intent.CATEGORY_BROWSABLE)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        .putExtra("untrusted", true)
    private val main = task(MainActivity::class.java)
    private val browserRedirect = task(AuthRedirectActivity::class.java)

    @After
    fun clearCallback() {
        FlutterWebAuth2Plugin.callbacks.remove("discourse")
    }

    @Test
    fun browserRedirectReturnsToTheSignInTaskWithOnlyTheCallbackUri() {
        assertEquals(
            ComponentName(app, AuthRedirectActivity::class.java),
            redirect.resolveActivity(app.packageManager),
        )
        expectCallback()
        deliver(redirect)

        assertNull((shadowOf(browserRedirect) as RecordingTask).started)
        val callback = requireNotNull((shadowOf(main) as RecordingTask).started)
        assertEquals(ComponentName(app, CallbackActivity::class.java), callback.component)
        assertEquals(redirect.data, callback.data)
        assertEquals(0, callback.flags)
        assertNull(callback.extras)
    }

    @Test
    fun staleRedirectCannotReopenTheApp() {
        deliver(redirect)
        assertNull((shadowOf(main) as RecordingTask).started)
    }

    @Test
    fun explicitIntentsCannotSendOtherLinksToSignIn() {
        expectCallback()
        deliver(redirect.setData(Uri.parse("discourse://open?url=https://forum.example")))
        deliver(redirect.setAction(Intent.ACTION_SEND).setData(Uri.parse("discourse://auth_redirect")))
        assertNull((shadowOf(main) as RecordingTask).started)
    }

    private fun expectCallback() {
        FlutterWebAuth2Plugin.callbacks["discourse"] = object : MethodChannel.Result {
            override fun success(result: Any?) = fail("Only the plugin should consume the callback")
            override fun error(code: String, message: String?, details: Any?) = fail(code)
            override fun notImplemented() = fail()
        }
    }

    private fun deliver(intent: Intent) {
        shadowOf(app.getSystemService(ActivityManager::class.java))
            .setAppTasks(listOf(browserRedirect, main))
        val activity = Robolectric.buildActivity(AuthRedirectActivity::class.java, intent)
            .create().get()
        assertTrue(activity.isFinishing)
    }

    private fun task(base: Class<*>) = ShadowAppTask.newInstance().also {
        shadowOf(it).setTaskInfo(ActivityManager.RecentTaskInfo().apply {
            baseActivity = ComponentName(app, base)
        })
    }

    // The default Robolectric shadow drops which task received the intent.
    @Implements(ActivityManager.AppTask::class)
    class RecordingTask : ShadowAppTask() {
        var started: Intent? = null

        @Implementation
        override fun startActivity(context: Context, intent: Intent, options: Bundle?) {
            started = intent
        }
    }
}
