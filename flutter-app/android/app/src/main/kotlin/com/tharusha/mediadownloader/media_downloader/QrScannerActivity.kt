package com.tharusha.mediadownloader.media_downloader

import android.Manifest
import android.animation.ValueAnimator
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.animation.LinearInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.ResultPoint
import com.journeyapps.barcodescanner.BarcodeCallback
import com.journeyapps.barcodescanner.BarcodeResult
import com.journeyapps.barcodescanner.BarcodeView
import com.journeyapps.barcodescanner.DefaultDecoderFactory

/**
 * Portrait-locked modern QR scanner for VeloGrab Mobile with a dark frosted viewfinder,
 * glowing rounded corner brackets, smooth animated scan laser, and flashlight toggle.
 */
class QrScannerActivity : Activity() {
    companion object {
        const val EXTRA_QR_RESULT = "velograb_qr_result"
        private const val REQ_CAMERA = 9055
    }

    private lateinit var barcodeView: BarcodeView
    private lateinit var overlayView: QrViewfinderOverlay
    private lateinit var torchBtn: TextView
    private var torchEnabled = false
    private var scanFinished = false

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
    private fun dpf(value: Float): Float = value * resources.displayMetrics.density

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Full-bleed edge-to-edge dark scanner look
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.statusBarColor = Color.parseColor("#CC050814")
        window.navigationBarColor = Color.parseColor("#CC050814")

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.parseColor("#050814"))
        }

        // 1. Live camera preview (QR-only decoder for instant recognition)
        barcodeView = BarcodeView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
            decoderFactory = DefaultDecoderFactory(listOf(BarcodeFormat.QR_CODE))
            cameraSettings.isAutoFocusEnabled = true
        }
        root.addView(barcodeView)

        // 2. Darkened viewfinder overlay with centered rounded cutout, glowing corners & animated laser
        overlayView = QrViewfinderOverlay(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        }
        root.addView(overlayView)

        // 3. Top Header Bar (Close + Title + Torch toggle)
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(18), dp(44), dp(18), dp(14))
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP
            )
        }

        val closeBtn = createCircleButton("✕") {
            setResult(RESULT_CANCELED)
            finish()
        }
        topBar.addView(closeBtn)

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        val titleText = TextView(this).apply {
            text = "Scan VeloGrab QR"
            setTextColor(Color.WHITE)
            textSize = 17f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
        }
        val subText = TextView(this).apply {
            text = "Video Links & Local Wi-Fi Beam"
            setTextColor(Color.parseColor("#94A3B8"))
            textSize = 12f
            gravity = Gravity.CENTER
        }
        titleCol.addView(titleText)
        titleCol.addView(subText)
        topBar.addView(titleCol)

        torchBtn = createCircleButton("⚡") {
            toggleTorch()
        }
        topBar.addView(torchBtn)
        root.addView(topBar)

        // 4. Bottom Instruction Pill
        val bottomWrap = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(24), dp(12), dp(24), dp(42))
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM
            )
        }

        val hintPill = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(20), dp(14), dp(20), dp(14))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#CC0C1326"))
                cornerRadius = dpf(20f)
                setStroke(dp(1), Color.parseColor("#4438BDF8"))
            }
        }
        val primaryHint = TextView(this).apply {
            text = "Place the QR code inside the frame"
            setTextColor(Color.WHITE)
            textSize = 14f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
        }
        val secondaryHint = TextView(this).apply {
            text = "Hold phone upright — detects automatically"
            setTextColor(Color.parseColor("#38BDF8"))
            textSize = 12f
            setPadding(0, dp(4), 0, 0)
            gravity = Gravity.CENTER
        }
        hintPill.addView(primaryHint)
        hintPill.addView(secondaryHint)
        bottomWrap.addView(hintPill)
        root.addView(bottomWrap)

        setContentView(root)

        if (hasCameraPermission()) {
            startDecoding()
        } else {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                requestPermissions(arrayOf(Manifest.permission.CAMERA), REQ_CAMERA)
            }
        }
    }

    private fun createCircleButton(label: String, onClick: () -> Unit): TextView {
        return TextView(this).apply {
            text = label
            setTextColor(Color.WHITE)
            textSize = 18f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#AA0F172A"))
                setStroke(dp(1), Color.parseColor("#33FFFFFF"))
            }
            setOnClickListener { onClick() }
        }
    }

    private fun toggleTorch() {
        torchEnabled = !torchEnabled
        try {
            barcodeView.setTorch(torchEnabled)
        } catch (_: Throwable) {}
        torchBtn.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(
                if (torchEnabled) Color.parseColor("#DD06B6D4")
                else Color.parseColor("#AA0F172A")
            )
            setStroke(
                dp(1),
                if (torchEnabled) Color.parseColor("#FF67E8F9")
                else Color.parseColor("#33FFFFFF")
            )
        }
    }

    private fun hasCameraPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun startDecoding() {
        barcodeView.decodeSingle(object : BarcodeCallback {
            override fun barcodeResult(result: BarcodeResult?) {
                val text = result?.text?.trim()
                if (scanFinished || text.isNullOrEmpty()) return
                scanFinished = true
                overlayView.markDetected()
                vibrateSuccess()

                barcodeView.postDelayed({
                    val data = Intent().apply {
                        putExtra(EXTRA_QR_RESULT, text)
                    }
                    setResult(RESULT_OK, data)
                    finish()
                }, 140)
            }

            override fun possibleResultPoints(resultPoints: MutableList<ResultPoint>?) {}
        })
    }

    private fun vibrateSuccess() {
        try {
            @Suppress("DEPRECATION")
            val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(45, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(45)
            }
        } catch (_: Throwable) {}
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CAMERA) {
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                startDecoding()
                barcodeView.resume()
            } else {
                setResult(RESULT_CANCELED)
                finish()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (hasCameraPermission()) {
            barcodeView.resume()
        }
        overlayView.startAnimation()
    }

    override fun onPause() {
        overlayView.stopAnimation()
        barcodeView.pause()
        super.onPause()
    }
}

