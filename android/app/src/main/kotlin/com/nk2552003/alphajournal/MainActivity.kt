package com.nk2552003.alphajournal

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import android.view.WindowManager
import android.widget.FrameLayout
import androidx.activity.enableEdgeToEdge
import com.google.android.play.core.review.ReviewManagerFactory
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Enable backward-compatible edge-to-edge display on Android 14 and
        // earlier to match Android 15+ (SDK 35+) default behavior without
        // invoking deprecated Window.setStatusBarColor / setNavigationBarColor.
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.nk2552003.alphajournal/screen_privacy"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecure" -> {
                    val secure = call.arguments as? Boolean ?: false
                    runOnUiThread {
                        if (secure) {
                            window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window?.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.nk2552003.alphajournal/notifications"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openNotificationSettings" -> {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            }
                        } else {
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                data = Uri.fromParts("package", packageName, null)
                            }
                        }
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                "openAppInfo" -> {
                    try {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = Uri.fromParts("package", packageName, null)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
                "requestInAppReview" -> {
                    var replied = false
                    fun reply(ok: Boolean) {
                        if (!replied) {
                            replied = true
                            result.success(ok)
                        }
                    }
                    try {
                        val manager = ReviewManagerFactory.create(this)
                        manager.requestReviewFlow().addOnCompleteListener { request ->
                            if (request.isSuccessful && !isFinishing && !isDestroyed) {
                                try {
                                    manager.launchReviewFlow(this, request.result)
                                        .addOnCompleteListener { reply(true) }
                                } catch (_: Throwable) {
                                    reply(false)
                                }
                            } else {
                                reply(false)
                            }
                        }
                    } catch (_: Throwable) {
                        reply(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
    override fun provideRootLayout(context: Context): FrameLayout {
        val root = super.provideRootLayout(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            var imeAnimating = false
            var imeWasVisible = false
            fun syncSettledInsets() {
                root.postOnAnimation {
                    if (!imeAnimating && root.isAttachedToWindow) {
                        val insets = root.rootWindowInsets ?: return@postOnAnimation
                        val flutterView = root.findViewById<FlutterView>(FlutterFragment.FLUTTER_VIEW_ID)
                        // Deliver the current values directly after Flutter's deferred
                        // animation callback, which can retain a cancelled swipe's values.
                        flutterView?.onApplyWindowInsets(insets)
                        flutterView?.requestLayout()
                        root.requestLayout()
                        root.requestApplyInsets()
                    }
                }
            }
            root.viewTreeObserver.addOnGlobalLayoutListener {
                val visible = root.rootWindowInsets?.isVisible(WindowInsets.Type.ime()) ?: false
                if (imeWasVisible && !visible && !imeAnimating) syncSettledInsets()
                imeWasVisible = visible
            }
            // Flutter defers IME insets during the animation. A back swipe can
            // finish (or be cancelled) with different insets than it started with.
            // Ask for the settled values after Flutter's own onEnd has run.
            root.setWindowInsetsAnimationCallback(object : WindowInsetsAnimation.Callback(
                WindowInsetsAnimation.Callback.DISPATCH_MODE_CONTINUE_ON_SUBTREE
            ) {
                override fun onPrepare(animation: WindowInsetsAnimation) {
                    if ((animation.typeMask and WindowInsets.Type.ime()) != 0) imeAnimating = true
                }

                override fun onProgress(
                    insets: WindowInsets,
                    runningAnimations: MutableList<WindowInsetsAnimation>
                ): WindowInsets = insets

                override fun onEnd(animation: WindowInsetsAnimation) {
                    if ((animation.typeMask and WindowInsets.Type.ime()) != 0) {
                        imeAnimating = false
                        syncSettledInsets()
                    }
                }
            })
        }
        return root
    }
}
