package com.tharusha.mediadownloader.media_downloader

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.util.Collections

/**
 * Built-in Android WebView HD Stream Sniffer.
 * Loads any video page in a real browser engine so the site's own JS decrypts stream URLs,
 * intercepts outgoing .m3u8 / .mpd / .mp4 / .webm network requests + Referer/User-Agent headers,
 * and returns the captured streams back to Flutter for yt-dlp HD extraction.
 */
class SnifferActivity : Activity() {
    companion object {
        const val EXTRA_URL = "sniffer_url"
        const val EXTRA_RESULT_STREAMS = "sniffer_streams"
        private val STREAM_REGEX = Regex(
            """(\.m3u8(\?|$)|\.mpd(\?|$)|\.mp4(\?|$)|\.webm(\?|$)|/hls/|master\.m3u8|playlist\.m3u8)""",
            RegexOption.IGNORE_CASE
        )
        private val IGNORE_REGEX = Regex(
            """(\.ts(\?|$)|\.m4s(\?|$)|\.jpg|\.jpeg|\.png|\.webp|\.gif|\.css|\.js(\?|$)|favicon|doubleclick|googlesyndication|analytics)""",
            RegexOption.IGNORE_CASE
        )
    }

    private lateinit var webView: WebView
    private lateinit var countBadge: TextView
    private lateinit var useBtn: Button
    private lateinit var progressBar: ProgressBar

    private val capturedUrls = Collections.synchronizedSet(LinkedHashSet<String>())
    private val capturedItems = Collections.synchronizedList(mutableListOf<JSONObject>())
    private var currentPageUrl: String = ""
    private var userAgentString: String = ""

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val initialUrl = intent.getStringExtra(EXTRA_URL)?.trim().orEmpty()
        currentPageUrl = initialUrl

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#070B14"))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

        // Top toolbar
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#0F1629"))
            setPadding(dp(12), dp(36), dp(12), dp(12))
        }

        val closeBtn = Button(this).apply {
            text = "✕"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.TRANSPARENT)
            textSize = 16f
            setOnClickListener {
                setResult(RESULT_CANCELED)
                finish()
            }
        }

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(6)
                marginEnd = dp(8)
            }
        }
        val titleTxt = TextView(this).apply {
            text = "HD Stream Sniffer"
            setTextColor(Color.WHITE)
            textSize = 15f
            setTypeface(null, android.graphics.Typeface.BOLD)
        }
        val subTxt = TextView(this).apply {
            text = "Play the video below — HD streams are detected automatically"
            setTextColor(Color.parseColor("#94A3B8"))
            textSize = 11.5f
        }
        titleCol.addView(titleTxt)
        titleCol.addView(subTxt)

        topBar.addView(closeBtn)
        topBar.addView(titleCol)
        root.addView(topBar)

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(3))
        }
        root.addView(progressBar)

        // WebView container
        val webContainer = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
        }
        webView = WebView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            settings.useWideViewPort = true
            settings.loadWithOverviewMode = true
            userAgentString = settings.userAgentString
        }
        webContainer.addView(webView)
        root.addView(webContainer)

        // Bottom captured streams action bar
        val bottomBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#0F1629"))
            setPadding(dp(14), dp(12), dp(14), dp(16))
        }

        countBadge = TextView(this).apply {
            text = "Listening for HD streams..."
            setTextColor(Color.parseColor("#94A3B8"))
            textSize = 13f
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        useBtn = Button(this).apply {
            text = "Use Detected (0)"
            isEnabled = false
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                cornerRadius = dp(10).toFloat()
                setColor(Color.parseColor("#6366F1"))
            }
            alpha = 0.45f
            setPadding(dp(16), dp(8), dp(16), dp(8))
            setOnClickListener { returnCapturedStreams() }
        }

        bottomBar.addView(countBadge)
        bottomBar.addView(useBtn)
        root.addView(bottomBar)

        setContentView(root)

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress >= 100) View.INVISIBLE else View.VISIBLE
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                val u = request?.url?.toString()?.lowercase() ?: return true
                return !(u.startsWith("http://") || u.startsWith("https://"))
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                if (!url.isNullOrBlank()) currentPageUrl = url
            }

            override fun shouldInterceptRequest(
                view: WebView?,
                request: WebResourceRequest?
            ): WebResourceResponse? {
                val reqUrl = request?.url?.toString() ?: return null
                maybeCaptureStream(reqUrl, request.requestHeaders)
                return super.shouldInterceptRequest(view, request)
            }
        }

        if (initialUrl.isNotEmpty()) {
            webView.loadUrl(initialUrl)
        }
    }

    private fun maybeCaptureStream(url: String, headers: Map<String, String>?) {
        if (!url.startsWith("http://") && !url.startsWith("https://")) return
        if (IGNORE_REGEX.containsMatchIn(url)) return
        if (!STREAM_REGEX.containsMatchIn(url)) return

        if (!capturedUrls.add(url)) return

        val isHls = url.contains(".m3u8", ignoreCase = true) || url.contains("/hls/", ignoreCase = true)
        val isDash = url.contains(".mpd", ignoreCase = true)
        val kind = when {
            isHls -> "HLS (m3u8)"
            isDash -> "DASH (mpd)"
            url.contains(".webm", ignoreCase = true) -> "WebM"
            else -> "MP4"
        }

        val referer = headers?.entries?.firstOrNull { it.key.equals("referer", ignoreCase = true) }?.value
            ?: currentPageUrl
        val ua = headers?.entries?.firstOrNull { it.key.equals("user-agent", ignoreCase = true) }?.value
            ?: userAgentString
        val cookie = try {
            CookieManager.getInstance().getCookie(url) ?: ""
        } catch (_: Throwable) {
            ""
        }

        val obj = JSONObject().apply {
            put("url", url)
            put("kind", kind)
            put("referer", referer)
            put("userAgent", ua)
            put("cookie", cookie)
            put("isMaster", url.contains("master", ignoreCase = true) || url.contains("playlist", ignoreCase = true) || isHls)
        }

        synchronized(capturedItems) {
            if (isHls) capturedItems.add(0, obj) else capturedItems.add(obj)
        }

        runOnUiThread {
            val count = capturedItems.size
            countBadge.text = "Found $count stream${if (count == 1) "" else "s"} ($kind)"
            countBadge.setTextColor(Color.parseColor("#10B981"))
            useBtn.text = "Extract HD ($count)"
            useBtn.isEnabled = true
            useBtn.alpha = 1.0f
        }
    }

    private fun returnCapturedStreams() {
        val arr = JSONArray()
        synchronized(capturedItems) {
            for (item in capturedItems) arr.put(item)
        }
        val out = Intent().apply {
            putExtra(EXTRA_RESULT_STREAMS, arr.toString())
        }
        setResult(RESULT_OK, out)
        finish()
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics).toInt()

    override fun onDestroy() {
        webView.stopLoading()
        webView.destroy()
        super.onDestroy()
    }
}
