package com.example.spend_tracker

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PaymentReminders.register(this, flutterEngine.dartExecutor.binaryMessenger)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            registerConnectivity(flutterEngine)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "spend_tracker/flavor")
            .setMethodCallHandler { call, result ->
                if (call.method == "getFlavor") {
                    result.success("")
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "spend_tracker/security")
            .setMethodCallHandler { call, result ->
                if (call.method == "setSecureFlag") {
                    val secure = call.argument<Boolean>("secure") ?: false
                    if (secure) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(true)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun registerConnectivity(flutterEngine: FlutterEngine) {
        val manager = getSystemService(ConnectivityManager::class.java)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "spend_tracker/connectivity")
            .setStreamHandler(object : EventChannel.StreamHandler {
                private var callback: ConnectivityManager.NetworkCallback? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    fun report() {
                        runOnUiThread {
                            if (callback != null) {
                                val capabilities = manager.getNetworkCapabilities(manager.activeNetwork)
                                events.success(capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true)
                            }
                        }
                    }
                    val listener = object : ConnectivityManager.NetworkCallback() {
                        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) = report()
                        override fun onLost(network: Network) = report()
                    }
                    callback = listener
                    manager.registerDefaultNetworkCallback(listener)
                    report()
                }

                override fun onCancel(arguments: Any?) {
                    callback?.let(manager::unregisterNetworkCallback)
                    callback = null
                }
            })
    }
}
