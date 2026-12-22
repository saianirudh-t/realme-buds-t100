package com.realmebuds.t100

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothA2dp
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothHeadset
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.sin

/**
 * Native Android Bluetooth bridge for realme Buds T100.
 *
 * Supports:
 * 1. Classic Bluetooth RFCOMM / SPP using the OPPO/Realme/OnePlus ecosystem
 *    UUID `0000079A-D102-11E1-9B23-00025B00A5A5` (with standard SPP fallback).
 * 2. BLE GATT fallback targeting the same `0000079A-...` service and
 *    `0100079A-...` (write) / `0200079A-...` (notify) characteristics.
 * 3. Standard Android HFP battery level broadcasts as supplementary telemetry.
 */
class BudsBluetoothBridge(private val activity: MainActivity) :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    companion object {
        const val OPPO_SERVICE_UUID_STR = "0000079A-D102-11E1-9B23-00025B00A5A5"
        const val JL_SPP_UUID_STR = "FE010000-1234-5678-ABCD-00805F9B34FB"
        const val PEER_SWITCH_UUID_STR = "A1B2C3D4-E5F6-4711-8899-001122334455"
        const val OPPO_WRITE_CHAR_PREFIX = "0100079a"
        const val OPPO_NOTIFY_CHAR_PREFIX = "0200079a"
        const val STANDARD_SPP_UUID_STR = "00001101-0000-1000-8000-00805F9B34FB"
        private const val CCCD_UUID_STR = "00002902-0000-1000-8000-00805f9b34fb"
        private const val ACTION_BATTERY_LEVEL_CHANGED =
            "android.bluetooth.device.action.BATTERY_LEVEL_CHANGED"
        private const val EXTRA_BATTERY_LEVEL =
            "android.bluetooth.device.extra.BATTERY_LEVEL"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val bluetoothManager: BluetoothManager? =
        activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
    private val bluetoothAdapter: BluetoothAdapter? = bluetoothManager?.adapter

    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingEnableBtResult: MethodChannel.Result? = null

    @Volatile
    private var rfcommSocket: BluetoothSocket? = null
    @Volatile
    private var inputStream: InputStream? = null
    @Volatile
    private var outputStream: OutputStream? = null
    @Volatile
    private var readerThread: Thread? = null

    @Volatile
    private var bluetoothGatt: BluetoothGatt? = null
    @Volatile
    private var gattWriteChar: BluetoothGattCharacteristic? = null
    @Volatile
    private var locateTrack: AudioTrack? = null

    @Volatile
    private var peerServerSocket: BluetoothServerSocket? = null
    @Volatile
    private var peerSocket: BluetoothSocket? = null
    @Volatile
    private var peerOutput: OutputStream? = null
    @Volatile
    private var peerAcceptThread: Thread? = null
    @Volatile
    private var peerReaderThread: Thread? = null
    @Volatile
    private var stopPeer = false

    private var connectedAddress: String? = null
    private var activeTransport: String = "none"
    private var receiverRegistered = false

