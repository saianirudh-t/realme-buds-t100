package com.realmebuds.t100

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.IOException
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Lightweight Foreground Service that keeps the Bluetooth RFCOMM peer switch
 * link (`A1B2C3D4-E5F6-4711-8899-001122334455`) alive even when the Flutter UI
 * is minimized or swiped away — pure Bluetooth, ZERO Wi-Fi required.
 *
 * Handles `release` and `takeover` directly at the native Android level so
 * clicking Mobile on your PC works even when the mobile app isn't open!
 */
class BudsHandoffService : Service() {
    companion object {
        const val PEER_UUID_STR = "A1B2C3D4-E5F6-4711-8899-001122334455"
        private const val CHANNEL_ID = "t100_bt_handoff"
        private const val NOTIF_ID = 4201

        @Volatile
        var isPeerConnected = false
            private set

        @Volatile
        var peerName: String = "PC Peer"
            private set

        @Volatile
        private var instance: BudsHandoffService? = null

        @Volatile
        var uiEventListener: ((Map<String, Any?>) -> Unit)? = null

        fun start(context: Context) {
            val intent = Intent(context, BudsHandoffService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
            }
        }

        fun sendMessage(message: String): Boolean {
            return instance?.sendPeerLine(message) ?: false
        }

        fun triggerPeerConnect() {
            instance?.connectToPairedPeer()
        }

        fun ensureListening() {
            instance?.startServerIfNeeded()
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    // Separate executors so a blocking RFCOMM connect() never blocks sendPeerLine()!
    private val sendExecutor = Executors.newSingleThreadExecutor()
    private val connectExecutor = Executors.newSingleThreadExecutor()
    private val btManager by lazy {
        getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
    }
    private val btAdapter: BluetoothAdapter?
        get() = btManager?.adapter

    @Volatile
    private var serverSocket: BluetoothServerSocket? = null
    @Volatile
    private var peerSocket: BluetoothSocket? = null
    @Volatile
    private var peerOut: OutputStream? = null
    @Volatile
    private var stopping = false

    private var acceptThread: Thread? = null
    private var readerThread: Thread? = null
    private var statusRunnable: Runnable? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        startForegroundSafely()
        startServerIfNeeded()
        connectToPairedPeer()
        startPeriodicMaintenance()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startServerIfNeeded()
        if (!isPeerConnected) {
            connectToPairedPeer()
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        stopping = true
        statusRunnable?.let { mainHandler.removeCallbacks(it) }
        closePeer(notify = false)
        try {
            serverSocket?.close()
        } catch (_: Exception) {
        }
        serverSocket = null
        if (instance === this) instance = null
        sendExecutor.shutdownNow()
        connectExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        // Samsung One UI sends onTaskRemoved on swipe-away; keep the switch listener alive.
        start(applicationContext)
    }

    private fun hasBtPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ContextCompat.checkSelfPermission(
                this,
                android.Manifest.permission.BLUETOOTH_CONNECT
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun startForegroundSafely() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "Bluetooth Switch Service",
                NotificationManager.IMPORTANCE_MIN
            ).apply {
                description = "Keeps PC <-> Mobile Bluetooth switch ready in background."
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }
        val launchIntent = Intent(this, MainActivity::class.java)
        val pi = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notif = builder
            .setContentTitle("realme Buds T100")
            .setContentText("Bluetooth switch ready")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()
        try {
            startForeground(NOTIF_ID, notif)
        } catch (_: Exception) {
        }
    }

    private fun startPeriodicMaintenance() {
        val r = object : Runnable {
            override fun run() {
                if (stopping) return
                if (hasBtPermission() && btAdapter?.isEnabled == true) {
                    if (serverSocket == null) startServerIfNeeded()
                    if (!isPeerConnected) {
                        connectToPairedPeer()
                    } else if (uiEventListener == null) {
                        // Keep PC updated with real Bluetooth status even while UI is closed.
                        sendNativeStatus()
                    }
                }
                mainHandler.postDelayed(this, 6000)
            }
        }
        statusRunnable = r
        mainHandler.postDelayed(r, 4000)
    }

    @SuppressLint("MissingPermission")
    private fun startServerIfNeeded() {
        val adapter = btAdapter ?: return
        if (!adapter.isEnabled || !hasBtPermission() || serverSocket != null) return
        try {
            val server = adapter.listenUsingRfcommWithServiceRecord(
                "RealmeBudsT100Switch",
                UUID.fromString(PEER_UUID_STR)
            )
            serverSocket = server
            acceptThread = Thread {
                while (!stopping) {
                    try {
                        val sock = server.accept() ?: continue
                        if (peerSocket?.isConnected == true) {
                            try {
                                sock.close()
                            } catch (_: Exception) {
                            }
                            continue
                        }
                        attachPeer(sock)
                    } catch (_: IOException) {
                        serverSocket = null
                        break
                    }
                }
            }.apply {
                isDaemon = true
                start()
            }
        } catch (_: Exception) {
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectToPairedPeer() {
        if (peerSocket?.isConnected == true) return
        val adapter = btAdapter ?: return
        if (!adapter.isEnabled || !hasBtPermission()) return

        connectExecutor.execute {
            val uuid = UUID.fromString(PEER_UUID_STR)
            val candidates = adapter.bondedDevices.orEmpty().filter { dev ->
                val n = (dev.name ?: "").lowercase()
                !n.contains("t100") && !n.contains("buds") && !n.contains("tws")
            }
            for (device in candidates) {
                if (peerSocket?.isConnected == true || stopping) break
                try {
                    val sock = device.createRfcommSocketToServiceRecord(uuid)
                    sock.connect()
                    attachPeer(sock)
                    break
                } catch (_: IOException) {
                }
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun attachPeer(sock: BluetoothSocket) {
        peerSocket = sock
        peerOut = sock.outputStream
        isPeerConnected = true
        peerName = sock.remoteDevice?.name ?: "PC Peer"
        emitUi(
            mapOf(
                "type" to "peerBtConnected",
                "name" to peerName,
                "address" to (sock.remoteDevice?.address ?: "")
            )
        )
        sendNativeStatus()

        readerThread = Thread {
            val stream = sock.inputStream
            val buf = ByteArray(1024)
            val sb = StringBuilder()
            try {
                while (!stopping && sock.isConnected) {
                    val n = stream.read(buf)
                    if (n <= 0) break
                    sb.append(String(buf, 0, n, Charsets.UTF_8))
                    while (true) {
                        val nl = sb.indexOf("\n")
                        if (nl == -1) break
                        val line = sb.substring(0, nl).trim()
                        sb.delete(0, nl + 1)
                        if (line.isNotEmpty()) {
                            handleIncomingLine(line)
                        }
                    }
                }
            } catch (_: IOException) {
            } finally {
                if (peerSocket === sock) {
                    closePeer(notify = !stopping)
                }
            }
        }.apply {
            isDaemon = true
            start()
        }
    }

    private fun handleIncomingLine(line: String) {
        // ALWAYS execute `release` and `takeover` directly in native Kotlin so switching
        // works even when the Flutter UI is minimized, frozen by One UI, or swiped away!
        try {
            val json = JSONObject(line)
            val type = json.optString("type")
            if (type == "cmd") {
                val id = json.optInt("id", -1)
                val action = json.optString("action")
                when (action) {
                    "release" -> {
                        setBudsAudioNative(connect = false) { ok ->
                            replyCmd(
                                id,
                                mapOf("ok" to true, "released" to ok, "connected" to false)
                            )
                            sendNativeStatus()
                            emitUi(mapOf("type" to "nativeReleased"))
                        }
                        return
                    }
                    "takeover" -> {
                        setBudsAudioNative(connect = true) { ok ->
                            val isConn = ok || isBudsConnectedNative()
                            replyCmd(
                                id,
                                mapOf(
                                    "ok" to true,
                                    "connected" to isConn,
                                    "btEnabled" to (btAdapter?.isEnabled == true)
                                )
                            )
                            sendNativeStatus()
                            emitUi(
                                mapOf(
                                    "type" to "nativeTakenOver",
                                    "address" to (findBudsDevice()?.address ?: "")
                                )
                            )
                        }
                        return
                    }
                }
            }
        } catch (_: Exception) {
        }

        // Forward `status` and `reply` frames to Flutter UI if visible.
        emitUi(mapOf("type" to "peerBtMessage", "message" to line))
    }

    private fun replyCmd(id: Int, data: Map<String, Any?>) {
        if (id < 0) return
        val obj = JSONObject()
        obj.put("type", "reply")
        obj.put("id", id)
        data.forEach { (k, v) -> obj.put(k, v) }
        sendPeerLine(obj.toString())
    }

    @SuppressLint("MissingPermission")
    private fun findBudsDevice(): BluetoothDevice? {
        val adapter = btAdapter ?: return null
        if (!hasBtPermission()) return null
        return adapter.bondedDevices.orEmpty().firstOrNull { dev ->
            val n = (dev.name ?: "").lowercase()
            n.contains("t100") || n.contains("realme buds") || n.contains("techlife buds")
        }
    }

    @SuppressLint("MissingPermission")
    private fun isBudsConnectedNative(): Boolean {
        val dev = findBudsDevice() ?: return false
        return try {
            val m = dev.javaClass.getMethod("isConnected")
            (m.invoke(dev) as? Boolean) ?: false
        } catch (_: Exception) {
            false
        }
    }

    @SuppressLint("MissingPermission")
    private fun setBudsAudioNative(connect: Boolean, done: (Boolean) -> Unit) {
        val adapter = btAdapter
        val dev = findBudsDevice()
        if (adapter == null || !adapter.isEnabled || !hasBtPermission() || dev == null) {
            done(false)
            return
        }
        val methodName = if (connect) "connect" else "disconnect"
        var dA2dp = false
        var dHfp = false
        var anyOk = false
        var replied = false

        fun finish() {
            if (!replied && dA2dp && dHfp) {
                replied = true
                done(anyOk || (connect && isBudsConnectedNative()))
            }
        }

        adapter.getProfileProxy(this, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                try {
                    val m = proxy.javaClass.getMethod(methodName, BluetoothDevice::class.java)
                    if ((m.invoke(proxy, dev) as? Boolean) == true) anyOk = true
                } catch (_: Exception) {
                } finally {
                    adapter.closeProfileProxy(profile, proxy)
                    dA2dp = true
                    finish()
                }
            }

            override fun onServiceDisconnected(profile: Int) {
                dA2dp = true
                finish()
            }
        }, BluetoothProfile.A2DP)

        adapter.getProfileProxy(this, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                try {
                    val m = proxy.javaClass.getMethod(methodName, BluetoothDevice::class.java)
                    if ((m.invoke(proxy, dev) as? Boolean) == true) anyOk = true
                } catch (_: Exception) {
                } finally {
                    adapter.closeProfileProxy(profile, proxy)
                    dHfp = true
                    finish()
                }
            }

            override fun onServiceDisconnected(profile: Int) {
                dHfp = true
                finish()
            }
        }, BluetoothProfile.HEADSET)

        mainHandler.postDelayed({
            if (!replied) {
                replied = true
                done(anyOk || (connect && isBudsConnectedNative()))
            }
        }, 2500)
    }

    private fun sendNativeStatus() {
        val obj = JSONObject()
        obj.put("type", "status")
        obj.put("role", "mobile")
        obj.put("connected", isBudsConnectedNative())
        obj.put("btEnabled", btAdapter?.isEnabled == true)
        sendPeerLine(obj.toString())
    }

    private fun sendPeerLine(message: String): Boolean {
        val out = peerOut ?: return false
        sendExecutor.execute {
            try {
                val bytes = (if (message.endsWith("\n")) message else "$message\n")
                    .toByteArray(Charsets.UTF_8)
                out.write(bytes)
                out.flush()
            } catch (_: IOException) {
                closePeer(notify = true)
            }
        }
        return true
    }

    private fun closePeer(notify: Boolean) {
        val old = peerSocket
        peerSocket = null
        peerOut = null
        isPeerConnected = false
        try {
            old?.close()
        } catch (_: Exception) {
        }
        if (notify && old != null) {
            emitUi(mapOf("type" to "peerBtDisconnected"))
        }
    }

    private fun emitUi(event: Map<String, Any?>) {
        mainHandler.post {
            uiEventListener?.invoke(event)
        }
    }
}
