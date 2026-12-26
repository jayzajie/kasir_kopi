package com.example.kasir_kopi

import android.Manifest
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    private val spp = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    private val usbPermissionAction get() = "$packageName.USB_PERMISSION"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kopi_kita/device_settings")
            .setMethodCallHandler(::handlePrinterCall)
    }

    private fun handlePrinterCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openPrinterSettings" -> {
                val action = if (call.arguments as? String == "bluetooth") {
                    Settings.ACTION_BLUETOOTH_SETTINGS
                } else {
                    Settings.ACTION_PRINT_SETTINGS
                }
                startActivity(Intent(action))
                result.success(null)
            }
            "listBluetoothPrinters" -> listBluetoothPrinters(result)
            "listUsbPrinters" -> listUsbPrinters(result)
            "requestUsbPermission" -> requestUsbPermissionCall(call, result)
            "rawPrint" -> rawPrint(call, result)
            else -> result.notImplemented()
        }
    }

    private fun ensureBluetoothPermission(result: MethodChannel.Result): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            (checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED &&
                checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED)
        ) return true

        requestPermissions(
            arrayOf(
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.BLUETOOTH_SCAN,
            ),
            1001,
        )
        result.error("PERMISSION_REQUIRED", "Izinkan Perangkat di sekitar, lalu tekan Deteksi Ulang.", null)
        return false
    }

    @Suppress("DEPRECATION", "MissingPermission")
    private fun listBluetoothPrinters(result: MethodChannel.Result) {
        if (!ensureBluetoothPermission(result)) return
        val adapter = BluetoothAdapter.getDefaultAdapter()
        if (adapter == null) {
            result.error("NO_BLUETOOTH", "HP ini tidak memiliki Bluetooth.", null)
            return
        }
        if (!adapter.isEnabled) {
            result.error("BLUETOOTH_OFF", "Nyalakan Bluetooth terlebih dahulu.", null)
            return
        }
        result.success(adapter.bondedDevices.map { mapOf("name" to (it.name ?: it.address), "address" to it.address) })
    }

    private fun usbDeviceKey(device: UsbDevice): String = "${device.vendorId}:${device.productId}"

    private fun findPrinterEndpoint(device: UsbDevice): Pair<UsbInterface, UsbEndpoint>? {
        var fallback: Pair<UsbInterface, UsbEndpoint>? = null
        for (i in 0 until device.interfaceCount) {
            val usbInterface = device.getInterface(i)
            val cls = usbInterface.interfaceClass
            if (cls == UsbConstants.USB_CLASS_HUB ||
                cls == UsbConstants.USB_CLASS_HID ||
                cls == UsbConstants.USB_CLASS_MASS_STORAGE ||
                cls == UsbConstants.USB_CLASS_AUDIO ||
                cls == UsbConstants.USB_CLASS_VIDEO
            ) {
                continue
            }
            for (j in 0 until usbInterface.endpointCount) {
                val ep = usbInterface.getEndpoint(j)
                if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK &&
                    ep.direction == UsbConstants.USB_DIR_OUT
                ) {
                    if (cls == UsbConstants.USB_CLASS_PRINTER ||
                        device.deviceClass == UsbConstants.USB_CLASS_PRINTER
                    ) {
                        return Pair(usbInterface, ep)
                    }
                    if (fallback == null &&
                        (cls == UsbConstants.USB_CLASS_VENDOR_SPEC ||
                            cls == UsbConstants.USB_CLASS_CDC_DATA)
                    ) {
                        fallback = Pair(usbInterface, ep)
                    }
                }
            }
        }
        return fallback
    }

    private fun safeUsbDeviceName(device: UsbDevice): String {
        val vid = device.vendorId.toString(16).uppercase().padStart(4, '0')
        val pid = device.productId.toString(16).uppercase().padStart(4, '0')
        val product = try {
            device.productName?.trim()
        } catch (_: Exception) {
            null
        }
        val manufacturer = try {
            device.manufacturerName?.trim()
        } catch (_: Exception) {
            null
        }
        return when {
            !product.isNullOrEmpty() && !manufacturer.isNullOrEmpty() &&
                !product.contains(manufacturer, ignoreCase = true) -> "$manufacturer $product"
            !product.isNullOrEmpty() -> product
            !manufacturer.isNullOrEmpty() -> "$manufacturer USB Printer"
            else -> "USB Printer ($vid:$pid)"
        }
    }

    private fun listUsbPrinters(result: MethodChannel.Result) {
        val usbManager = getSystemService(Context.USB_SERVICE) as? UsbManager
        if (usbManager == null) {
            result.success(emptyList<Map<String, Any>>())
            return
        }
        val printers = mutableListOf<Map<String, Any>>()
        for (device in usbManager.deviceList.values) {
            if (findPrinterEndpoint(device) != null) {
                printers.add(
                    mapOf(
                        "id" to usbDeviceKey(device),
                        "name" to safeUsbDeviceName(device),
                        "hasPermission" to usbManager.hasPermission(device),
                    ),
                )
            }
        }
        result.success(printers)
    }

    private fun findUsbDeviceByKey(usbManager: UsbManager, rawKey: String): UsbDevice? {
        val key = rawKey.removePrefix("usb://")
        for (device in usbManager.deviceList.values) {
            if (usbDeviceKey(device) == key || device.deviceName == key) {
                return device
            }
        }
        // Fallback: if only one USB printer is currently plugged in, use it
        val candidates = usbManager.deviceList.values.filter { findPrinterEndpoint(it) != null }
        return if (candidates.size == 1) candidates.first() else null
    }

    private fun requestUsbPermissionSync(usbManager: UsbManager, device: UsbDevice): Boolean {
        if (usbManager.hasPermission(device)) return true

        val latch = CountDownLatch(1)
        val granted = AtomicBoolean(false)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != usbPermissionAction) return
                val extraGranted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                granted.set(extraGranted || usbManager.hasPermission(device))
                latch.countDown()
            }
        }

        val filter = IntentFilter(usbPermissionAction)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(receiver, filter)
        }

        try {
            val permissionIntent = Intent(usbPermissionAction).apply {
                setPackage(packageName)
            }
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pendingIntent = PendingIntent.getBroadcast(this, 0, permissionIntent, flags)
            runOnUiThread {
                usbManager.requestPermission(device, pendingIntent)
            }
            latch.await(20, TimeUnit.SECONDS)
        } finally {
            try {
                unregisterReceiver(receiver)
            } catch (_: Exception) {
            }
        }
        return granted.get() || usbManager.hasPermission(device)
    }

    private fun requestUsbPermissionCall(call: MethodCall, result: MethodChannel.Result) {
        val rawKey = call.arguments as? String
        val usbManager = getSystemService(Context.USB_SERVICE) as? UsbManager
        if (rawKey.isNullOrBlank() || usbManager == null) {
            result.success(false)
            return
        }
        val device = findUsbDeviceByKey(usbManager, rawKey)
        if (device == null) {
            result.success(false)
            return
        }
        if (usbManager.hasPermission(device)) {
            result.success(true)
            return
        }
        Thread {
            val ok = requestUsbPermissionSync(usbManager, device)
            runOnUiThread { result.success(ok) }
        }.start()
    }

    private fun rawPrint(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val target = args?.get("printerName") as? String
        val data = args?.get("data") as? ByteArray
        if (target.isNullOrBlank() || data == null || data.isEmpty()) {
            result.error("INVALID_ARGS", "Alamat printer atau data struk kosong.", null)
            return
        }

        if (target.startsWith("usb://")) {
            rawPrintUsb(target, data, result)
        } else {
            rawPrintBluetooth(target, data, result)
        }
    }

    private fun rawPrintUsb(target: String, data: ByteArray, result: MethodChannel.Result) {
        Thread {
            try {
                val usbManager = getSystemService(Context.USB_SERVICE) as? UsbManager
                    ?: throw IllegalStateException("USB Host tidak tersedia di perangkat ini.")
                val device = findUsbDeviceByKey(usbManager, target)
                    ?: throw IllegalStateException("Printer USB tidak ditemukan. Pastikan kabel OTG terpasang dan printer menyala.")
                if (!requestUsbPermissionSync(usbManager, device)) {
                    throw IllegalStateException("Izin akses USB ditolak.")
                }
                val (usbInterface, outEndpoint) = findPrinterEndpoint(device)
                    ?: throw IllegalStateException("Endpoint cetak USB printer tidak ditemukan.")

                val connection = usbManager.openDevice(device)
                    ?: throw IllegalStateException("Gagal membuka koneksi USB printer.")
                try {
                    if (!connection.claimInterface(usbInterface, true)) {
                        throw IllegalStateException("Gagal mengklaim interface USB printer.")
                    }
                    try {
                        var offset = 0
                        if (data.size >= 2 &&
                            data[0] == 0x1B.toByte() &&
                            data[1] == 0x40.toByte()
                        ) {
                            val initCmd = byteArrayOf(0x1B, 0x40)
                            val initWritten = connection.bulkTransfer(outEndpoint, initCmd, initCmd.size, 5000)
                            if (initWritten <= 0) {
                                throw IllegalStateException("Gagal mengirim perintah inisialisasi USB printer.")
                            }
                            Thread.sleep(120)
                            offset = 2
                        }
                        val chunkSize = 4096
                        while (offset < data.size) {
                            val len = minOf(chunkSize, data.size - offset)
                            val chunk = data.copyOfRange(offset, offset + len)
                            val written = connection.bulkTransfer(outEndpoint, chunk, len, 5000)
                            if (written <= 0) {
                                throw IllegalStateException("Gagal mengirim data ke printer USB (offset $offset).")
                            }
                            offset += written
                        }
                    } finally {
                        connection.releaseInterface(usbInterface)
                    }
                } finally {
                    connection.close()
                }
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error(
                        "USB_PRINT_FAILED",
                        "Gagal cetak via USB: ${error.message}",
                        null,
                    )
                }
            }
        }.start()
    }

    @Suppress("DEPRECATION", "MissingPermission")
    private fun rawPrintBluetooth(address: String, data: ByteArray, result: MethodChannel.Result) {
        if (!ensureBluetoothPermission(result)) return
        Thread {
            try {
                val adapter = BluetoothAdapter.getDefaultAdapter()
                    ?: throw IllegalStateException("Bluetooth tidak tersedia")
                adapter.cancelDiscovery()
                val device = adapter.getRemoteDevice(address)
                val socket = connect(device)
                socket.use {
                    val out = it.outputStream
                    // Tunggu bridge Bluetooth printer siap setelah RFCOMM connect
                    Thread.sleep(300)

                    // Kirim ESC @ (reset printer) terpisah dengan jeda agar MCU selesai reset
                    // sebelum header GS v 0 band pertama dikirim (mencegah teks acak di awal & akhir struk)
                    val initCmd = byteArrayOf(0x1B, 0x40)
                    out.write(initCmd)
                    out.flush()
                    Thread.sleep(150)
                    out.write(initCmd)
                    out.flush()
                    Thread.sleep(250)

                    var offset = 0
                    if (data.size >= 2 &&
                        data[0] == 0x1B.toByte() &&
                        data[1] == 0x40.toByte()
                    ) {
                        offset = 2
                    }
                    if (data.size >= offset + 3 &&
                        data[offset] == 0x1B.toByte() &&
                        data[offset + 1] == 0x61.toByte()
                    ) {
                        out.write(data, offset, 3)
                        out.flush()
                        Thread.sleep(50)
                        offset += 3
                    }

                    // Kirim data raster bertahap agar buffer printer Bluetooth tidak overflow
                    val chunkSize = 256
                    while (offset < data.size) {
                        val len = minOf(chunkSize, data.size - offset)
                        out.write(data, offset, len)
                        out.flush()
                        offset += len
                        if (offset < data.size) {
                            Thread.sleep(20)
                        }
                    }
                    // Beri jeda agar seluruh sisa data & feed kertas selesai diterima printer
                    Thread.sleep(800)
                }
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error(
                        "PRINT_FAILED",
                        "Gagal terhubung ke printer: ${error.message}",
                        null,
                    )
                }
            }
        }.start()
    }

    @Suppress("MissingPermission")
    private fun connect(device: BluetoothDevice): android.bluetooth.BluetoothSocket {
        val secure = device.createRfcommSocketToServiceRecord(spp)
        try {
            secure.connect()
            return secure
        } catch (_: Exception) {
            secure.close()
            return device.createInsecureRfcommSocketToServiceRecord(spp).apply { connect() }
        }
    }
}
