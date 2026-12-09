package com.tharusha.mediadownloader.media_downloader

import android.annotation.SuppressLint
import android.app.Activity
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import org.json.JSONArray
import org.json.JSONObject
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Lightweight invisible Android Chromium WebView HD sniffer.
 * Used automatically on Android when yt-dlp lacks curl_cffi TLS impersonation
 * (e.g., Pornhub returning only 360p fallback) to capture real 720p/1080p HLS
 * manifests or mediaDefinitions JSON using Chromium's native TLS + JS engine.
 */
object SilentHdSniffer {
    private const val DESKTOP_UA =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private val M3U8_REGEX = Regex("""(\.m3u8(\?|$)|master\.m3u8|index\.m3u8|/hls/|/get_file/[^"'\s]*[?&]res=)""", RegexOption.IGNORE_CASE)
    private val IGNORE_REGEX = Regex(
        """(\.ts(\?|$)|\.m4s(\?|$)|\.jpg|\.jpeg|\.png|\.webp|\.gif|\.css|\.js(\?|$)|favicon|doubleclick|googlesyndication|analytics|preview|sprite|thumb)""",
        RegexOption.IGNORE_CASE
    )

    @SuppressLint("SetJavaScriptEnabled", "AddJavascriptInterface")
    fun sniff(
        activity: Activity,
        targetUrl: String,
        timeoutMs: Long = 13000L,
        onComplete: (String) -> Unit
    ) {
        val mainHandler = Handler(Looper.getMainLooper())
        mainHandler.post {
            val finished = AtomicBoolean(false)
            val seenUrls = Collections.synchronizedSet(LinkedHashSet<String>())
            val capturedStreams = Collections.synchronizedList(mutableListOf<JSONObject>())
            var pageTitle = ""
            var pageThumb = ""
            var webView: WebView? = null
            var container: ViewGroup? = null

            fun finishNow() {
                if (!finished.compareAndSet(false, true)) return
                mainHandler.post {
                    val cookie = try {
                        CookieManager.getInstance().getCookie(targetUrl) ?: ""
                    } catch (_: Throwable) {
                        ""
                    }
                    val resultObj = JSONObject().apply {
                        val arr = JSONArray()
                        synchronized(capturedStreams) {
                            capturedStreams.forEach { arr.put(it) }
                        }
                        put("streams", arr)
                        put("referer", targetUrl)
                        put("userAgent", DESKTOP_UA)
                        put("cookie", cookie)
                        put("title", pageTitle)
                        put("thumbnail", pageThumb)
                    }
                    try {
                        webView?.stopLoading()
                        webView?.loadUrl("about:blank")
                        webView?.removeJavascriptInterface("VeloSniff")
                        container?.removeView(webView)
                        webView?.destroy()
                    } catch (_: Throwable) {}
                    webView = null
                    onComplete(resultObj.toString())
                }
            }

            fun addStream(url: String, quality: String, isHls: Boolean, isMaster: Boolean) {
                val cleaned = url.trim()
                if (!cleaned.startsWith("http://") && !cleaned.startsWith("https://")) return
                if (!seenUrls.add(cleaned)) return
                val obj = JSONObject().apply {
                    put("url", cleaned)
                    put("quality", quality)
                    put("isHls", isHls)
                    put("isMaster", isMaster)
                }
                capturedStreams.add(obj)
            }

            try {
                val cm = CookieManager.getInstance()
                cm.setAcceptCookie(true)
                val host = Uri.parse(targetUrl).host?.lowercase().orEmpty()
                if (host.contains("pornhub")) {
                    cm.setCookie(targetUrl, "accessAgeDisclaimerPH=1; path=/")
                    cm.setCookie(targetUrl, "platform=pc; path=/")
                }

                val wv = WebView(activity)
                webView = wv
                wv.alpha = 0f
                wv.isClickable = false
                wv.isFocusable = false
                wv.visibility = View.INVISIBLE

                wv.settings.apply {
                    javaScriptEnabled = true
                    domStorageEnabled = true
                    mediaPlaybackRequiresUserGesture = false
                    mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                    userAgentString = DESKTOP_UA
                    loadsImagesAutomatically = false
                    blockNetworkImage = true
                }
                cm.setAcceptThirdPartyCookies(wv, true)

                val bridge = object {
                    @JavascriptInterface
                    fun reportMeta(title: String, thumb: String) {
                        if (title.isNotBlank()) pageTitle = title.trim()
                        if (thumb.startsWith("http")) pageThumb = thumb.trim()
                    }

                    @JavascriptInterface
                    fun reportStreams(jsonArrayStr: String) {
                        try {
                            val arr = JSONArray(jsonArrayStr)
                            var foundHd = false
                            for (i in 0 until arr.length()) {
                                val item = arr.optJSONObject(i) ?: continue
                                val u = item.optString("url", "").trim()
                                val q = item.optString("quality", "")
                                val hls = item.optBoolean("isHls", u.contains(".m3u8", ignoreCase = true))
                                val master = item.optBoolean("isMaster", u.contains("master.m3u8", ignoreCase = true))
                                if (u.startsWith("http")) {
                                    addStream(u, q, hls, master)
                                    val hNum = Regex("""(\d{3,4})""").find(q)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0
                                    if (hls || hNum >= 720) foundHd = true
                                }
                            }
                            if (foundHd) {
                                // Brief settle window so any companion streams also arrive
                                mainHandler.postDelayed({ finishNow() }, 450L)
                            }
                        } catch (_: Throwable) {}
                    }
                }
                wv.addJavascriptInterface(bridge, "VeloSniff")

                wv.webViewClient = object : WebViewClient() {
                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?
                    ): WebResourceResponse? {
                        val reqUrl = request?.url?.toString() ?: return null
                        if (!IGNORE_REGEX.containsMatchIn(reqUrl) && M3U8_REGEX.containsMatchIn(reqUrl)) {
                            val isMaster = reqUrl.contains("master", ignoreCase = true) ||
                                reqUrl.contains("playlist", ignoreCase = true) ||
                                !Regex("""(144|240|360|480|720|1080)p""").containsMatchIn(reqUrl)
                            addStream(reqUrl, "", isHls = true, isMaster = isMaster)
                            if (isMaster) {
                                mainHandler.postDelayed({ finishNow() }, 700L)
                            }
                        }
                        return null
                    }

                    override fun onPageFinished(view: WebView?, url: String?) {
                        super.onPageFinished(view, url)
                        // Extract Pornhub flashvars / get_media or generic <video> sources directly inside Chromium
                        val js = """
                            (async function() {
                              try {
                                // Dismiss age gate button if present
                                var enterBtn = document.querySelector('#modalWrapMTubes button, .ageDisclaimer button, [data-label="age_disclaimer_enter"]');
                                if (enterBtn) { try { enterBtn.click(); } catch(e) {} }

                                // Report page title & og:image in case yt-dlp failed completely
                                var ogTitle = (document.querySelector('meta[property="og:title"]') || {}).content || document.title || '';
                                var ogImg = (document.querySelector('meta[property="og:image"]') || {}).content || '';
                                if (window.VeloSniff && (ogTitle || ogImg)) {
                                  window.VeloSniff.reportMeta(String(ogTitle), String(ogImg));
                                }

                                var out = [];
                                var mediaUrls = [];
                                for (var k in window) {
                                  if (k && k.indexOf('flashvars_') === 0 && window[k] && Array.isArray(window[k].mediaDefinitions)) {
                                    var defs = window[k].mediaDefinitions;
                                    for (var i = 0; i < defs.length; i++) {
                                      var d = defs[i];
                                      if (!d || !d.videoUrl) continue;
                                      var vu = String(d.videoUrl);
                                      if (vu.indexOf('get_media') !== -1) {
                                        mediaUrls.push({ url: vu, format: String(d.format || '') });
                                      } else if (vu.indexOf('http') === 0) {
                                        out.push({
                                          url: vu,
                                          quality: Array.isArray(d.quality) ? '' : String(d.quality || ''),
                                          isHls: String(d.format || '').toLowerCase() === 'hls' || vu.indexOf('.m3u8') !== -1,
                                          isMaster: vu.indexOf('master.m3u8') !== -1 || Array.isArray(d.quality)
                                        });
                                      }
                                    }
                                  }
                                }

                                // Fetch get_media endpoints inside Chromium (carries full TLS + cookies!)
                                for (var m = 0; m < mediaUrls.length; m++) {
                                  try {
                                    var resp = await fetch(mediaUrls[m].url, { credentials: 'include' });
                                    if (resp && resp.ok) {
                                      var arr = await resp.json();
                                      if (Array.isArray(arr)) {
                                        for (var j = 0; j < arr.length; j++) {
                                          var it = arr[j];
                                          if (!it || !it.videoUrl) continue;
                                          var u = String(it.videoUrl);
                                          var q = Array.isArray(it.quality) ? '' : String(it.quality || '');
                                          var isHls = String(it.format || mediaUrls[m].format || '').toLowerCase() === 'hls' || u.indexOf('.m3u8') !== -1;
                                          out.push({
                                            url: u,
                                            quality: q,
                                            isHls: isHls,
                                            isMaster: u.indexOf('master.m3u8') !== -1 || Array.isArray(it.quality)
                                          });
                                        }
                                      }
                                    }
                                  } catch(e) {}
                                }

                                // Fallback: check any <video> or <source> tags (including type="application/x-mpegURL")
                                var vids = document.querySelectorAll('video, video source');
                                for (var v = 0; v < vids.length; v++) {
                                  var s = vids[v].src || vids[v].getAttribute('src') || '';
                                  var t = String(vids[v].getAttribute('type') || '').toLowerCase();
                                  var isHlsSource = s.indexOf('.m3u8') !== -1 || t.indexOf('mpegurl') !== -1;
                                  if (s && s.indexOf('http') === 0) {
                                    out.push({
                                      url: s,
                                      quality: '',
                                      isHls: isHlsSource,
                                      isMaster: isHlsSource
                                    });
                                  }
                                }

                                if (out.length > 0 && window.VeloSniff) {
                                  window.VeloSniff.reportStreams(JSON.stringify(out));
                                }
                              } catch(e) {}
                            })();
                        """.trimIndent()
                        view?.evaluateJavascript(js, null)
                    }
                }

                val decor = activity.window?.decorView as? ViewGroup
                if (decor != null) {
                    container = decor
                    decor.addView(wv, FrameLayout.LayoutParams(1, 1))
                }

                mainHandler.postDelayed({ finishNow() }, timeoutMs)
                wv.loadUrl(targetUrl)
            } catch (_: Throwable) {
                finishNow()
            }
        }
    }
}
