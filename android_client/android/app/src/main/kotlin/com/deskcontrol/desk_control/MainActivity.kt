package com.deskcontrol.desk_control

import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Bundle
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.provider.Settings
import android.view.Surface
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null
    private var shortcut: String? = null
    private var discovery: DeskDiscovery? = null
    private var listening = false
    private var trackpadPreviousOrientation: Int? = null
    private var trackpadPreviousBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
    private var trackpadPreviousScreenOrientation = Configuration.ORIENTATION_UNDEFINED
    private var trackpadPreviousRotation = Surface.ROTATION_0
    private var restoreTrackpadOrientation: Runnable? = null
    private var scanResult: MethodChannel.Result? = null
    private val scanner = registerForActivityResult(ScanContract()) { result ->
        val reply = scanResult
        scanResult = null
        reply?.success(result.contents)
    }
    private val connection by lazy { getSystemService(ConnectivityManager::class.java) }
    private val networkListener = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            runOnUiThread { channel?.invokeMethod("networkAvailable", null) }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        shortcut = readShortcut(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        discovery = DeskDiscovery(this)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "deskcontrol/platform")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "scanQr" -> {
                    if (scanResult != null) {
                        result.error("scan_active", null, null)
                    } else {
                        scanResult = result
                        try {
                            scanner.launch(ScanOptions()
                                .setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                                .setOrientationLocked(false)
                                .setBeepEnabled(false)
                                .setPrompt(call.arguments as? String ?: "DESK CONTROL QR"))
                        } catch (ex: RuntimeException) {
                            scanResult = null
                            result.error("camera_unavailable", null, null)
                        }
                    }
                }
                "keepAwake" -> {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
                "fullscreenTrackpad" -> {
                    setFullscreenTrackpad(call.arguments == true)
                    result.success(null)
                }
                "discover" -> discovery?.find(call.arguments as? String ?: "") { result.success(it) }
                    ?: result.success(null)
                "takeShortcut" -> {
                    result.success(shortcut)
                    shortcut = null
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun setFullscreenTrackpad(enabled: Boolean) {
        if (enabled) {
            restoreTrackpadOrientation?.let {
                window.decorView.removeCallbacks(it)
                it.run()
            }
            if (trackpadPreviousOrientation == null) {
                trackpadPreviousOrientation = requestedOrientation
                trackpadPreviousBarsBehavior = WindowCompat.getInsetsController(window, window.decorView).systemBarsBehavior
                trackpadPreviousScreenOrientation = resources.configuration.orientation
                trackpadPreviousRotation = window.decorView.display?.rotation ?: Surface.ROTATION_0
                requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            }
            hideTrackpadBars()
        } else {
            val previous = trackpadPreviousOrientation ?: return
            trackpadPreviousOrientation = null
            val rotationLocked = Settings.System.getInt(contentResolver, Settings.System.ACCELEROMETER_ROTATION, 1) == 0
            if (rotationLocked && previous == ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED &&
                trackpadPreviousScreenOrientation == Configuration.ORIENTATION_PORTRAIT &&
                resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE) {
                // Some devices keep the last app-forced rotation while auto-rotate is off.
                requestedOrientation = if (trackpadPreviousRotation == Surface.ROTATION_180)
                    ActivityInfo.SCREEN_ORIENTATION_REVERSE_PORTRAIT else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                val restore = Runnable {
                    restoreTrackpadOrientation = null
                    if (!isDestroyed) requestedOrientation = previous
                }
                restoreTrackpadOrientation = restore
                window.decorView.postDelayed(restore, 1000)
            } else {
                requestedOrientation = previous
            }
            val insets = WindowCompat.getInsetsController(window, window.decorView)
            insets.systemBarsBehavior = trackpadPreviousBarsBehavior
            insets.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    private fun hideTrackpadBars() {
        val insets = WindowCompat.getInsetsController(window, window.decorView)
        insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        insets.hide(WindowInsetsCompat.Type.systemBars())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && trackpadPreviousOrientation != null) hideTrackpadBars()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readShortcut(intent)?.let { view ->
            channel?.invokeMethod("shortcut", view)
        }
    }

    override fun onStart() {
        super.onStart()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()
        connection.registerNetworkCallback(request, networkListener)
        listening = true
    }

    override fun onStop() {
        if (listening) {
            connection.unregisterNetworkCallback(networkListener)
            listening = false
        }
        discovery?.close()
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        super.onStop()
    }

    private fun readShortcut(intent: Intent?): String? =
        when (intent?.action) {
            "com.deskcontrol.OPEN_HOME" -> "home"
            "com.deskcontrol.OPEN_REMOTE" -> "remote"
            "com.deskcontrol.OPEN_AUDIO" -> "audio"
            "com.deskcontrol.OPEN_ACTIONS" -> "actions"
            "com.deskcontrol.OPEN_WAKE" -> "wake"
            else -> null
        }
}
