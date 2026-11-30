package com.streamred.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Rational
import android.view.View
import android.view.WindowInsets

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.streamred.app/pip"
    private val ACTION_PIP_TOGGLE = "com.streamred.app.PIP_TOGGLE"
    private val ACTION_PIP_MUTE = "com.streamred.app.PIP_MUTE"
    private var channel: MethodChannel? = null
    private var autoPip = false
    private var pipWidth = 16
    private var pipHeight = 9
    private var pipControls = false
    private var pipPlaying = false
    private var pipShowMute = false
    private var pipMuted = false
    private var lastNum = 16
    private var lastDen = 9
    private var receiverRegistered = false

    private val pipReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                ACTION_PIP_TOGGLE -> channel?.invokeMethod("pipAction", "toggle")
                ACTION_PIP_MUTE -> channel?.invokeMethod("pipAction", "mute")
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerPipReceiver()
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "enterPip" -> {
                    val w = call.argument<Int>("width") ?: 16
                    val h = call.argument<Int>("height") ?: 9
                    result.success(enterPip(w, h))
                }
                "setAutoPip" -> {
                    autoPip = call.argument<Boolean>("enabled") ?: false
                    pipWidth = call.argument<Int>("width") ?: 16
                    pipHeight = call.argument<Int>("height") ?: 9
                    result.success(null)
                }
                "setPipControls" -> {
                    pipControls = call.argument<Boolean>("enabled") ?: false
                    pipPlaying = call.argument<Boolean>("playing") ?: false
                    pipShowMute = call.argument<Boolean>("showMute") ?: false
                    pipMuted = call.argument<Boolean>("muted") ?: false
                    refreshPipParams()
                    result.success(null)
                }
                "getBottomOverlap" -> result.success(bottomOverlapDp())
                else -> result.notImplemented()
            }
        }
    }

    private fun registerPipReceiver() {
        if (receiverRegistered || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val filter = IntentFilter().apply {
            addAction(ACTION_PIP_TOGGLE)
            addAction(ACTION_PIP_MUTE)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(pipReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(pipReceiver, filter)
        }
        receiverRegistered = true
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            try {
                unregisterReceiver(pipReceiver)
            } catch (e: Exception) {
            }
            receiverRegistered = false
        }
        super.onDestroy()
    }

    private fun buildPipParams(num: Int, den: Int): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder().setAspectRatio(Rational(num, den))
        if (pipControls) {
            val label = if (pipPlaying) "Pause" else "Play"
            val icon = Icon.createWithResource(
                this,
                if (pipPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
            )
            val intent = PendingIntent.getBroadcast(
                this,
                0,
                Intent(ACTION_PIP_TOGGLE).setPackage(packageName),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            val actions = mutableListOf(RemoteAction(icon, label, label, intent))
            if (pipShowMute) {
                val muteLabel = if (pipMuted) "Unmute" else "Mute"
                val muteIcon = Icon.createWithResource(
                    this,
                    if (pipMuted) android.R.drawable.ic_lock_silent_mode else android.R.drawable.ic_lock_silent_mode_off
                )
                val muteIntent = PendingIntent.getBroadcast(
                    this,
                    1,
                    Intent(ACTION_PIP_MUTE).setPackage(packageName),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
                actions.add(RemoteAction(muteIcon, muteLabel, muteLabel, muteIntent))
            }
            builder.setActions(actions)
        }
        return builder.build()
    }

    private fun refreshPipParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            setPictureInPictureParams(buildPipParams(lastNum, lastDen))
        } catch (e: Exception) {
        }
    }

    private fun bottomOverlapDp(): Double {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return 0.0
        return try {
            val decor = window.decorView
            val insets = decor.rootWindowInsets ?: return 0.0
            val nav = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                insets.getInsets(WindowInsets.Type.navigationBars()).bottom
            } else {
                @Suppress("DEPRECATION")
                insets.stableInsetBottom
            }
            val content = findViewById<View>(android.R.id.content)
            val contentLoc = IntArray(2)
            val decorLoc = IntArray(2)
            content.getLocationOnScreen(contentLoc)
            decor.getLocationOnScreen(decorLoc)
            val contentBottom = contentLoc[1] + content.height
            val decorBottom = decorLoc[1] + decor.height
            val overlap = maxOf(0, nav - (decorBottom - contentBottom))
            overlap / resources.displayMetrics.density.toDouble()
        } catch (e: Exception) {
            0.0
        }
    }

    private fun enterPip(width: Int, height: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        var num = if (width > 0) width else 16
        var den = if (height > 0) height else 9
        val ratio = num.toDouble() / den.toDouble()
        if (ratio > 2.39) {
            num = 239
            den = 100
        } else if (ratio < 0.5) {
            num = 1
            den = 2
        }
        lastNum = num
        lastDen = den
        return try {
            enterPictureInPictureMode(buildPipParams(num, den))
        } catch (e: Exception) {
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPip) enterPip(pipWidth, pipHeight)
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("pipChanged", isInPictureInPictureMode)
    }
}
