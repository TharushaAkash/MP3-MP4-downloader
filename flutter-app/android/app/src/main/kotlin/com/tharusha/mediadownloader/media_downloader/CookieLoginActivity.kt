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
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import java.io.File

/**
 * In-app Android WebView login screen for capturing Instagram (and social) session cookies
 * locally into a standard Netscape cookies.txt file for yt-dlp.
 * Credentials and cookies NEVER leave the user's device.
 */
class CookieLoginActivity : Activity() {
    companion object {
        const val EXTRA_URL = "cookie_login_url"
        const val EXTRA_TITLE = "cookie_login_title"
        const val EXTRA_COOKIE_COUNT = "cookie_count"
        const val COOKIES_FILE_NAME = "velograb_cookies.txt"

        private val COOKIE_DOMAINS = listOf(
            "https://www.instagram.com" to ".instagram.com",
            "https://instagram.com" to ".instagram.com",
            "https://i.instagram.com" to ".instagram.com",
            "https://www.facebook.com" to ".facebook.com",
            "https://m.facebook.com" to ".facebook.com"
        )
    }

    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val targetUrl = intent.getStringExtra(EXTRA_URL)?.takeIf { it.isNotBlank() }
            ?: "https://www.instagram.com/accounts/login/"
        val screenTitle = intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }
            ?: "Sign in to Instagram"

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#070B14"))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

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
            text = screenTitle
            setTextColor(Color.WHITE)
            textSize = 15f
            setTypeface(null, android.graphics.Typeface.BOLD)
        }
        val subTxt = TextView(this).apply {
            text = "Log in below, then tap Save & Done (saved locally only)"
            setTextColor(Color.parseColor("#94A3B8"))
            textSize = 11.5f
        }
        titleCol.addView(titleTxt)
        titleCol.addView(subTxt)

        val saveBtn = Button(this).apply {
            text = "Save & Done"
            setTextColor(Color.BLACK)
            textSize = 12.5f
            setTypeface(null, android.graphics.Typeface.BOLD)
            setPadding(dp(14), dp(8), dp(14), dp(8))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#10B981"))
                cornerRadius = dp(10).toFloat()
            }
            setOnClickListener {
                val count = exportCookiesToFile()
                val res = Intent().apply {
                    putExtra(EXTRA_COOKIE_COUNT, count)
                }
                setResult(RESULT_OK, res)
                finish()
            }
        }

        topBar.addView(closeBtn)
        topBar.addView(titleCol)
        topBar.addView(saveBtn)

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(3))
            max = 100
        }

        webView = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
            }
        }

        val cm = CookieManager.getInstance()
        cm.setAcceptCookie(true)
        cm.setAcceptThirdPartyCookies(webView, true)

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar.progress = newProgress
                progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
            }
        }
        webView.webViewClient = WebViewClient()

        root.addView(topBar)
        root.addView(progressBar)
        root.addView(webView)
        setContentView(root)

        webView.loadUrl(targetUrl)
    }

    private fun exportCookiesToFile(): Int {
        val cm = CookieManager.getInstance()
        cm.flush()

        val seen = LinkedHashSet<String>()
        val lines = mutableListOf("# Netscape HTTP Cookie File", "# Generated locally by VeloGrab")
        val expiry = (System.currentTimeMillis() / 1000L) + 60L * 60L * 24L * 365L

        for ((url, domain) in COOKIE_DOMAINS) {
            val rawCookie = cm.getCookie(url) ?: continue
            for (pair in rawCookie.split(";")) {
                val idx = pair.indexOf('=')
                if (idx <= 0) continue
                val name = pair.substring(0, idx).trim()
                val value = pair.substring(idx + 1).trim()
                if (name.isEmpty()) continue
                val key = "$domain|$name"
                if (!seen.add(key)) continue
                lines.add("$domain\tTRUE\t/\tTRUE\t$expiry\t$name\t$value")
            }
        }

        val outFile = File(filesDir, COOKIES_FILE_NAME)
        outFile.writeText(lines.joinToString("\n") + "\n")
        return seen.size
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics
        ).toInt()

    override fun onDestroy() {
        try {
            webView.destroy()
        } catch (_: Throwable) {}
        super.onDestroy()
    }
}