    private val batteryReceiver = object : BroadcastReceiver() {
        @SuppressLint("MissingPermission")
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            when (intent.action) {
                ACTION_BATTERY_LEVEL_CHANGED -> {
                    val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(
                            BluetoothDevice.EXTRA_DEVICE,
                            BluetoothDevice::class.java
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                    }
                    val level = intent.getIntExtra(EXTRA_BATTERY_LEVEL, -1)
                    if (device != null && level in 0..100) {
                        emitEvent(
                            mapOf(
                                "type" to "hfpBattery",
                                "address" to device.address,
                                "level" to level
                            )
                        )
                    }
                }

                BluetoothDevice.ACTION_ACL_DISCONNECTED -> {
                    val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= 33) {
                        intent.getParcelableExtra(
                            BluetoothDevice.EXTRA_DEVICE,
                            BluetoothDevice::class.java
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                    }
                    if (device != null && device.address == connectedAddress) {
                        disconnectInternal(notify = true, reason = "Device disconnected")
                    }
                }
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        registerReceiversIfNeeded()
        BudsHandoffService.uiEventListener = { payload -> emitEvent(payload) }
        if (hasPermissions()) {
            BudsHandoffService.start(activity)
            if (BudsHandoffService.isPeerConnected) {
                emitEvent(
                    mapOf(
                        "type" to "peerBtConnected",
                        "name" to BudsHandoffService.peerName,
                        "address" to ""
                    )
                )
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        BudsHandoffService.uiEventListener = null
        eventSink = null
    }

    private fun registerReceiversIfNeeded() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(ACTION_BATTERY_LEVEL_CHANGED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.registerReceiver(batteryReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            activity.registerReceiver(batteryReceiver, filter)
        }
        receiverRegistered = true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkBluetoothState" -> handleCheckState(result)
            "requestPermissions" -> handleRequestPermissions(result)
            "openBluetoothSettings" -> {
                activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                result.success(true)
            }
            "getBondedDevices" -> handleGetBondedDevices(result)
            "connectRfcomm" -> {
                val address = call.argument<String>("address")
                val uuidStr = call.argument<String>("uuid") ?: OPPO_SERVICE_UUID_STR
                if (address.isNullOrBlank()) {
                    result.error("INVALID_ARG", "Bluetooth address is required", null)
                } else {
                    connectRfcomm(address, uuidStr, result)
                }
            }
            "connectBle" -> {
                val address = call.argument<String>("address")
                if (address.isNullOrBlank()) {
                    result.error("INVALID_ARG", "Bluetooth address is required", null)
                } else {
                    connectBle(address, result)
                }
            }
            "disconnect" -> {
                disconnectInternal(notify = true, reason = "Disconnected by user")
                result.success(true)
            }
            "writeBytes" -> {
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("INVALID_ARG", "bytes payload is required", null)
                } else {
                    writeBytes(bytes, result)
                }
            }
            "getConnectedHfpBattery" -> {
                val address = call.argument<String>("address")
                result.success(readHfpBatteryViaReflection(address))
            }
            "startLocateTone" -> {
                val side = call.argument<Int>("side") ?: 3
                val err = startLocateTone(side)
                if (err == null) {
                    result.success(true)
                } else {
                    result.error("NO_BUDS_AUDIO", err, null)
                }
            }
            "stopLocateTone" -> {
                stopLocateTone()
                result.success(true)
            }
            "enableBluetooth" -> handleEnableBluetooth(result)
            "connectAudio" -> {
                val address = call.argument<String>("address")
                if (address.isNullOrBlank()) {
                    result.error("INVALID_ARG", "Bluetooth address is required", null)
                } else {
                    setAudioConnection(address, connect = true, result = result)
                }
            }
            "disconnectAudio" -> {
                val address = call.argument<String>("address")
                if (address.isNullOrBlank()) {
                    result.error("INVALID_ARG", "Bluetooth address is required", null)
                } else {
                    setAudioConnection(address, connect = false, result = result)
                }
            }
            "startPeerServer" -> startPeerServer(result)
            "connectPeerBt" -> connectPeerBt(result)
            "sendPeerBtMessage" -> {
                val message = call.argument<String>("message") ?: ""
                sendPeerBtMessage(message, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun requiredPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.BLUETOOTH_SCAN
            )
        } else {
            arrayOf(
                Manifest.permission.BLUETOOTH,
                Manifest.permission.BLUETOOTH_ADMIN,
                Manifest.permission.ACCESS_FINE_LOCATION
            )
        }
    }

    private fun hasPermissions(): Boolean {
        return requiredPermissions().all {
            ContextCompat.checkSelfPermission(activity, it) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun handleCheckState(result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        result.success(
            mapOf(
                "supported" to (adapter != null),
                "enabled" to (adapter?.isEnabled == true),
                "hasPermission" to hasPermissions(),
                "connectedAddress" to connectedAddress,
                "transport" to activeTransport
            )
        )
    }

    private fun handleRequestPermissions(result: MethodChannel.Result) {
        if (hasPermissions()) {
            result.success(true)
            return
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(
            activity,
            requiredPermissions(),
            MainActivity.REQUEST_BLUETOOTH_PERMISSIONS
        )
    }

    fun onPermissionsResult(granted: Boolean) {
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        emitEvent(mapOf("type" to "permissionResult", "granted" to granted))
    }

    @SuppressLint("MissingPermission")
    private fun handleEnableBluetooth(result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        if (adapter == null) {
            result.success(false)
            return
        }
        if (adapter.isEnabled) {
            result.success(true)
            return
        }
        if (!hasPermissions()) {
            result.error("PERMISSION_DENIED", "Bluetooth permission required", null)
            return
        }
        // Android 13+ requires launching the official system enable dialog.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pendingEnableBtResult = result
            val intent = Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)
            activity.startActivityForResult(intent, MainActivity.REQUEST_ENABLE_BLUETOOTH)
        } else {
            @Suppress("DEPRECATION")
            val ok = try {
                adapter.enable()
            } catch (_: Exception) {
                false
            }
            if (ok) {
                ioExecutor.execute {
                    var enabled = false
                    for (i in 0 until 15) {
                        if (adapter.isEnabled) {
                            enabled = true
                            break
                        }
                        Thread.sleep(250)
                    }
                    mainHandler.post { result.success(enabled) }
                }
            } else {
                pendingEnableBtResult = result
                val intent = Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)
                activity.startActivityForResult(intent, MainActivity.REQUEST_ENABLE_BLUETOOTH)
            }
        }
    }

    fun onEnableBluetoothResult(enabled: Boolean) {
        val confirmed = enabled || (bluetoothAdapter?.isEnabled == true)
        pendingEnableBtResult?.success(confirmed)
        pendingEnableBtResult = null
    }

    @SuppressLint("MissingPermission")
    private fun setAudioConnection(
        address: String,
        connect: Boolean,
        result: MethodChannel.Result
    ) {
        val adapter = bluetoothAdapter
        if (adapter == null || !adapter.isEnabled || !hasPermissions()) {
            result.success(false)
            return
        }
        val device = try {
            adapter.getRemoteDevice(address)
        } catch (_: Exception) {
            result.success(false)
            return
        }

        val methodName = if (connect) "connect" else "disconnect"
        var doneA2dp = false
        var doneHfp = false
        var anyOk = false
        var replied = false

        fun finishIfReady() {
            if (!replied && doneA2dp && doneHfp) {
                replied = true
                mainHandler.post { result.success(anyOk) }
            }
        }

        adapter.getProfileProxy(activity, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                try {
                    val m = proxy.javaClass.getMethod(methodName, BluetoothDevice::class.java)
                    val ok = (m.invoke(proxy, device) as? Boolean) ?: false
                    if (ok) anyOk = true
                } catch (_: Exception) {
                } finally {
                    adapter.closeProfileProxy(profile, proxy)
                    doneA2dp = true
                    finishIfReady()
                }
            }

            override fun onServiceDisconnected(profile: Int) {
                doneA2dp = true
                finishIfReady()
            }
        }, BluetoothProfile.A2DP)

        adapter.getProfileProxy(activity, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                try {
                    val m = proxy.javaClass.getMethod(methodName, BluetoothDevice::class.java)
                    val ok = (m.invoke(proxy, device) as? Boolean) ?: false
                    if (ok) anyOk = true
                } catch (_: Exception) {
                } finally {
                    adapter.closeProfileProxy(profile, proxy)
                    doneHfp = true
                    finishIfReady()
                }
            }

            override fun onServiceDisconnected(profile: Int) {
                doneHfp = true
                finishIfReady()
            }
        }, BluetoothProfile.HEADSET)

        mainHandler.postDelayed({
            if (!replied) {
                replied = true
                result.success(anyOk)
            }
        }, 2500)
    }

    @SuppressLint("MissingPermission")
    private fun handleGetBondedDevices(result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        if (adapter == null) {
            result.error("UNAVAILABLE", "Bluetooth is not supported on this device", null)
            return
        }
        if (!hasPermissions()) {
            result.error("PERMISSION_DENIED", "Bluetooth permissions are not granted", null)
            return
        }
        if (!adapter.isEnabled) {
            result.error("BT_DISABLED", "Bluetooth is turned off", null)
            return
        }

        val devices = adapter.bondedDevices.orEmpty().map { device ->
            val connected = isDeviceConnected(device)
            val battery = readHfpBatteryViaReflection(device.address)
            mapOf(
                "name" to (device.name ?: "Unknown Device"),
                "address" to device.address,
                "bonded" to true,
                "connected" to connected,
                "type" to device.type,
                "hfpBattery" to battery
            )
        }.sortedWith(
            compareByDescending<Map<String, Any?>> {
                val n = (it["name"] as? String ?: "").lowercase()
                n.contains("t100") || n.contains("realme") || n.contains("techlife")
            }.thenByDescending { it["connected"] as? Boolean ?: false }
                .thenBy { (it["name"] as? String ?: "").lowercase() }
        )
        result.success(devices)
    }

    @SuppressLint("MissingPermission")
    private fun connectRfcomm(address: String, uuidStr: String, result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        if (adapter == null || !adapter.isEnabled) {
            result.error("BT_DISABLED", "Bluetooth is not enabled", null)
            return
        }
        if (!hasPermissions()) {
            result.error("PERMISSION_DENIED", "Bluetooth permission required", null)
            return
        }

        disconnectInternal(notify = false, reason = null)

        ioExecutor.execute {
            try {
                adapter.cancelDiscovery()
                val device = adapter.getRemoteDevice(address)
                val targetUuid = UUID.fromString(uuidStr)

                val socket = try {
                    device.createRfcommSocketToServiceRecord(targetUuid).also { it.connect() }
                } catch (primaryError: IOException) {
                    // Fallback through JL_SPP and standard SPP UUIDs (realme Buds T100 advertises both 0x079A and FE010000).
                    val fallbacks = listOf(JL_SPP_UUID_STR, STANDARD_SPP_UUID_STR)
                        .filter { !it.equals(uuidStr, ignoreCase = true) }
                    var connectedSock: BluetoothSocket? = null
                    var lastErr: IOException = primaryError
                    for (fb in fallbacks) {
                        try {
                            connectedSock = device.createInsecureRfcommSocketToServiceRecord(
                                UUID.fromString(fb)
                            ).also { it.connect() }
                            break
                        } catch (e: IOException) {
                            lastErr = e
                        }
                    }
                    connectedSock ?: throw lastErr
                }

                rfcommSocket = socket
                inputStream = socket.inputStream
                outputStream = socket.outputStream
                connectedAddress = address
                activeTransport = "rfcomm"

                startRfcommReader(socket)

                val hfpBat = readHfpBatteryViaReflection(address)
                mainHandler.post {
                    result.success(
                        mapOf(
                            "connected" to true,
                            "address" to address,
                            "name" to (device.name ?: "realme Buds T100"),
                            "transport" to "rfcomm",
                            "hfpBattery" to hfpBat
                        )
                    )
                }
                emitEvent(
                    mapOf(
                        "type" to "connected",
                        "address" to address,
                        "name" to (device.name ?: "realme Buds T100"),
                        "transport" to "rfcomm",
                        "hfpBattery" to hfpBat
                    )
                )
            } catch (e: Exception) {
                disconnectInternal(notify = false, reason = null)
                mainHandler.post {
                    result.error(
                        "CONNECT_FAILED",
                        "RFCOMM connection failed: ${e.message}",
                        null
                    )
                }
                emitEvent(
                    mapOf(
                        "type" to "error",
                        "message" to "RFCOMM connection failed: ${e.message}"
                    )
                )
            }
        }
    }

    private fun startRfcommReader(socket: BluetoothSocket) {
        val thread = Thread {
            val buffer = ByteArray(1024)
            try {
                while (rfcommSocket === socket && socket.isConnected) {
                    val stream = inputStream ?: break
                    val bytesRead = stream.read(buffer)
                    if (bytesRead > 0) {
                        val packet = buffer.copyOfRange(0, bytesRead)
                        emitEvent(
                            mapOf(
                                "type" to "data",
                                "bytes" to packet,
                                "transport" to "rfcomm"
                            )
                        )
                    } else if (bytesRead < 0) {
                        break
                    }
                }
            } catch (e: IOException) {
                if (rfcommSocket === socket) {
                    emitEvent(
                        mapOf(
                            "type" to "error",
                            "message" to "RFCOMM stream closed: ${e.message}"
                        )
                    )
                }
            } finally {
                if (rfcommSocket === socket) {
                    disconnectInternal(notify = true, reason = "Stream closed")
                }
            }
        }
        thread.isDaemon = true
        readerThread = thread
        thread.start()
    }

    @SuppressLint("MissingPermission")
    private fun connectBle(address: String, result: MethodChannel.Result) {
        val adapter = bluetoothAdapter
        if (adapter == null || !adapter.isEnabled) {
            result.error("BT_DISABLED", "Bluetooth is not enabled", null)
            return
        }
        if (!hasPermissions()) {
            result.error("PERMISSION_DENIED", "Bluetooth permission required", null)
            return
        }

        disconnectInternal(notify = false, reason = null)

        val device = adapter.getRemoteDevice(address)
        var resultSent = false

        val callback = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
                if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                    connectedAddress = address
                    activeTransport = "ble"
                    gatt.discoverServices()
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    if (!resultSent) {
                        resultSent = true
                        mainHandler.post {
                            result.error("CONNECT_FAILED", "BLE disconnected (status=$status)", null)
                        }
                    }
                    disconnectInternal(notify = true, reason = "BLE disconnected")
                }
            }

            override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    if (!resultSent) {
                        resultSent = true
                        mainHandler.post {
                            result.error("DISCOVERY_FAILED", "GATT discovery failed ($status)", null)
                        }
                    }
                    return
                }

                val oppoService = gatt.getService(UUID.fromString(OPPO_SERVICE_UUID_STR))
                var writeChar: BluetoothGattCharacteristic? = null
                var notifyChar: BluetoothGattCharacteristic? = null

                oppoService?.characteristics?.forEach { char ->
                    val uuid = char.uuid.toString().lowercase()
                    if (uuid.startsWith(OPPO_WRITE_CHAR_PREFIX)) {
                        writeChar = char
                    } else if (uuid.startsWith(OPPO_NOTIFY_CHAR_PREFIX)) {
                        notifyChar = char
                    }
                }

                gattWriteChar = writeChar
                notifyChar?.let { char ->
                    gatt.setCharacteristicNotification(char, true)
                    val descriptor = char.getDescriptor(UUID.fromString(CCCD_UUID_STR))
                    if (descriptor != null) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            gatt.writeDescriptor(
                                descriptor,
                                BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            descriptor.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                            @Suppress("DEPRECATION")
                            gatt.writeDescriptor(descriptor)
                        }
                    }
                }

                val hfpBat = readHfpBatteryViaReflection(address)
                if (!resultSent) {
                    resultSent = true
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "connected" to true,
                                "address" to address,
                                "name" to (device.name ?: "realme Buds T100"),
                                "transport" to "ble",
                                "serviceFound" to (oppoService != null),
                                "hfpBattery" to hfpBat
                            )
                        )
                    }
                }
                emitEvent(
                    mapOf(
                        "type" to "connected",
                        "address" to address,
                        "name" to (device.name ?: "realme Buds T100"),
                        "transport" to "ble",
                        "serviceFound" to (oppoService != null),
                        "hfpBattery" to hfpBat
                    )
                )
            }

            @Deprecated("Deprecated in Java")
            override fun onCharacteristicChanged(
                gatt: BluetoothGatt,
                characteristic: BluetoothGattCharacteristic
            ) {
                @Suppress("DEPRECATION")
                val value = characteristic.value ?: return
                emitEvent(
                    mapOf(
                        "type" to "data",
                        "bytes" to value,
                        "transport" to "ble"
                    )
                )
            }

            override fun onCharacteristicChanged(
                gatt: BluetoothGatt,
                characteristic: BluetoothGattCharacteristic,
                value: ByteArray
            ) {
                emitEvent(
                    mapOf(
                        "type" to "data",
                        "bytes" to value,
                        "transport" to "ble"
                    )
                )
            }
        }

        bluetoothGatt = device.connectGatt(activity, false, callback, BluetoothDevice.TRANSPORT_LE)
    }

    @SuppressLint("MissingPermission")
    private fun writeBytes(bytes: ByteArray, result: MethodChannel.Result) {
        when (activeTransport) {
            "rfcomm" -> {
                val stream = outputStream
                if (stream == null) {
                    result.error("NOT_CONNECTED", "RFCOMM socket is not connected", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        stream.write(bytes)
                        stream.flush()
                        mainHandler.post { result.success(true) }
                    } catch (e: IOException) {
                        mainHandler.post {
                            result.error("WRITE_FAILED", "RFCOMM write failed: ${e.message}", null)
                        }
                    }
                }
            }
            "ble" -> {
                val gatt = bluetoothGatt
                val char = gattWriteChar
                if (gatt == null || char == null) {
                    result.error("NOT_CONNECTED", "BLE write characteristic unavailable", null)
                    return
                }
                val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeCharacteristic(
                        char,
                        bytes,
                        BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                    ) == BluetoothGatt.GATT_SUCCESS
                } else {
                    @Suppress("DEPRECATION")
                    char.value = bytes
                    char.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                    @Suppress("DEPRECATION")
                    gatt.writeCharacteristic(char)
                }
                result.success(ok)
            }
            else -> result.error("NOT_CONNECTED", "No active Bluetooth transport", null)
        }
    }

    @SuppressLint("MissingPermission")
    private fun disconnectInternal(notify: Boolean, reason: String?) {
        val oldAddress = connectedAddress
        connectedAddress = null
        activeTransport = "none"

        try {
            inputStream?.close()
        } catch (_: Exception) {
        }
        try {
            outputStream?.close()
        } catch (_: Exception) {
        }
        try {
            rfcommSocket?.close()
        } catch (_: Exception) {
        }
        inputStream = null
        outputStream = null
        rfcommSocket = null
        readerThread = null

        try {
            bluetoothGatt?.disconnect()
            bluetoothGatt?.close()
        } catch (_: Exception) {
        }
        bluetoothGatt = null
        gattWriteChar = null

        if (notify && oldAddress != null) {
            emitEvent(
                mapOf(
                    "type" to "disconnected",
                    "address" to oldAddress,
                    "reason" to (reason ?: "Disconnected")
                )
            )
        }
    }

    private fun isDeviceConnected(device: BluetoothDevice): Boolean {
        return try {
            val method = device.javaClass.getMethod("isConnected")
            method.invoke(device) as? Boolean ?: false
        } catch (_: Exception) {
            false
        }
    }

    @SuppressLint("MissingPermission")
    private fun readHfpBatteryViaReflection(address: String?): Int {
        if (address.isNullOrBlank()) return -1
        return try {
            val device = bluetoothAdapter?.getRemoteDevice(address) ?: return -1
            val method = device.javaClass.getMethod("getBatteryLevel")
            (method.invoke(device) as? Int) ?: -1
        } catch (_: Exception) {
            -1
        }
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    private fun findBudsA2dpOutputDevice(): AudioDeviceInfo? {
        val audioManager = activity.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return null
        val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        // Prefer exact realme Buds T100 match over any other Bluetooth device.
        return outputs.firstOrNull { dev ->
            dev.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP &&
                (dev.productName.toString().lowercase().contains("t100") ||
                    dev.productName.toString().lowercase().contains("realme") ||
                    dev.productName.toString().lowercase().contains("techlife"))
        } ?: outputs.firstOrNull { dev ->
            dev.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP
        }
    }

    /**
     * Plays the stereo-panned locating chime strictly over Bluetooth A2DP (USAGE_MEDIA).
     * Never uses USAGE_ALARM (which Android/One UI mirrors onto the phone loudspeaker!).
     * Returns null on success, or an error message if earbuds audio output is unavailable.
     */
    private fun startLocateTone(side: Int): String? {
        stopLocateTone()
        val btOutput = findBudsA2dpOutputDevice()
            ?: return "Connect realme Buds T100 as Bluetooth audio output to ring them."

        val sampleRate = 44100
        val totalSamples = sampleRate // 1.0s stereo loop
        val pcm = ShortArray(totalSamples * 2)
        val leftGain = if (side == 1 || side == 3) 0.92 else 0.0
        val rightGain = if (side == 2 || side == 3) 0.92 else 0.0

        for (i in 0 until totalSamples) {
            val t = i.toDouble() / sampleRate.toDouble()
            var env = 0.0
            var freq = 0.0
            if (t < 0.16) {
                freq = 1850.0
                val local = t / 0.16
                env = min(1.0, min(local / 0.08, (1.0 - local) / 0.12))
            } else if (t in 0.22..0.44) {
                freq = 2650.0
                val local = (t - 0.22) / 0.22
                env = min(1.0, min(local / 0.06, (1.0 - local) / 0.12))
            }
            val wave = env * (0.75 * sin(2.0 * PI * freq * t) + 0.25 * sin(4.0 * PI * freq * t))
            pcm[i * 2] = (wave * leftGain * Short.MAX_VALUE).toInt().coerceIn(-32767, 32767).toShort()
            pcm[i * 2 + 1] = (wave * rightGain * Short.MAX_VALUE).toInt().coerceIn(-32767, 32767).toShort()
        }

        // USAGE_MEDIA routes strictly to the selected Bluetooth A2DP sink — never the phone speaker.
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                    .build()
            )
            .setBufferSizeInBytes(pcm.size * 2)
            .setTransferMode(AudioTrack.MODE_STATIC)
            .build()

        track.preferredDevice = btOutput
        track.write(pcm, 0, pcm.size)
        track.setLoopPoints(0, totalSamples, -1)
        track.play()
        locateTrack = track
        return null
    }

    private fun stopLocateTone() {
        try {
            locateTrack?.stop()
            locateTrack?.release()
        } catch (_: Exception) {
        }
        locateTrack = null
    }

    @SuppressLint("MissingPermission")
    private fun startPeerServer(result: MethodChannel.Result) {
        if (!hasPermissions()) {
            result.success(false)
            return
        }
        BudsHandoffService.start(activity)
        BudsHandoffService.ensureListening()
        result.success(true)
    }

    @SuppressLint("MissingPermission")
    private fun connectPeerBt(result: MethodChannel.Result) {
        if (!hasPermissions()) {
            result.success(false)
            return
        }
        BudsHandoffService.start(activity)
        BudsHandoffService.triggerPeerConnect()
        result.success(BudsHandoffService.isPeerConnected)
    }

    private fun sendPeerBtMessage(message: String, result: MethodChannel.Result) {
        result.success(BudsHandoffService.sendMessage(message))
    }

    fun dispose() {
        BudsHandoffService.uiEventListener = null
        stopLocateTone()
        disconnectInternal(notify = false, reason = null)
        if (receiverRegistered) {
            try {
                activity.unregisterReceiver(batteryReceiver)
            } catch (_: Exception) {
            }
            receiverRegistered = false
        }
        ioExecutor.shutdownNow()
    }
}
