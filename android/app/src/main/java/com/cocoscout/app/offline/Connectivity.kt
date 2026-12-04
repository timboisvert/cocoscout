package com.cocoscout.app.offline

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Whether the phone has any way onto the internet (Wi-Fi or mobile data), as
 * Android reports it. A page that fails to load while this says no gets the
 * offline screen (PageFailureScreen), which loads the page again by itself
 * the moment this says yes. It says nothing about CocoScout's own servers: a
 * page that fails while the phone is online gets a different message. Like
 * Connectivity.swift in the iOS app.
 */
object Connectivity {
    private val _online = MutableStateFlow(true)
    val online: StateFlow<Boolean> = _online.asStateFlow()

    fun start(context: Context) {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return
        // If Android won't say, the app carries on as online: a page that
        // can't load still gets the screen, with the words for that.
        runCatching {
            _online.value = manager.getNetworkCapabilities(manager.activeNetwork).reachesInternet()
            manager.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                    _online.value = capabilities.reachesInternet()
                }

                override fun onLost(network: Network) {
                    _online.value = false
                }
            })
        }
    }

    /** A network that says it reaches the internet. A sign-in page in the way (hotel Wi-Fi) still counts as online. */
    private fun NetworkCapabilities?.reachesInternet(): Boolean =
        this?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
}
