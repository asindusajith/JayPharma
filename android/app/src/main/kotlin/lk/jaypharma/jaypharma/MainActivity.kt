package lk.jaypharma.jaypharma

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import java.io.OutputStream
import java.util.UUID
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.app.KeyguardManager
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

@SuppressLint("MissingPermission")
class MainActivity : FlutterActivity() {
    private val KIOSK_CHANNEL = "com.jaypharma.app/kiosk"
    private val BT_CHANNEL = "com.jaypharma.app/bluetooth"
    private val PREFS_NAME = "JayPharmaKiosk"
    private val KEY_KIOSK = "kiosk_enabled"
    private val BT_PERMISSION_REQ_CODE = 4101

    // Persistent RFCOMM Bluetooth POS Socket Cache
    private var printerSocket: BluetoothSocket? = null
    private var printerOutputStream: OutputStream? = null
    private var connectedAddress: String? = null

    /**
     * Resilient 4-stage socket connection engine for thermal printers (MTP, POS, RPP, Rongta, etc.)
     * Always closes failed sockets to avoid leaking RFCOMM channels.
     */
    private fun openSocketToDevice(device: BluetoothDevice): BluetoothSocket? {
        val sppUuid = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

        // Priority 1: Secure SPP UUID (Standard for Android POS & PrintBluetoothThermal)
        var s1: BluetoothSocket? = null
        try {
            s1 = device.createRfcommSocketToServiceRecord(sppUuid)
            s1.connect()
            if (s1.isConnected) {
                android.util.Log.i("JayPharmaBT", "Successfully connected via Secure SPP UUID")
                return s1
            }
        } catch (e: Exception) {
            android.util.Log.w("JayPharmaBT", "Secure SPP failed: ${e.message}")
            try { s1?.close() } catch (ignored: Exception) {}
        }

        // Priority 2: Insecure SPP UUID (Standard for Android 10-15 portable printers)
        var s2: BluetoothSocket? = null
        try {
            s2 = device.createInsecureRfcommSocketToServiceRecord(sppUuid)
            s2.connect()
            if (s2.isConnected) {
                android.util.Log.i("JayPharmaBT", "Successfully connected via Insecure SPP UUID")
                return s2
            }
        } catch (e: Exception) {
            android.util.Log.w("JayPharmaBT", "Insecure SPP failed: ${e.message}")
            try { s2?.close() } catch (ignored: Exception) {}
        }

        // Priority 3: Direct RFCOMM Channel 1 Reflection (Universal fallback for Chinese MTP/POS printers)
        var s3: BluetoothSocket? = null
        try {
            val m = device.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
            s3 = m.invoke(device, 1) as BluetoothSocket
            s3.connect()
            if (s3.isConnected) {
                android.util.Log.i("JayPharmaBT", "Successfully connected via RFCOMM Channel 1")
                return s3
            }
        } catch (e: Exception) {
            android.util.Log.w("JayPharmaBT", "RFCOMM Channel 1 failed: ${e.message}")
            try { s3?.close() } catch (ignored: Exception) {}
        }

        // Priority 4: Direct RFCOMM Channel 2 Reflection
        var s4: BluetoothSocket? = null
        try {
            val m = device.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
            s4 = m.invoke(device, 2) as BluetoothSocket
            s4.connect()
            if (s4.isConnected) {
                android.util.Log.i("JayPharmaBT", "Successfully connected via RFCOMM Channel 2")
                return s4
            }
        } catch (e: Exception) {
            android.util.Log.w("JayPharmaBT", "RFCOMM Channel 2 failed: ${e.message}")
            try { s4?.close() } catch (ignored: Exception) {}
        }

        return null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. Kiosk / Dedicated POS Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, KIOSK_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "enableAppLock" -> {
                    val success = setKioskMode(true)
                    result.success(success)
                }
                "disableAppLock" -> {
                    val success = setKioskMode(false)
                    result.success(success)
                }
                "isAppLockEnabled" -> {
                    val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    result.success(prefs.getBoolean(KEY_KIOSK, false))
                }
                "openHomeSettings" -> {
                    openHomeSettings()
                    result.success(true)
                }
                "setFullScreen" -> {
                    val enable = call.argument<Boolean>("enable") ?: true
                    runOnUiThread {
                        applyImmersiveFullScreen(enable)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // 2. Direct Bluetooth POS Printer Helper Channel (Native Fallback & Permission Manager)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BT_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isBluetoothEnabled" -> {
                    try {
                        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
                        result.success(adapter?.isEnabled == true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "cancelDiscovery" -> {
                    try {
                        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
                        adapter?.cancelDiscovery()
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "hasBluetoothPermissions" -> {
                    result.success(checkBtPermissions())
                }
                "requestBluetoothPermissions" -> {
                    requestBtPermissions()
                    result.success(true)
                }
                "getBondedDevices" -> {
                    val list = mutableListOf<Map<String, String>>()
                    try {
                        if (!checkBtPermissions()) {
                            requestBtPermissions()
                        }
                        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
                        adapter?.bondedDevices?.forEach { dev ->
                            val devName = try {
                                val n = dev.name
                                if (!n.isNullOrBlank()) n else "Bluetooth Device"
                            } catch (e: Exception) {
                                "Bluetooth Device"
                            }
                            val devAddr = try {
                                dev.address ?: ""
                            } catch (e: Exception) {
                                ""
                            }
                            if (devAddr.isNotBlank()) {
                                list.add(mapOf(
                                    "name" to devName,
                                    "address" to devAddr
                                ))
                            }
                        }
                    } catch (e: Exception) {
                        android.util.Log.w("JayPharmaBT", "getBondedDevices error: ${e.message}")
                    }
                    result.success(list)
                }
                "scanNearbyDevices" -> {
                    val list = mutableListOf<Map<String, String>>()
                    val discovered = mutableListOf<Map<String, String>>()
                    try {
                        val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                        val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()

                        // 1. Bonded devices first
                        try {
                            adapter?.bondedDevices?.forEach { dev ->
                                val n = try { dev.name?.takeIf { it.isNotBlank() } ?: "Bluetooth Device" } catch (e: Exception) { "Bluetooth Device" }
                                val addr = dev.address
                                if (!addr.isNullOrBlank() && list.none { it["address"] == addr }) {
                                    list.add(mapOf("name" to n, "address" to addr))
                                }
                            }
                        } catch (e: Exception) {
                            android.util.Log.w("JayPharmaBT", "Error reading bonded devices: ${e.message}")
                        }

                        // 2. Discover nearby broadcasting Bluetooth devices (Classic + BLE)
                        if (adapter != null && adapter.isEnabled) {
                            var receiverRegistered = false
                            val receiver = object : BroadcastReceiver() {
                                override fun onReceive(c: Context?, intent: Intent?) {
                                    if (BluetoothDevice.ACTION_FOUND == intent?.action) {
                                        val dev = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                                        } else {
                                            @Suppress("DEPRECATION")
                                            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                                        }
                                        if (dev != null) {
                                            val name = try { dev.name?.takeIf { it.isNotBlank() } ?: "Nearby Printer" } catch (e: Exception) { "Nearby Printer" }
                                            val addr = dev.address
                                            if (!addr.isNullOrBlank() && list.none { it["address"] == addr } && discovered.none { it["address"] == addr }) {
                                                discovered.add(mapOf("name" to name, "address" to addr))
                                            }
                                        }
                                    }
                                }
                            }

                            val leCallback = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                object : android.bluetooth.le.ScanCallback() {
                                    override fun onScanResult(callbackType: Int, scanResult: android.bluetooth.le.ScanResult?) {
                                        val dev = scanResult?.device ?: return
                                        val name = try {
                                            val rawName = dev.name ?: scanResult.scanRecord?.deviceName
                                            if (!rawName.isNullOrBlank()) rawName else "BLE Printer"
                                        } catch (e: Exception) { "BLE Printer" }
                                        val addr = dev.address
                                        if (!addr.isNullOrBlank() && list.none { it["address"] == addr } && discovered.none { it["address"] == addr }) {
                                            discovered.add(mapOf("name" to name, "address" to addr))
                                        }
                                    }
                                }
                            } else null

                            try {
                                registerReceiver(receiver, IntentFilter(BluetoothDevice.ACTION_FOUND))
                                receiverRegistered = true
                                try { adapter.cancelDiscovery() } catch (e: Exception) {}
                                adapter.startDiscovery()
                            } catch (e: Exception) {
                                android.util.Log.w("JayPharmaBT", "startDiscovery failed: ${e.message}")
                            }

                            try {
                                if (leCallback != null) {
                                    adapter.bluetoothLeScanner?.startScan(leCallback)
                                }
                            } catch (e: Exception) {
                                android.util.Log.w("JayPharmaBT", "BLE scan failed: ${e.message}")
                            }

                            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                try {
                                    adapter.cancelDiscovery()
                                } catch (e: Exception) {}
                                if (receiverRegistered) {
                                    try {
                                        unregisterReceiver(receiver)
                                    } catch (e: Exception) {}
                                }
                                try {
                                    if (leCallback != null) {
                                        adapter.bluetoothLeScanner?.stopScan(leCallback)
                                    }
                                } catch (e: Exception) {}

                                list.addAll(discovered)
                                result.success(list)
                            }, 3500)
                            return@setMethodCallHandler
                        }
                        result.success(list)
                    } catch (e: Exception) {
                        result.success(list)
                    }
                }
                "pairDevice" -> {
                    val addr = call.argument<String>("address")
                    if (addr.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        try {
                            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                            val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
                            val dev = adapter?.getRemoteDevice(addr)
                            val ok = dev?.createBond() ?: false
                            result.success(ok)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                }
                "openAppSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        intent.data = android.net.Uri.fromParts("package", packageName, null)
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "openBluetoothSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "isPrinterConnected" -> {
                    val isConn = printerSocket?.isConnected == true && printerOutputStream != null
                    result.success(isConn)
                }
                "connectPrinter" -> {
                    val addr = call.argument<String>("address")
                    Thread {
                        var success = false
                        var errorMsg = ""
                        try {
                            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                            val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
                            if (adapter != null && adapter.isEnabled) {
                                var targetAddress = addr
                                if (targetAddress.isNullOrBlank()) {
                                    val bonded = adapter.bondedDevices
                                    val printer = bonded?.firstOrNull { dev ->
                                        val n = (dev.name ?: "").uppercase()
                                        n.contains("MTP") || n.contains("POS") || n.contains("RPP") || n.contains("PRINT") || n.contains("THERMAL")
                                    } ?: bonded?.firstOrNull()
                                    targetAddress = printer?.address
                                }

                                if (!targetAddress.isNullOrBlank()) {
                                    if (printerSocket?.isConnected == true && connectedAddress.equals(targetAddress, ignoreCase = true) && printerOutputStream != null) {
                                        runOnUiThread {
                                            result.success(mapOf("success" to true))
                                        }
                                        return@Thread
                                    }

                                    try { printerOutputStream?.close() } catch (e: Exception) {}
                                    try { printerSocket?.close() } catch (e: Exception) {}
                                    printerSocket = null
                                    printerOutputStream = null
                                    connectedAddress = null

                                    val device = adapter.getRemoteDevice(targetAddress)
                                    try {
                                        if (adapter.isDiscovering) {
                                            adapter.cancelDiscovery()
                                            Thread.sleep(150)
                                        }
                                    } catch (e: Exception) {}

                                    val socket = openSocketToDevice(device)
                                    if (socket != null && socket.isConnected) {
                                        printerSocket = socket
                                        printerOutputStream = socket.outputStream
                                        connectedAddress = targetAddress
                                        success = true
                                        android.util.Log.i("JayPharmaBT", "connectPrinter: Connected to $targetAddress")
                                    } else {
                                        errorMsg = "Could not establish RFCOMM socket to $targetAddress"
                                    }
                                } else {
                                    errorMsg = "Target printer MAC address is empty"
                                }
                            } else {
                                errorMsg = "Bluetooth is turned OFF"
                            }
                        } catch (e: Exception) {
                            android.util.Log.e("JayPharmaBT", "connectPrinter error: ${e.message}")
                            errorMsg = e.message ?: "Unknown connect error"
                            success = false
                        }
                        runOnUiThread {
                            result.success(mapOf(
                                "success" to success,
                                "error" to errorMsg
                            ))
                        }
                    }.start()
                }
                "disconnectPrinter" -> {
                    try {
                        printerOutputStream?.close()
                        printerSocket?.close()
                    } catch (e: Exception) {}
                    printerSocket = null
                    printerOutputStream = null
                    connectedAddress = null
                    result.success(true)
                }
                "printRawBytes" -> {
                    val addr = call.argument<String>("address")
                    val rawBytes = call.argument<ByteArray>("bytes")
                    if (rawBytes == null || rawBytes.isEmpty()) {
                        result.success(mapOf("success" to false, "error" to "No data to print"))
                        return@setMethodCallHandler
                    }

                    Thread {
                        var success = false
                        var errorMsg = ""
                        try {
                            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                            val adapter = bm?.adapter ?: BluetoothAdapter.getDefaultAdapter()
                            if (adapter == null || !adapter.isEnabled) {
                                runOnUiThread {
                                    result.success(mapOf("success" to false, "error" to "Bluetooth is turned OFF"))
                                }
                                return@Thread
                            }

                            var targetAddress = addr
                            if (targetAddress.isNullOrBlank()) {
                                val bonded = adapter.bondedDevices
                                val printer = bonded?.firstOrNull { dev ->
                                    val n = (dev.name ?: "").uppercase()
                                    n.contains("MTP") || n.contains("POS") || n.contains("RPP") || n.contains("PRINT") || n.contains("THERMAL")
                                } ?: bonded?.firstOrNull()
                                targetAddress = printer?.address
                            }

                            if (targetAddress.isNullOrBlank()) {
                                runOnUiThread {
                                    result.success(mapOf("success" to false, "error" to "No target printer MAC address found"))
                                }
                                return@Thread
                            }

                            // 1. If existing socket is open to target address, write directly in chunks
                            if (printerSocket?.isConnected == true && printerOutputStream != null && connectedAddress.equals(targetAddress, ignoreCase = true)) {
                                try {
                                    val chunkSize = 1024
                                    var offset = 0
                                    val total = rawBytes.size
                                    while (offset < total) {
                                        val end = minOf(offset + chunkSize, total)
                                        printerOutputStream?.write(rawBytes, offset, end - offset)
                                        printerOutputStream?.flush()
                                        offset = end
                                        if (offset < total) Thread.sleep(15)
                                    }
                                    success = true
                                    android.util.Log.i("JayPharmaBT", "printRawBytes: wrote $total bytes to cached socket")
                                } catch (e: Exception) {
                                    android.util.Log.w("JayPharmaBT", "printRawBytes: cached socket write failed: ${e.message}")
                                    try { printerOutputStream?.close() } catch (ex: Exception) {}
                                    try { printerSocket?.close() } catch (ex: Exception) {}
                                    printerSocket = null
                                    printerOutputStream = null
                                    connectedAddress = null
                                }
                            }

                            // 2. Open new RFCOMM connection if not already written
                            if (!success) {
                                try { printerOutputStream?.close() } catch (ex: Exception) {}
                                try { printerSocket?.close() } catch (ex: Exception) {}
                                printerSocket = null
                                printerOutputStream = null
                                connectedAddress = null

                                val device = adapter.getRemoteDevice(targetAddress)
                                try {
                                    if (adapter.isDiscovering) {
                                        adapter.cancelDiscovery()
                                        Thread.sleep(150)
                                    }
                                } catch (e: Exception) {}

                                val socket = openSocketToDevice(device)
                                if (socket != null && socket.isConnected) {
                                    val stream = socket.outputStream
                                    val chunkSize = 1024
                                    var offset = 0
                                    val total = rawBytes.size
                                    while (offset < total) {
                                        val end = minOf(offset + chunkSize, total)
                                        stream.write(rawBytes, offset, end - offset)
                                        stream.flush()
                                        offset = end
                                        if (offset < total) Thread.sleep(15)
                                    }

                                    // Cache connection for instant successive prints
                                    printerSocket = socket
                                    printerOutputStream = stream
                                    connectedAddress = targetAddress
                                    success = true
                                    android.util.Log.i("JayPharmaBT", "printRawBytes: wrote $total bytes via new socket")
                                } else {
                                    errorMsg = "Could not open RFCOMM socket to $targetAddress"
                                }
                            }
                        } catch (e: Exception) {
                            android.util.Log.e("JayPharmaBT", "printRawBytes error: ${e.message}")
                            errorMsg = e.message ?: "Print failed"
                            try { printerOutputStream?.close() } catch (ex: Exception) {}
                            try { printerSocket?.close() } catch (ex: Exception) {}
                            printerSocket = null
                            printerOutputStream = null
                            connectedAddress = null
                            success = false
                        }
                        runOnUiThread {
                            result.success(mapOf(
                                "success" to success,
                                "error" to errorMsg
                            ))
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun checkBtPermissions(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED
        } else {
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestBtPermissions() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(
                    Manifest.permission.BLUETOOTH_CONNECT,
                    Manifest.permission.BLUETOOTH_SCAN,
                    Manifest.permission.ACCESS_FINE_LOCATION
                ),
                BT_PERMISSION_REQ_CODE
            )
        } else {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(
                    Manifest.permission.BLUETOOTH,
                    Manifest.permission.BLUETOOTH_ADMIN,
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION
                ),
                BT_PERMISSION_REQ_CODE
            )
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_KIOSK, false)) {
            window.decorView.post {
                applyImmersiveFullScreen(true)
                try {
                    startLockTask()
                } catch (e: Exception) {}
            }
        }
    }

    override fun onResume() {
        super.onResume()
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_KIOSK, false)) {
            applyImmersiveFullScreen(true)
            try {
                startLockTask()
            } catch (e: Exception) {}
        }
    }

    override fun onPause() {
        super.onPause()
        blockExternalAppAccess()
    }

    override fun onStop() {
        super.onStop()
        blockExternalAppAccess()
    }

    private fun blockExternalAppAccess() {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_KIOSK, false)) {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            val isInteractive = pm?.isInteractive == true
            val isKeyguard = km?.isKeyguardLocked == true

            // If screen is on and keyguard is not active, user tried to open another app (e.g. Settings, Chrome)
            if (isInteractive && !isKeyguard) {
                val intent = Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
                startActivity(intent)
            }
        }
    }

    private fun collapseStatusBar() {
        try {
            val statusBarService = getSystemService("statusbar")
            val statusBarManager = Class.forName("android.app.StatusBarManager")
            val collapse = statusBarManager.getMethod("collapsePanels")
            collapse.invoke(statusBarService)
        } catch (e: Exception) {
            try {
                @Suppress("DEPRECATION")
                sendBroadcast(Intent(Intent.ACTION_CLOSE_SYSTEM_DIALOGS))
            } catch (e2: Exception) {}
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val isKiosk = prefs.getBoolean(KEY_KIOSK, false)
        if (isKiosk) {
            if (hasFocus) {
                applyImmersiveFullScreen(true)
                try {
                    startLockTask()
                } catch (e: Exception) {}
            } else {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                val isInteractive = pm?.isInteractive == true
                val isKeyguard = km?.isKeyguardLocked == true
                // If notification shade is pulled down while screen is on and unlocked:
                if (isInteractive && !isKeyguard) {
                    window.decorView.postDelayed({
                        val currentPm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                        val currentKm = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                        if (currentPm?.isInteractive == true && currentKm?.isKeyguardLocked == false) {
                            collapseStatusBar()
                            applyImmersiveFullScreen(true)
                        }
                    }, 150)
                }
            }
        }
    }

    private fun applyImmersiveFullScreen(enable: Boolean) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                window.setDecorFitsSystemWindows(!enable)
                val controller = window.insetsController
                if (controller != null) {
                    if (enable) {
                        controller.hide(WindowInsets.Type.systemBars())
                        controller.systemBarsBehavior =
                            WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    } else {
                        controller.show(WindowInsets.Type.systemBars())
                    }
                }
            }

            @Suppress("DEPRECATION")
            if (enable) {
                window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
                window.decorView.systemUiVisibility = (
                    View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
                )
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
                window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_VISIBLE
            }
        } catch (e: Exception) {
            android.util.Log.w("JayPharmaKiosk", "applyImmersiveFullScreen error: ${e.message}")
        }
    }

    private fun setKioskMode(enable: Boolean): Boolean {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putBoolean(KEY_KIOSK, enable).apply()

        // 1. Apply Full Screen Immersive Sticky immediately on UI thread
        runOnUiThread {
            applyImmersiveFullScreen(enable)
        }

        // 2. Enable or Disable Home Launcher component alias
        try {
            val component = ComponentName(this, "lk.jaypharma.jaypharma.KioskHomeLauncher")
            val state = if (enable) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            packageManager.setComponentEnabledSetting(component, state, PackageManager.DONT_KILL_APP)
        } catch (e: Exception) {
            e.printStackTrace()
        }

        // 3. Screen Pinning (Lock Task Mode) - Locks down bottom bar, recent apps, and notification panel completely
        try {
            if (enable) {
                startLockTask()
            } else {
                stopLockTask()
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }

        return true
    }

    private fun openHomeSettings() {
        try {
            val intent = Intent(Settings.ACTION_HOME_SETTINGS)
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        } catch (e: Exception) {
            try {
                val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)
                } else {
                    Intent(Settings.ACTION_SETTINGS)
                }
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
            } catch (e2: Exception) {
                try {
                    val intent = Intent(Settings.ACTION_SETTINGS)
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(intent)
                } catch (e3: Exception) {
                    e3.printStackTrace()
                }
            }
        }
    }
}