/**
 * Custom Canvas viewfinder: dark scrim with a clear rounded-square cutout,
 * glowing cyan/indigo corner brackets, and a smooth animated scan line.
 */
private class QrViewfinderOverlay(context: Context) : View(context) {
    private val density = context.resources.displayMetrics.density
    private fun dpf(v: Float) = v * density

    private val scrimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.parseColor("#B8050814")
    }
    private val clearPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
    }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dpf(1.2f)
        color = Color.parseColor("#44FFFFFF")
    }
    private val cornerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dpf(4.2f)
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        color = Color.parseColor("#38BDF8")
    }
    private val laserPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
    }
    private val frameRect = RectF()
    private val cornerPath = Path()
    private var scanFraction = 0f
    private var detected = false

    private val animator = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 2100L
        repeatCount = ValueAnimator.INFINITE
        repeatMode = ValueAnimator.REVERSE
        interpolator = LinearInterpolator()
        addUpdateListener {
            scanFraction = it.animatedValue as Float
            invalidate()
        }
    }

    init {
        setLayerType(LAYER_TYPE_SOFTWARE, null)
    }

    fun startAnimation() {
        if (!animator.isStarted) animator.start()
    }

    fun stopAnimation() {
        animator.cancel()
    }

    fun markDetected() {
        detected = true
        cornerPaint.color = Color.parseColor("#10B981")
        animator.cancel()
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return

        // Centered square viewfinder (~68% of screen width, capped cleanly)
        val boxSize = (w * 0.68f).coerceIn(dpf(220f), dpf(295f))
        val left = (w - boxSize) / 2f
        val top = (h - boxSize) / 2f - dpf(16f)
        frameRect.set(left, top, left + boxSize, top + boxSize)
        val radius = dpf(24f)

        // 1. Dark translucent scrim + transparent rounded square window
        canvas.drawRect(0f, 0f, w, h, scrimPaint)
        canvas.drawRoundRect(frameRect, radius, radius, clearPaint)
        canvas.drawRoundRect(frameRect, radius, radius, borderPaint)

        // 2. Smooth animated cyan/indigo scan beam inside frame
        if (!detected) {
            val pad = dpf(16f)
            val laserY = frameRect.top + pad + (frameRect.height() - pad * 2f) * scanFraction
            laserPaint.shader = LinearGradient(
                frameRect.left + pad,
                laserY,
                frameRect.right - pad,
                laserY,
                intArrayOf(
                    Color.TRANSPARENT,
                    Color.parseColor("#EE38BDF8"),
                    Color.parseColor("#FF818CF8"),
                    Color.parseColor("#EE38BDF8"),
                    Color.TRANSPARENT
                ),
                floatArrayOf(0f, 0.22f, 0.5f, 0.78f, 1f),
                Shader.TileMode.CLAMP
            )
            val beamHalf = dpf(2.2f)
            canvas.drawRoundRect(
                frameRect.left + pad,
                laserY - beamHalf,
                frameRect.right - pad,
                laserY + beamHalf,
                beamHalf,
                beamHalf,
                laserPaint
            )
        }

        // 3. Glowing rounded corner brackets
        val arm = dpf(30f)
        val r = radius
        cornerPaint.shader = if (detected) {
            null
        } else {
            LinearGradient(
                frameRect.left,
                frameRect.top,
                frameRect.right,
                frameRect.bottom,
                Color.parseColor("#38BDF8"),
                Color.parseColor("#818CF8"),
                Shader.TileMode.CLAMP
            )
        }

        // Top-left
        cornerPath.reset()
        cornerPath.moveTo(frameRect.left, frameRect.top + arm)
        cornerPath.lineTo(frameRect.left, frameRect.top + r)
        cornerPath.quadTo(frameRect.left, frameRect.top, frameRect.left + r, frameRect.top)
        cornerPath.lineTo(frameRect.left + arm, frameRect.top)
        canvas.drawPath(cornerPath, cornerPaint)

        // Top-right
        cornerPath.reset()
        cornerPath.moveTo(frameRect.right - arm, frameRect.top)
        cornerPath.lineTo(frameRect.right - r, frameRect.top)
        cornerPath.quadTo(frameRect.right, frameRect.top, frameRect.right, frameRect.top + r)
        cornerPath.lineTo(frameRect.right, frameRect.top + arm)
        canvas.drawPath(cornerPath, cornerPaint)

        // Bottom-left
        cornerPath.reset()
        cornerPath.moveTo(frameRect.left, frameRect.bottom - arm)
        cornerPath.lineTo(frameRect.left, frameRect.bottom - r)
        cornerPath.quadTo(frameRect.left, frameRect.bottom, frameRect.left + r, frameRect.bottom)
        cornerPath.lineTo(frameRect.left + arm, frameRect.bottom)
        canvas.drawPath(cornerPath, cornerPaint)

        // Bottom-right
        cornerPath.reset()
        cornerPath.moveTo(frameRect.right - arm, frameRect.bottom)
        cornerPath.lineTo(frameRect.right - r, frameRect.bottom)
        cornerPath.quadTo(frameRect.right, frameRect.bottom, frameRect.right, frameRect.bottom - r)
        cornerPath.lineTo(frameRect.right, frameRect.bottom - arm)
        canvas.drawPath(cornerPath, cornerPaint)
    }
}
