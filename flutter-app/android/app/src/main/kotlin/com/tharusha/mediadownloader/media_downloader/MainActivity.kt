package com.tharusha.mediadownloader.media_downloader

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.os.Build
import android.os.CancellationSignal
import android.os.Environment
import android.os.Handler
import android.os.Looper
import java.nio.ByteBuffer
import com.yausername.aria2c.Aria2c
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "com.tharusha.mediadownloader/ytdlp"
        private const val PROGRESS_CHANNEL = "com.tharusha.mediadownloader/progress"
        private const val NOTIF_CHANNEL_ID = "velograb_downloads"
        private const val REQ_SNIFFER = 9041
        private const val REQ_POST_NOTIF = 9042
        private const val REQ_COOKIE_LOGIN = 9043
        private const val REQ_QR_SCAN = 9044
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var methodChannel: MethodChannel? = null
    private var btShareManager: BluetoothShareManager? = null
    private var progressSink: EventChannel.EventSink? = null
    @Volatile
    private var initialized = false
    private var sharedText: String? = null
    private var pendingSnifferResult: MethodChannel.Result? = null
    private var pendingCookieLoginResult: MethodChannel.Result? = null
    private var pendingQrResult: MethodChannel.Result? = null
    private val activeDownloadsCount = AtomicInteger(0)
    @Volatile
    private var lastProgressNotifMs = 0L

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        handleShareIntent(intent, deliverLive = false)
        ensureNotificationChannel()
        requestNotificationPermissionIfNeeded()
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val channel = NotificationChannel(
                NOTIF_CHANNEL_ID,
                "Download Notifications",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Alerts when VeloGrab finishes downloading a file"
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_POST_NOTIF)
            }
        }
    }

    private fun showDownloadCompletedNotification(title: String, body: String) {
        try {
            ensureNotificationChannel()
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val openIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pi = PendingIntent.getActivity(this, 0, openIntent, pendingFlags)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, NOTIF_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }

            val notification = builder
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(pi)
                .build()

            nm.notify((System.currentTimeMillis() % 100000).toInt(), notification)
        } catch (_: Throwable) {}
    }

    private fun updateForegroundProgress(title: String, subtext: String, progress: Int, indeterminate: Boolean) {
        try {
            val svcIntent = Intent(this, DownloadForegroundService::class.java).apply {
                action = DownloadForegroundService.ACTION_UPDATE
                putExtra(DownloadForegroundService.EXTRA_TITLE, title)
                putExtra(DownloadForegroundService.EXTRA_SUBTEXT, subtext)
                putExtra(DownloadForegroundService.EXTRA_PROGRESS, progress)
                putExtra(DownloadForegroundService.EXTRA_INDETERMINATE, indeterminate)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(svcIntent)
            } else {
                startService(svcIntent)
            }
        } catch (_: Throwable) {}
    }

    private fun stopForegroundProgress() {
        try {
            val svcIntent = Intent(this, DownloadForegroundService::class.java).apply {
                action = DownloadForegroundService.ACTION_STOP
            }
            startService(svcIntent)
        } catch (_: Throwable) {}
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent, deliverLive = true)
    }

    private fun handleShareIntent(intent: Intent?, deliverLive: Boolean) {
        if (intent?.action == Intent.ACTION_SEND && (intent.type == null || intent.type?.startsWith("text/") == true)) {
            val extraText = intent.getStringExtra(Intent.EXTRA_TEXT)
            val clipText = if (extraText.isNullOrBlank()) {
                intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(this)?.toString()
            } else {
                null
            }
            val text = extraText?.takeIf { it.isNotBlank() } ?: clipText
            if (!text.isNullOrBlank()) {
                if (deliverLive && methodChannel != null) {
                    mainHandler.post {
                        methodChannel?.invokeMethod("onSharedText", text)
                    }
                } else {
                    sharedText = text
                }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_SNIFFER) {
            val cb = pendingSnifferResult
            pendingSnifferResult = null
            if (resultCode == Activity.RESULT_OK) {
                val streamsJson = data?.getStringExtra(SnifferActivity.EXTRA_RESULT_STREAMS) ?: "[]"
                cb?.success(streamsJson)
            } else {
                cb?.success("[]")
            }
            return
        }
        if (requestCode == REQ_COOKIE_LOGIN) {
            val cb = pendingCookieLoginResult
            pendingCookieLoginResult = null
            if (resultCode == Activity.RESULT_OK) {
                val count = data?.getIntExtra(CookieLoginActivity.EXTRA_COOKIE_COUNT, 0) ?: 0
                cb?.success(mapOf("connected" to (count > 0), "cookieCount" to count))
            } else {
                cb?.success(mapOf("connected" to hasSavedCookies(), "cookieCount" to 0))
            }
            return
        }
        if (requestCode == REQ_QR_SCAN) {
            val cb = pendingQrResult
            pendingQrResult = null
            if (resultCode == Activity.RESULT_OK) {
                val scanned = data?.getStringExtra(QrScannerActivity.EXTRA_QR_RESULT)
                cb?.success(scanned)
            } else {
                cb?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun getCookiesFile(): File = File(filesDir, CookieLoginActivity.COOKIES_FILE_NAME)

    private fun hasSavedCookies(): Boolean {
        val f = getCookiesFile()
        if (!f.exists() || f.length() < 40L) return false
        return try {
            f.readLines().any { !it.startsWith("#") && it.contains("\t") }
        } catch (_: Throwable) {
            false
        }
    }

    private fun shouldAttachCookies(url: String): Boolean {
        val lower = url.lowercase()
        return lower.contains("instagram.com") ||
            lower.contains("instagr.am") ||
            lower.contains("ig.me") ||
            lower.contains("facebook.com") ||
            lower.contains("fb.watch") ||
            lower.contains("threads.net")
    }

    private fun ensureInitialized() {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            YoutubeDL.getInstance().init(applicationContext)
            try {
                FFmpeg.getInstance().init(applicationContext)
            } catch (_: Throwable) {}
            try {
                Aria2c.getInstance().init(applicationContext)
            } catch (_: Throwable) {}
            initialized = true
        }
    }

    private fun resolveDownloadDir(customDir: String?): File {
        if (!customDir.isNullOrBlank()) {
            try {
                val dir = File(customDir)
                if ((dir.exists() || dir.mkdirs()) && dir.canWrite()) return dir
            } catch (_: Throwable) {}
        }
        try {
            val publicDownloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            val target = File(publicDownloads, "VeloGrab")
            if ((target.exists() || target.mkdirs()) && target.canWrite()) {
                return target
            }
        } catch (_: Throwable) {}
        val appDownloads = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
        try {
            if (!appDownloads.exists()) appDownloads.mkdirs()
        } catch (_: Throwable) {}
        return appDownloads
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        btShareManager?.dispose()
        btShareManager = BluetoothShareManager(this, flutterEngine.dartExecutor.binaryMessenger)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PROGRESS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    progressSink = events
                }

                override fun onCancel(arguments: Any?) {
                    progressSink = null
                }
            })

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSharedText" -> {
                        val text = sharedText
                        sharedText = null
                        result.success(text)
                    }

                    "openSniffer" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.error("INVALID_URL", "URL is required", null)
                            return@setMethodCallHandler
                        }
                        pendingSnifferResult = result
                        val intent = Intent(this, SnifferActivity::class.java).apply {
                            putExtra(SnifferActivity.EXTRA_URL, url)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_SNIFFER)
                    }

                    "silentSniffHd" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.success("{}")
                            return@setMethodCallHandler
                        }
                        SilentHdSniffer.sniff(this, url) { json ->
                            result.success(json)
                        }
                    }

                    "openCookieLogin" -> {
                        val url = call.argument<String>("url") ?: "https://www.instagram.com/accounts/login/"
                        val title = call.argument<String>("title") ?: "Sign in to Instagram"
                        pendingCookieLoginResult = result
                        val intent = Intent(this, CookieLoginActivity::class.java).apply {
                            putExtra(CookieLoginActivity.EXTRA_URL, url)
                            putExtra(CookieLoginActivity.EXTRA_TITLE, title)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_COOKIE_LOGIN)
                    }

                    "getCookieStatus" -> {
                        result.success(hasSavedCookies())
                    }

                    "clearCookies" -> {
                        try {
                            val f = getCookiesFile()
                            if (f.exists()) f.delete()
                            android.webkit.CookieManager.getInstance().removeAllCookies(null)
                            android.webkit.CookieManager.getInstance().flush()
                        } catch (_: Throwable) {}
                        result.success(true)
                    }

                    "importCookiesFile" -> {
                        val sourcePath = call.argument<String>("path")
                        if (sourcePath.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val src = File(sourcePath)
                            if (!src.exists() || src.length() < 20L) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            val content = src.readText()
                            if (!content.contains("\t")) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            getCookiesFile().writeText(content)
                            result.success(hasSavedCookies())
                        } catch (_: Throwable) {
                            result.success(false)
                        }
                    }

                    "scanQrCode" -> {
                        pendingQrResult = result
                        try {
                            val intent = Intent(this, QrScannerActivity::class.java)
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_QR_SCAN)
                        } catch (e: Throwable) {
                            pendingQrResult = null
                            result.error("QR_SCAN_FAILED", e.message ?: e.toString(), null)
                        }
                    }

                    "scanMediaFile" -> {
                        val path = call.argument<String>("path")
                        if (!path.isNullOrBlank() && File(path).exists()) {
                            MediaScannerConnection.scanFile(
                                applicationContext,
                                arrayOf(path),
                                null,
                                null
                            )
                        }
                        result.success(true)
                    }

                    "init" -> {
                        scope.launch {
                            try {
                                ensureInitialized()
                                val ver = try {
                                    YoutubeDL.getInstance().version(applicationContext) ?: "bundled"
                                } catch (_: Throwable) {
                                    "bundled"
                                }
                                val defaultDir = resolveDownloadDir(null).absolutePath
                                withContext(Dispatchers.Main) {
                                    result.success(
                                        mapOf(
                                            "ready" to true,
                                            "version" to ver,
                                            "ffmpeg" to true,
                                            "defaultDir" to defaultDir,
                                        )
                                    )
                                }
                            } catch (e: Throwable) {
                                val detail = buildString {
                                    append(e::class.java.simpleName)
                                    append(": ")
                                    append(e.message ?: e.toString())
                                    e.cause?.let { c ->
                                        append(" (")
                                        append(c::class.java.simpleName)
                                        append(": ")
                                        append(c.message ?: c.toString())
                                        append(")")
                                    }
                                }
                                withContext(Dispatchers.Main) {
                                    result.error("INIT_FAILED", detail, null)
                                }
                            }
                        }
                    }

                    "updateYtDlp" -> {
                        val nightly = call.argument<Boolean>("nightly") ?: false
                        scope.launch {
                            try {
                                ensureInitialized()
                                val channel = if (nightly) {
                                    YoutubeDL.UpdateChannel.NIGHTLY
                                } else {
                                    YoutubeDL.UpdateChannel.STABLE
                                }
                                val status = YoutubeDL.getInstance().updateYoutubeDL(
                                    applicationContext,
                                    channel
                                )
                                val ver = YoutubeDL.getInstance().version(applicationContext) ?: "updated"
                                withContext(Dispatchers.Main) {
                                    result.success(
                                        mapOf(
                                            "status" to (status?.name ?: "DONE"),
                                            "version" to ver,
                                        )
                                    )
                                }
                            } catch (e: Throwable) {
                                withContext(Dispatchers.Main) {
                                    result.error("UPDATE_FAILED", e.message ?: e.toString(), null)
                                }
                            }
                        }
                    }

                    "extractInfo" -> {
                        val url = call.argument<String>("url")
                        val processId = call.argument<String>("processId") ?: "extract_${System.currentTimeMillis()}"
                        val referer = call.argument<String>("referer")
                        val userAgent = call.argument<String>("userAgent")
                        if (url.isNullOrBlank()) {
                            result.error("INVALID_URL", "URL is required", null)
                            return@setMethodCallHandler
                        }
                        scope.launch {
                            try {
                                ensureInitialized()
                                val request = YoutubeDLRequest(url).apply {
                                    addOption("--no-playlist")
                                    addOption("--skip-download")
                                    addOption("--no-warnings")
                                    addOption("--socket-timeout", "15")
                                    addOption("--retries", "2")
                                    addOption("--extractor-retries", "2")
                                    if (hasSavedCookies() && shouldAttachCookies(url)) {
                                        addOption("--cookies", getCookiesFile().absolutePath)
                                    }
                                    if (!referer.isNullOrBlank()) addOption("--referer", referer)
                                    if (!userAgent.isNullOrBlank()) addOption("--user-agent", userAgent)
                                    addOption("-J")
                                }
                                val response = YoutubeDL.getInstance().execute(request, processId, null)
                                withContext(Dispatchers.Main) {
                                    result.success(response.out)
                                }
                            } catch (e: Throwable) {
                                withContext(Dispatchers.Main) {
                                    result.error("EXTRACT_FAILED", e.message ?: e.toString(), null)
                                }
                            }
                        }
                    }

                    "extractPlaylist" -> {
                        val url = call.argument<String>("url")
                        val processId = call.argument<String>("processId") ?: "pl_${System.currentTimeMillis()}"
                        val maxItems = call.argument<Int>("maxItems") ?: 0
                        if (url.isNullOrBlank()) {
                            result.error("INVALID_URL", "URL is required", null)
                            return@setMethodCallHandler
                        }
                        scope.launch {
                            try {
                                ensureInitialized()
                                val request = YoutubeDLRequest(url).apply {
                                    addOption("--flat-playlist")
                                    if (maxItems > 0) {
                                        addOption("--playlist-end", maxItems.toString())
                                    }
                                    addOption("--skip-download")
                                    addOption("--no-warnings")
                                    addOption("--socket-timeout", "15")
                                    addOption("--retries", "1")
                                    addOption("--extractor-retries", "1")
                                    addOption("-J")
                                }
                                val response = YoutubeDL.getInstance().execute(request, processId, null)
                                withContext(Dispatchers.Main) {
                                    result.success(response.out)
                                }
                            } catch (e: Throwable) {
                                withContext(Dispatchers.Main) {
                                    result.error("PLAYLIST_FAILED", e.message ?: e.toString(), null)
                                }
                            }
                        }
                    }

                    "download" -> {
                        val processId = call.argument<String>("processId") ?: "dl_${System.currentTimeMillis()}"
                        val url = call.argument<String>("url") ?: ""
                        val title = call.argument<String>("title") ?: "Downloading media"
                        val outputDir = call.argument<String>("outputDir")
                        val fileName = call.argument<String>("fileName") ?: "media_${System.currentTimeMillis()}"
                        val formatSelector = call.argument<String>("formatSelector") ?: "best"
                        val isMp3 = call.argument<Boolean>("isMp3") ?: false
                        val mp3Bitrate = call.argument<Int>("mp3Bitrate") ?: 192
                        val remuxMp4 = call.argument<Boolean>("remuxMp4") ?: false
                        val mergeMp4 = call.argument<Boolean>("mergeMp4") ?: false
                        val referer = call.argument<String>("referer")
                        val userAgent = call.argument<String>("userAgent")
                        val speedLimit = call.argument<String>("speedLimit")
                        val embedMp3Metadata = call.argument<Boolean>("embedMp3Metadata") ?: true
                        val subtitleLang = call.argument<String>("subtitleLang") ?: ""
                        val embedSubtitles = call.argument<Boolean>("embedSubtitles") ?: false
                        val trimStartSec = call.argument<Int>("trimStartSec") ?: -1
                        val trimEndSec = call.argument<Int>("trimEndSec") ?: -1

                        if (url.isBlank()) {
                            result.error("INVALID_URL", "URL is required", null)
                            return@setMethodCallHandler
                        }

                        scope.launch {
                            activeDownloadsCount.incrementAndGet()
                            mainHandler.post {
                                updateForegroundProgress("Downloading • $title", "Connecting...", 0, true)
                            }
                            try {
                                ensureInitialized()
                                val dir = resolveDownloadDir(outputDir)
                                val outputTemplate = File(dir, "$fileName.%(ext)s").absolutePath

                                val request = YoutubeDLRequest(url).apply {
                                    addOption("--no-playlist")
                                    addOption("--continue")
                                    addOption("--no-mtime")
                                    addOption("--newline")
                                    addOption("--progress")
                                    addOption("-N", "4")
                                    addOption("--socket-timeout", "30")
                                    addOption("--retries", "10")
                                    addOption("--fragment-retries", "10")
                                    if (hasSavedCookies() && shouldAttachCookies(url)) {
                                        addOption("--cookies", getCookiesFile().absolutePath)
                                    }
                                    if (!speedLimit.isNullOrBlank()) addOption("--limit-rate", speedLimit)
                                    if (trimStartSec >= 0 && trimEndSec > trimStartSec) {
                                        fun fmtClock(sec: Int): String {
                                            val h = sec / 3600
                                            val m = (sec % 3600) / 60
                                            val s = sec % 60
                                            return String.format("%02d:%02d:%02d", h, m, s)
                                        }
                                        addOption("--download-sections", "*${fmtClock(trimStartSec)}-${fmtClock(trimEndSec)}")
                                        addOption("--force-keyframes-at-cuts")
                                    }
                                    if (!referer.isNullOrBlank()) addOption("--referer", referer)
                                    if (!userAgent.isNullOrBlank()) addOption("--user-agent", userAgent)
                                    if (isMp3) {
                                        addOption("-f", "bestaudio/best")
                                        addOption("-x")
                                        addOption("--audio-format", "mp3")
                                        addOption("--audio-quality", "${mp3Bitrate}K")
                                        if (embedMp3Metadata) {
                                            addOption("--add-metadata")
                                            addOption("--embed-thumbnail")
                                            addOption("--convert-thumbnails", "jpg")
                                        }
                                    } else {
                                        addOption("-f", formatSelector)
                                        if (mergeMp4) {
                                            addOption("--merge-output-format", "mp4")
                                        } else if (remuxMp4) {
                                            addOption("--remux-video", "mp4")
                                        }
                                        if (subtitleLang.isNotBlank()) {
                                            addOption("--write-subs")
                                            addOption("--write-auto-subs")
                                            addOption("--sub-langs", subtitleLang.trim())
                                            addOption("--convert-subs", "srt")
                                            if (embedSubtitles) {
                                                addOption("--embed-subs")
                                            }
                                        }
                                    }
                                    addOption("-o", outputTemplate)
                                }

                                YoutubeDL.getInstance().execute(request, processId) { progress, etaInSeconds, line ->
                                    val rawLine = line ?: ""
                                    val pctFromLine = Regex("""(\d+(?:\.\d+)?)%""").find(rawLine)?.groupValues?.getOrNull(1)?.toDoubleOrNull()
                                    val effectiveProgress = if (progress >= 0f) progress.toDouble() else (pctFromLine ?: -1.0)
                                    val now = System.currentTimeMillis()
                                    if (effectiveProgress >= 0.0 && now - lastProgressNotifMs >= 450L) {
                                        lastProgressNotifMs = now
                                        val pct = effectiveProgress.toInt().coerceIn(0, 100)
                                        val speedRegex = Regex("""at\s+([^\s]+/s)""")
                                        val speedStr = speedRegex.find(rawLine)?.groupValues?.getOrNull(1) ?: ""
                                        val etaStr = if (etaInSeconds >= 0) "${etaInSeconds}s left" else ""
                                        val parts = listOf("$pct%", speedStr, etaStr).filter { it.isNotBlank() }
                                        val activeCnt = activeDownloadsCount.get()
                                        val notifTitle = if (activeCnt > 1) "Downloading ($activeCnt active) • $title" else title
                                        mainHandler.post {
                                            updateForegroundProgress(notifTitle, parts.joinToString(" • "), pct, false)
                                        }
                                    }
                                    if (effectiveProgress >= 0.0 ||
                                        rawLine.startsWith("[Merger]") ||
                                        rawLine.startsWith("[ExtractAudio]") ||
                                        rawLine.startsWith("[VideoRemuxer]") ||
                                        rawLine.startsWith("[EmbedThumbnail]") ||
                                        rawLine.startsWith("[Metadata]")
                                    ) {
                                        mainHandler.post {
                                            progressSink?.success(
                                                mapOf(
                                                    "processId" to processId,
                                                    "progress" to effectiveProgress,
                                                    "eta" to etaInSeconds,
                                                    "line" to rawLine,
                                                )
                                            )
                                        }
                                    }
                                }

                                val finalPath = dir.listFiles()
                                    ?.filter {
                                        val lower = it.name.lowercase()
                                        it.isFile &&
                                            it.name.startsWith(fileName) &&
                                            !lower.endsWith(".srt") &&
                                            !lower.endsWith(".vtt") &&
                                            !lower.endsWith(".ass") &&
                                            !lower.endsWith(".part") &&
                                            !lower.endsWith(".ytdl") &&
                                            !lower.contains(".part-")
                                    }
                                    ?.maxByOrNull { it.lastModified() }
                                    ?.absolutePath
                                    ?: outputTemplate

                                val subtitlePath = if (subtitleLang.isNotBlank()) {
                                    dir.listFiles()
                                        ?.filter {
                                            val lower = it.name.lowercase()
                                            it.isFile &&
                                                it.name.startsWith(fileName) &&
                                                (lower.endsWith(".srt") || lower.endsWith(".vtt"))
                                        }
                                        ?.maxByOrNull { it.lastModified() }
                                        ?.absolutePath ?: ""
                                } else {
                                    ""
                                }

                                if (File(finalPath).exists()) {
                                    MediaScannerConnection.scanFile(
                                        applicationContext,
                                        arrayOf(finalPath),
                                        null,
                                        null
                                    )
                                }

                                withContext(Dispatchers.Main) {
                                    result.success(
                                        mapOf(
                                            "filePath" to finalPath,
                                            "fileSize" to (if (File(finalPath).exists()) File(finalPath).length() else 0L),
                                            "subtitlePath" to subtitlePath,
                                        )
                                    )
                                }
                            } catch (e: Throwable) {
                                withContext(Dispatchers.Main) {
                                    result.error("DOWNLOAD_FAILED", e.message ?: e.toString(), null)
                                }
                            } finally {
                                if (activeDownloadsCount.decrementAndGet() <= 0) {
                                    activeDownloadsCount.set(0)
                                    mainHandler.post { stopForegroundProgress() }
                                }
                            }
                        }
                    }

                    "cancel" -> {
                        val processId = call.argument<String>("processId")
                        if (!processId.isNullOrBlank()) {
                            YoutubeDL.getInstance().destroyProcessById(processId)
                        }
                        result.success(true)
                    }

                    "cleanupPartial" -> {
                        val outputDir = call.argument<String>("outputDir")
                        val fileName = call.argument<String>("fileName")
                        if (!fileName.isNullOrBlank()) {
                            scope.launch {
                                try {
                                    val dir = resolveDownloadDir(outputDir)
                                    dir.listFiles()?.forEach { f ->
                                        if (f.isFile && f.name.startsWith(fileName) &&
                                            (f.name.endsWith(".part") || f.name.endsWith(".ytdl") || f.name.contains(".part-"))
                                        ) {
                                            try { f.delete() } catch (_: Throwable) {}
                                        }
                                    }
                                } catch (_: Throwable) {}
                            }
                        }
                        result.success(true)
                    }

                    "showNotification" -> {
                        val title = call.argument<String>("title") ?: "Download Completed"
                        val body = call.argument<String>("body") ?: ""
                        showDownloadCompletedNotification(title, body)
                        result.success(true)
                    }

                    "canUseBiometrics" -> {
                        result.success(canAuthenticateWithBiometrics())
                    }

                    "authenticateBiometric" -> {
                        val reason = call.argument<String>("reason") ?: "Unlock Private Vault"
                        launchBiometricAuth(reason, result)
                    }

                    "downloadSubtitleOnly" -> {
                        val processId = call.argument<String>("processId") ?: "sub_${System.currentTimeMillis()}"
                        val url = call.argument<String>("url") ?: ""
                        val outputDir = call.argument<String>("outputDir")
                        val fileName = call.argument<String>("fileName") ?: "subtitle_${System.currentTimeMillis()}"
                        val subtitleLang = call.argument<String>("subtitleLang") ?: "en"
                        val referer = call.argument<String>("referer")
                        val userAgent = call.argument<String>("userAgent")

                        if (url.isBlank()) {
                            result.error("INVALID_URL", "URL is required", null)
                            return@setMethodCallHandler
                        }
                        scope.launch {
                            try {
                                ensureInitialized()
                                val dir = resolveDownloadDir(outputDir)
                                val outputTemplate = File(dir, "$fileName.%(ext)s").absolutePath
                                val request = YoutubeDLRequest(url).apply {
                                    addOption("--no-playlist")
                                    addOption("--skip-download")
                                    addOption("--write-subs")
                                    addOption("--write-auto-subs")
                                    addOption("--sub-langs", subtitleLang.trim())
                                    addOption("--convert-subs", "srt")
                                    if (hasSavedCookies() && shouldAttachCookies(url)) {
                                        addOption("--cookies", getCookiesFile().absolutePath)
                                    }
                                    if (!referer.isNullOrBlank()) addOption("--referer", referer)
                                    if (!userAgent.isNullOrBlank()) addOption("--user-agent", userAgent)
                                    addOption("-o", outputTemplate)
                                }
                                YoutubeDL.getInstance().execute(request, processId, null)
                                val subFile = dir.listFiles()
                                    ?.filter {
                                        val lower = it.name.lowercase()
                                        it.isFile &&
                                            it.name.startsWith(fileName) &&
                                            (lower.endsWith(".srt") || lower.endsWith(".vtt"))
                                    }
                                    ?.maxByOrNull { it.lastModified() }

                                if (subFile != null && subFile.exists()) {
                                    try {
                                        val content = subFile.readText(Charsets.UTF_8)
                                        if (!content.startsWith("\uFEFF")) {
                                            subFile.writeText("\uFEFF$content", Charsets.UTF_8)
                                        }
                                    } catch (_: Throwable) {}
                                }
                                withContext(Dispatchers.Main) {
                                    result.success(
                                        mapOf(
                                            "filePath" to (subFile?.absolutePath ?: ""),
                                            "fileSize" to (subFile?.length() ?: 0L),
                                        )
                                    )
                                }
                            } catch (e: Throwable) {
                                withContext(Dispatchers.Main) {
                                    result.error("SUBTITLE_FAILED", e.message ?: e.toString(), null)
                                }
                            }
                        }
                    }

                    "extractCompactAudio" -> {
                        val inputPath = call.argument<String>("inputPath") ?: ""
                        val outputPath = call.argument<String>("outputPath") ?: ""
                        if (inputPath.isBlank() || outputPath.isBlank()) {
                            result.success("")
                            return@setMethodCallHandler
                        }
                        scope.launch {
                            var extractor: MediaExtractor? = null
                            var muxer: MediaMuxer? = null
                            try {
                                val outFile = File(outputPath)
                                if (outFile.exists()) outFile.delete()
                                extractor = MediaExtractor()
                                extractor.setDataSource(inputPath)
                                var audioTrackIndex = -1
                                var audioFormat: MediaFormat? = null
                                for (i in 0 until extractor.trackCount) {
                                    val fmt = extractor.getTrackFormat(i)
                                    val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                                    if (mime.startsWith("audio/")) {
                                        audioTrackIndex = i
                                        audioFormat = fmt
                                        break
                                    }
                                }
                                if (audioTrackIndex < 0 || audioFormat == null) {
                                    withContext(Dispatchers.Main) { result.success("") }
                                    return@launch
                                }
                                extractor.selectTrack(audioTrackIndex)
                                muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                                val muxTrack = muxer.addTrack(audioFormat)
                                muxer.start()
                                val buf = ByteBuffer.allocate(512 * 1024)
                                val info = MediaCodec.BufferInfo()
                                while (true) {
                                    info.offset = 0
                                    info.size = extractor.readSampleData(buf, 0)
                                    if (info.size < 0) break
                                    info.presentationTimeUs = extractor.sampleTime
                                    info.flags = extractor.sampleFlags
                                    muxer.writeSampleData(muxTrack, buf, info)
                                    extractor.advance()
                                }
                                muxer.stop()
                                val ok = outFile.exists() && outFile.length() > 0L
                                withContext(Dispatchers.Main) {
                                    result.success(if (ok) outputPath else "")
                                }
                            } catch (_: Throwable) {
                                withContext(Dispatchers.Main) { result.success("") }
                            } finally {
                                try { muxer?.release() } catch (_: Throwable) {}
                                try { extractor?.release() } catch (_: Throwable) {}
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun canAuthenticateWithBiometrics(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val bm = getSystemService(BiometricManager::class.java) ?: return false
                val status = bm.canAuthenticate(
                    BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        BiometricManager.Authenticators.BIOMETRIC_WEAK
                )
                status == BiometricManager.BIOMETRIC_SUCCESS
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val bm = getSystemService(BiometricManager::class.java) ?: return false
                @Suppress("DEPRECATION")
                bm.canAuthenticate() == BiometricManager.BIOMETRIC_SUCCESS
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
            } else {
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun launchBiometricAuth(reason: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            result.success(false)
            return
        }
        try {
            var replied = false
            fun replyOnce(ok: Boolean) {
                if (!replied) {
                    replied = true
                    mainHandler.post { result.success(ok) }
                }
            }

            val builder = BiometricPrompt.Builder(this)
                .setTitle("Unlock Private Vault")
                .setSubtitle(reason)
                .setNegativeButton("Use PIN", mainExecutor) { _, _ ->
                    replyOnce(false)
                }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        BiometricManager.Authenticators.BIOMETRIC_WEAK
                )
            }

            val prompt = builder.build()
            val cancelSignal = CancellationSignal()
            prompt.authenticate(
                cancelSignal,
                mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult?) {
                        replyOnce(true)
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                        replyOnce(false)
                    }

                    override fun onAuthenticationFailed() {
                        // System prompt stays open for another finger/face retry
                    }
                }
            )
        } catch (_: Throwable) {
            result.success(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (btShareManager?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        btShareManager?.dispose()
        btShareManager = null
        scope.cancel()
        super.onDestroy()
    }
}
