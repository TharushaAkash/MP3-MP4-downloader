package com.tharusha.mediadownloader.media_downloader

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class BluetoothShareManager(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.tharusha.mediadownloader/bt_share"
        const val REQ_BT_PERMISSIONS = 9045
        private val SERVICE_UUID: UUID = UUID.fromString("8e3d5a91-4b2c-4f6d-9c1e-7a2f5b8d0e41")
        private const val SERVICE_NAME = "VeloShare Quick Radar"
        private const val MAX_HEADER_BYTES = 512 * 1024
        private const val CHUNK_SIZE = 64 * 1024
    }

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newCachedThreadPool()
    private val pendingApprovals = ConcurrentHashMap<String, CompletableFuture<Boolean>>()

    @Volatile
    private var serverSocket: BluetoothServerSocket? = null
    @Volatile
    private var serverRunning = false
    @Volatile
    private var serverOutputDir = ""

    private var pendingPermAction: (() -> Unit)? = null
    private var pendingPermResult: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
    }

    private fun getAdapter(): BluetoothAdapter? {
        return try {
            val mgr = activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            mgr?.adapter
        } catch (_: Throwable) {
            null
        }
    }

    private fun requiredPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_ADVERTISE,
            )
        } else {
            emptyArray()
        }
    }

    private fun hasBluetoothPermissions(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        return requiredPermissions().all {
            activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun ensurePermissions(result: MethodChannel.Result, action: () -> Unit) {
        if (hasBluetoothPermissions()) {
            action()
            return
        }
        pendingPermAction = action
        pendingPermResult = result
        activity.requestPermissions(requiredPermissions(), REQ_BT_PERMISSIONS)
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_BT_PERMISSIONS) return false
        val action = pendingPermAction
        val res = pendingPermResult
        pendingPermAction = null
        pendingPermResult = null
        val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        if (granted) {
            action?.invoke()
        } else {
            res?.error("BT_PERMISSION_DENIED", "Bluetooth permission was denied by the user.", null)
        }
        return true
    }

    @SuppressLint("MissingPermission")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> {
                val adapter = getAdapter()
                val supported = adapter != null
                val enabled = try { adapter?.isEnabled == true } catch (_: Throwable) { false }
                val name = try {
                    if (hasBluetoothPermissions() && enabled) adapter?.name ?: Build.MODEL else Build.MODEL
                } catch (_: Throwable) {
                    Build.MODEL
                }
                result.success(
                    mapOf(
                        "supported" to supported,
                        "enabled" to enabled,
                        "name" to name,
                    )
                )
            }

            "scanDevices" -> {
                ensurePermissions(result) {
                    executor.execute {
                        try {
                            val adapter = getAdapter()
                            if (adapter == null) {
                                postError(result, "BT_NOT_SUPPORTED", "Bluetooth is not supported on this device.")
                                return@execute
                            }
                            if (!adapter.isEnabled) {
                                postError(result, "BT_DISABLED", "Bluetooth is turned off. Please enable Bluetooth.")
                                return@execute
                            }
                            val devices = mutableListOf<Map<String, Any>>()
                            val bonded = adapter.bondedDevices ?: emptySet()
                            for (dev in bonded) {
                                val major = try { dev.bluetoothClass?.majorDeviceClass ?: 0 } catch (_: Throwable) { 0 }
                                val plat = when (major) {
                                    BluetoothClass.Device.Major.COMPUTER -> "windows"
                                    BluetoothClass.Device.Major.PHONE -> "android"
                                    else -> "other"
                                }
                                devices.add(
                                    mapOf(
                                        "name" to (dev.name ?: dev.address ?: "Bluetooth Device"),
                                        "address" to (dev.address ?: ""),
                                        "platform" to plat,
                                        "paired" to true,
                                    )
                                )
                            }
                            postSuccess(result, devices)
                        } catch (e: Throwable) {
                            postError(result, "BT_SCAN_ERROR", e.message ?: "Bluetooth scan failed")
                        }
                    }
                }
            }

            "startServer" -> {
                val outDir = call.argument<String>("outputDir") ?: ""
                if (outDir.isBlank()) {
                    result.error("INVALID_DIR", "Output directory is required.", null)
                    return
                }
                ensurePermissions(result) {
                    executor.execute {
                        try {
                            val adapter = getAdapter()
                            if (adapter == null) {
                                postError(result, "BT_NOT_SUPPORTED", "Bluetooth is not supported on this device.")
                                return@execute
                            }
                            if (!adapter.isEnabled) {
                                postError(result, "BT_DISABLED", "Bluetooth is turned off. Turn on Bluetooth to receive offline.")
                                return@execute
                            }
                            stopServerInternal()
                            val dir = File(outDir)
                            if (!dir.exists()) dir.mkdirs()
                            serverOutputDir = outDir
                            val srv = adapter.listenUsingRfcommWithServiceRecord(SERVICE_NAME, SERVICE_UUID)
                            serverSocket = srv
                            serverRunning = true
                            startAcceptLoop(srv)
                            postSuccess(result, true)
                        } catch (e: Throwable) {
                            postError(result, "BT_SERVER_ERROR", e.message ?: "Failed to start Bluetooth receiver")
                        }
                    }
                }
            }

            "stopServer" -> {
                executor.execute {
                    stopServerInternal()
                    postSuccess(result, true)
                }
            }

            "respondIncoming" -> {
                val requestId = call.argument<String>("requestId") ?: ""
                val accepted = call.argument<Boolean>("accepted") == true
                pendingApprovals.remove(requestId)?.complete(accepted)
                result.success(true)
            }

            "sendFiles" -> {
                val address = call.argument<String>("address") ?: ""
                val senderName = call.argument<String>("senderName") ?: Build.MODEL
                val senderPlatform = call.argument<String>("senderPlatform") ?: "android"
                val pin = call.argument<String>("pin") ?: "0000"
                val paths = call.argument<List<String>>("filePaths") ?: emptyList()
                ensurePermissions(result) {
                    executor.execute {
                        sendFilesInternal(address, senderName, senderPlatform, pin, paths, result)
                    }
                }
            }

            "sendClipboard" -> {
                val address = call.argument<String>("address") ?: ""
                val senderName = call.argument<String>("senderName") ?: Build.MODEL
                val senderPlatform = call.argument<String>("senderPlatform") ?: "android"
                val pin = call.argument<String>("pin") ?: "0000"
                val text = call.argument<String>("text") ?: ""
                ensurePermissions(result) {
                    executor.execute {
                        sendClipboardInternal(address, senderName, senderPlatform, pin, text, result)
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun startAcceptLoop(srv: BluetoothServerSocket) {
        executor.execute {
            while (serverRunning) {
                val client: BluetoothSocket = try {
                    srv.accept()
                } catch (_: Throwable) {
                    break
                }
                executor.execute { handleIncomingClient(client) }
            }
        }
    }

    private fun handleIncomingClient(socket: BluetoothSocket) {
        try {
            val dis = DataInputStream(BufferedInputStream(socket.inputStream, CHUNK_SIZE))
            val dos = DataOutputStream(BufferedOutputStream(socket.outputStream, CHUNK_SIZE))

            val headerJson = readJsonFrame(dis)
            val kind = headerJson.optString("kind", "files")
            val senderName = headerJson.optString("senderName", "Bluetooth Device")
            val senderPlatform = headerJson.optString("senderPlatform", "other")
            val pin = headerJson.optString("pin", "0000")

            val filesArr = headerJson.optJSONArray("files") ?: JSONArray()
            val fileNames = mutableListOf<String>()
            val fileSizes = mutableListOf<Long>()
            var totalBytes = 0L
            for (i in 0 until filesArr.length()) {
                val obj = filesArr.optJSONObject(i) ?: continue
                val nm = sanitizeFileName(obj.optString("name", "file_$i.bin"))
                val sz = obj.optLong("size", 0L).coerceAtLeast(0L)
                fileNames.add(nm)
                fileSizes.add(sz)
                totalBytes += sz
            }

            val clipText = headerJson.optString("text", "")
            val reqId = "bt_req_${System.currentTimeMillis()}"
            val future = CompletableFuture<Boolean>()
            pendingApprovals[reqId] = future

            mainHandler.post {
                channel.invokeMethod(
                    "onBtIncomingRequest",
                    mapOf(
                        "requestId" to reqId,
                        "senderName" to senderName,
                        "senderPlatform" to senderPlatform,
                        "kind" to kind,
                        "pin" to pin,
                        "fileNames" to fileNames,
                        "totalBytes" to totalBytes,
                        "clipboardPreview" to if (clipText.length > 100) "${clipText.take(100)}..." else clipText,
                    )
                )
            }

            val accepted = try {
                future.get(60, TimeUnit.SECONDS)
            } catch (_: Throwable) {
                pendingApprovals.remove(reqId)
                false
            }

            val resp = JSONObject().put("accepted", accepted)
            if (!accepted) {
                resp.put("reason", "Declined by user")
            }
            writeJsonFrame(dos, resp)
            if (!accepted) return

            if (kind == "clipboard") {
                writeJsonFrame(dos, JSONObject().put("done", true))
                mainHandler.post {
                    channel.invokeMethod(
                        "onBtReceived",
                        mapOf("kind" to "clipboard", "text" to clipText)
                    )
                }
                return
            }

            val outDir = File(serverOutputDir)
            if (!outDir.exists()) outDir.mkdirs()

            val buf = ByteArray(CHUNK_SIZE)
            var totalReceived = 0L
            val startMs = System.currentTimeMillis()
            var lastEmit = 0L

            for (i in fileNames.indices) {
                val safeName = fileNames[i]
                val expected = fileSizes[i]
                val outFile = resolveUniqueFile(outDir, safeName)
                var remaining = expected
                FileOutputStream(outFile).use { fos ->
                    while (remaining > 0L) {
                        val toRead = minOf(buf.size.toLong(), remaining).toInt()
                        val n = dis.read(buf, 0, toRead)
                        if (n <= 0) throw IllegalStateException("Bluetooth stream ended early while receiving $safeName")
                        fos.write(buf, 0, n)
                        remaining -= n
                        totalReceived += n
                        val now = System.currentTimeMillis()
                        if (now - lastEmit >= 160) {
                            lastEmit = now
                            val sec = ((now - startMs).coerceAtLeast(50)) / 1000.0
                            emitProgress(
                                active = true,
                                label = "Receiving $safeName (Bluetooth)...",
                                bytesTransferred = totalReceived,
                                totalBytes = totalBytes,
                                bytesPerSecond = totalReceived / sec,
                                completedFiles = i,
                                totalFiles = fileNames.size,
                            )
                        }
                    }
                    fos.flush()
                }
                mainHandler.post {
                    channel.invokeMethod(
                        "onBtReceived",
                        mapOf(
                            "kind" to "file",
                            "filePath" to outFile.absolutePath,
                            "sizeBytes" to expected,
                        )
                    )
                }
            }

            val sec = ((System.currentTimeMillis() - startMs).coerceAtLeast(50)) / 1000.0
            emitProgress(
                active = false,
                label = "Received ${fileNames.size} file(s) via Bluetooth",
                bytesTransferred = totalReceived,
                totalBytes = totalBytes,
                bytesPerSecond = totalReceived / sec,
                completedFiles = fileNames.size,
                totalFiles = fileNames.size,
            )
            writeJsonFrame(dos, JSONObject().put("done", true))
        } catch (e: Throwable) {
            mainHandler.post {
                channel.invokeMethod("onBtError", mapOf("message" to (e.message ?: "Bluetooth receive failed")))
            }
        } finally {
            try { socket.close() } catch (_: Throwable) {}
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectRfcomm(adapter: BluetoothAdapter, address: String): BluetoothSocket {
        if (!adapter.isEnabled) {
            throw IllegalStateException("Bluetooth is turned off.")
        }
        try { adapter.cancelDiscovery() } catch (_: Throwable) {}
        val device: BluetoothDevice = adapter.getRemoteDevice(address)
        return try {
            val s = device.createRfcommSocketToServiceRecord(SERVICE_UUID)
            s.connect()
            s
        } catch (firstErr: Throwable) {
            val s2 = device.createInsecureRfcommSocketToServiceRecord(SERVICE_UUID)
            try {
                s2.connect()
                s2
            } catch (_: Throwable) {
                try { s2.close() } catch (_: Throwable) {}
                throw firstErr
            }
        }
    }

    private fun sendFilesInternal(
        address: String,
        senderName: String,
        senderPlatform: String,
        pin: String,
        filePaths: List<String>,
        result: MethodChannel.Result,
    ) {
        val adapter = getAdapter()
        if (adapter == null) {
            postError(result, "BT_NOT_SUPPORTED", "Bluetooth is not supported on this device.")
            return
        }
        val files = filePaths.map { File(it) }.filter { it.exists() && it.isFile }
        if (files.isEmpty()) {
            postError(result, "NO_FILES", "No valid files selected.")
            return
        }

        val totalBytes = files.sumOf { it.length() }
        var socket: BluetoothSocket? = null
        try {
            emitProgress(
                active = true,
                label = "Connecting via Bluetooth (PIN $pin)...",
                bytesTransferred = 0,
                totalBytes = totalBytes,
                bytesPerSecond = 0.0,
                completedFiles = 0,
                totalFiles = files.size,
            )
            socket = connectRfcomm(adapter, address)
            val dos = DataOutputStream(BufferedOutputStream(socket.outputStream, CHUNK_SIZE))
            val dis = DataInputStream(BufferedInputStream(socket.inputStream, CHUNK_SIZE))

            val filesJson = JSONArray()
            for (f in files) {
                filesJson.put(JSONObject().put("name", f.name).put("size", f.length()))
            }
            val header = JSONObject()
                .put("v", 1)
                .put("kind", "files")
                .put("senderName", senderName)
                .put("senderPlatform", senderPlatform)
                .put("pin", pin)
                .put("files", filesJson)

            emitProgress(
                active = true,
                label = "Waiting for receiver to accept (PIN $pin)...",
                bytesTransferred = 0,
                totalBytes = totalBytes,
                bytesPerSecond = 0.0,
                completedFiles = 0,
                totalFiles = files.size,
            )
            writeJsonFrame(dos, header)

            val consent = readJsonFrame(dis)
            if (!consent.optBoolean("accepted", false)) {
                val reason = consent.optString("reason", "Transfer was declined by receiver.")
                emitProgress(false, reason, 0, totalBytes, 0.0, 0, files.size)
                postError(result, "BT_DECLINED", reason)
                return
            }

            val buf = ByteArray(CHUNK_SIZE)
            var sentTotal = 0L
            val startMs = System.currentTimeMillis()
            var lastEmit = 0L

            for ((idx, f) in files.withIndex()) {
                FileInputStream(f).use { fis ->
                    while (true) {
                        val n = fis.read(buf)
                        if (n <= 0) break
                        dos.write(buf, 0, n)
                        sentTotal += n
                        val now = System.currentTimeMillis()
                        if (now - lastEmit >= 160) {
                            lastEmit = now
                            val sec = ((now - startMs).coerceAtLeast(50)) / 1000.0
                            emitProgress(
                                active = true,
                                label = "Sending ${f.name} (${idx + 1}/${files.size}) via Bluetooth...",
                                bytesTransferred = sentTotal,
                                totalBytes = totalBytes,
                                bytesPerSecond = sentTotal / sec,
                                completedFiles = idx,
                                totalFiles = files.size,
                            )
                        }
                    }
                }
                dos.flush()
            }

            try { readJsonFrame(dis) } catch (_: Throwable) {}

            val sec = ((System.currentTimeMillis() - startMs).coerceAtLeast(50)) / 1000.0
            emitProgress(
                active = false,
                label = "Sent ${files.size} file(s) via Bluetooth",
                bytesTransferred = sentTotal,
                totalBytes = totalBytes,
                bytesPerSecond = sentTotal / sec,
                completedFiles = files.size,
                totalFiles = files.size,
            )
            postSuccess(result, true)
        } catch (e: Throwable) {
            emitProgress(false, "Bluetooth transfer failed", 0, totalBytes, 0.0, 0, files.size)
            postError(result, "BT_SEND_ERROR", e.message ?: "Bluetooth connection failed")
        } finally {
            try { socket?.close() } catch (_: Throwable) {}
        }
    }

    private fun sendClipboardInternal(
        address: String,
        senderName: String,
        senderPlatform: String,
        pin: String,
        text: String,
        result: MethodChannel.Result,
    ) {
        val adapter = getAdapter()
        if (adapter == null) {
            postError(result, "BT_NOT_SUPPORTED", "Bluetooth is not supported on this device.")
            return
        }
        var socket: BluetoothSocket? = null
        try {
            socket = connectRfcomm(adapter, address)
            val dos = DataOutputStream(BufferedOutputStream(socket.outputStream, 8192))
            val dis = DataInputStream(BufferedInputStream(socket.inputStream, 8192))

            val header = JSONObject()
                .put("v", 1)
                .put("kind", "clipboard")
                .put("senderName", senderName)
                .put("senderPlatform", senderPlatform)
                .put("pin", pin)
                .put("text", text)
            writeJsonFrame(dos, header)

            val consent = readJsonFrame(dis)
            if (!consent.optBoolean("accepted", false)) {
                postError(result, "BT_DECLINED", consent.optString("reason", "Transfer declined by user"))
                return
            }
            try { readJsonFrame(dis) } catch (_: Throwable) {}
            postSuccess(result, true)
        } catch (e: Throwable) {
            postError(result, "BT_SEND_ERROR", e.message ?: "Bluetooth clipboard send failed")
        } finally {
            try { socket?.close() } catch (_: Throwable) {}
        }
    }

    private fun readJsonFrame(dis: DataInputStream): JSONObject {
        val len = dis.readInt()
        if (len <= 0 || len > MAX_HEADER_BYTES) {
            throw IllegalStateException("Invalid Bluetooth frame length: $len")
        }
        val bytes = ByteArray(len)
        dis.readFully(bytes)
        return JSONObject(String(bytes, Charsets.UTF_8))
    }

    private fun writeJsonFrame(dos: DataOutputStream, json: JSONObject) {
        val bytes = json.toString().toByteArray(Charsets.UTF_8)
        dos.writeInt(bytes.size)
        dos.write(bytes)
        dos.flush()
    }

    private fun sanitizeFileName(raw: String): String {
        val base = File(raw).name.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1F]"), "_").trim()
        return if (base.isEmpty() || base == "." || base == "..") {
            "VeloShare_${System.currentTimeMillis()}.bin"
        } else {
            base
        }
    }

    private fun resolveUniqueFile(dir: File, safeName: String): File {
        var candidate = File(dir, safeName)
        if (!candidate.exists()) return candidate
        val dot = safeName.lastIndexOf('.')
        val stem = if (dot > 0) safeName.substring(0, dot) else safeName
        val ext = if (dot > 0) safeName.substring(dot) else ""
        for (i in 1..999) {
            candidate = File(dir, "$stem ($i)$ext")
            if (!candidate.exists()) return candidate
        }
        return File(dir, "${stem}_${System.currentTimeMillis()}$ext")
    }

    private fun emitProgress(
        active: Boolean,
        label: String,
        bytesTransferred: Long,
        totalBytes: Long,
        bytesPerSecond: Double,
        completedFiles: Int,
        totalFiles: Int,
    ) {
        mainHandler.post {
            channel.invokeMethod(
                "onBtProgress",
                mapOf(
                    "active" to active,
                    "label" to label,
                    "bytesTransferred" to bytesTransferred,
                    "totalBytes" to totalBytes,
                    "bytesPerSecond" to bytesPerSecond,
                    "completedFiles" to completedFiles,
                    "totalFiles" to totalFiles,
                )
            )
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }

    private fun stopServerInternal() {
        serverRunning = false
        for (f in pendingApprovals.values) {
            f.complete(false)
        }
        pendingApprovals.clear()
        try { serverSocket?.close() } catch (_: Throwable) {}
        serverSocket = null
    }

    fun dispose() {
        stopServerInternal()
        executor.shutdownNow()
    }
}
