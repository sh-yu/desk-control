package com.deskcontrol.desk_control

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.net.Inet4Address

@Suppress("DEPRECATION")
class DeskDiscovery(context: Context) {
    private val manager = context.getSystemService(NsdManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var stop: (() -> Unit)? = null

    fun find(prefix: String, done: (String?) -> Unit) {
        close()
        val expected = "DeskControl-" + prefix
        if (!prefix.matches(Regex("[0-9a-f]{12}"))) {
            done(null)
            return
        }
        var finished = false
        var resolving = false
        lateinit var listener: NsdManager.DiscoveryListener
        fun finish(value: String?) {
            if (finished) return
            finished = true
            stop = null
            try { manager.stopServiceDiscovery(listener) } catch (_: IllegalArgumentException) { }
            done(value)
        }
        listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) = Unit
            override fun onDiscoveryStopped(type: String) = Unit
            override fun onStopDiscoveryFailed(type: String, code: Int) = Unit
            override fun onServiceLost(info: NsdServiceInfo) = Unit
            override fun onStartDiscoveryFailed(type: String, code: Int) = main.post { finish(null) }.let { Unit }
            override fun onServiceFound(info: NsdServiceInfo) {
                main.post {
                    if (finished || resolving || !info.serviceName.equals(expected, ignoreCase = true)) return@post
                    resolving = true
                    try {
                        manager.resolveService(info, object : NsdManager.ResolveListener {
                            override fun onResolveFailed(info: NsdServiceInfo, code: Int) {
                                main.post { resolving = false }
                            }
                            override fun onServiceResolved(info: NsdServiceInfo) {
                                val hosts = if (Build.VERSION.SDK_INT >= 34) info.hostAddresses else listOfNotNull(info.host)
                                main.post { finish(hosts.filterIsInstance<Inet4Address>().firstOrNull()?.hostAddress) }
                            }
                        })
                    } catch (_: RuntimeException) { finish(null) }
                }
            }
        }
        stop = { finish(null) }
        try {
            manager.discoverServices("_deskcontrol._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
            main.postDelayed({ finish(null) }, 2600)
        } catch (_: RuntimeException) { finish(null) }
    }

    fun close() { stop?.invoke() }
}
