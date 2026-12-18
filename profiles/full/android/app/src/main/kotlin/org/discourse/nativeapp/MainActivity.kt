package org.discourse.nativeapp

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val pushNotifications = AndroidPushNotifications(this)
    private val linkOpens = AndroidLinkOpens()
    private val shares by lazy { AndroidShares(applicationContext) }
    private val keyboardTransitions = AndroidKeyboardTransitions()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pushNotifications.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Flutter shows keyboard focus on individual controls.
            findViewById<View>(FLUTTER_VIEW_ID).setDefaultFocusHighlightEnabled(false)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pushNotifications.attach(flutterEngine.dartExecutor.binaryMessenger)
        linkOpens.attach(flutterEngine.dartExecutor.binaryMessenger)
        shares.attach(flutterEngine.dartExecutor.binaryMessenger)
        keyboardTransitions.attach(flutterEngine.dartExecutor.binaryMessenger, window.decorView)
        linkOpens.didOpen(intent)
        shares.didReceive(intent)
        val credentials = CredentialStorage(applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "org.discourse.native/credentials",
        ).setMethodCallHandler { call, result ->
            try {
                val key = requireNotNull(call.argument<String>("key"))
                when (call.method) {
                    "read" -> result.success(credentials.read(key))
                    "write" -> {
                        credentials.write(key, requireNotNull(call.argument<String>("value")))
                        result.success(null)
                    }
                    "delete" -> {
                        credentials.delete(key)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                // Never include credentials or ciphertext in a platform error.
                result.error("credential_storage", "Credential storage failed", null)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        linkOpens.didOpen(intent)
        pushNotifications.didOpen(intent)
        shares.didReceive(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        pushNotifications.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        keyboardTransitions.detach()
        linkOpens.detach()
        shares.detach()
        pushNotifications.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
