package org.discourse.nativeapp

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import com.linusu.flutter_web_auth_2.CallbackActivity
import com.linusu.flutter_web_auth_2.FlutterWebAuth2Plugin

/** Returns the browser redirect to the task that started sign-in. */
class AuthRedirectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            val uri = intent.data ?: return
            if (intent.action != Intent.ACTION_VIEW ||
                uri.scheme != "discourse" || uri.host != "auth_redirect" ||
                uri.scheme !in FlutterWebAuth2Plugin.callbacks
            ) return

            // Samsung Internet opens the redirect with NEW_TASK. The plugin's
            // CLEAR_TOP can dismiss the tab only in the original app task.
            val main = ComponentName(this, MainActivity::class.java)
            val task = getSystemService(ActivityManager::class.java).appTasks.firstOrNull {
                it.taskInfo.baseActivity == main
            } ?: return
            val callback = Intent(this, CallbackActivity::class.java).setData(uri)
            task.startActivity(this, callback, null)
        } finally {
            finish()
        }
    }
}
