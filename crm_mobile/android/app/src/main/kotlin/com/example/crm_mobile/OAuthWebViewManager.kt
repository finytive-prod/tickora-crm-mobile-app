package com.tickora.crm

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.http.SslError
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.net.Uri
import android.util.Log
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.animation.LinearInterpolator
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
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

object OAuthWebViewManager {
    private const val TAG = "OAuthWebViewManager"
    private const val LOADER_TIMEOUT_MS = 15_000L
    private const val PAGE_TIMEOUT_MS = 45_000L
    private var activeDialog: Dialog? = null
    private var activeActivity: Activity? = null
    private val handler = Handler(Looper.getMainLooper())
    @Volatile
    private var isPrewarmed = false

    fun prewarm(context: Context) {
        if (isPrewarmed) return
        isPrewarmed = true
        try {
            val startMs = System.currentTimeMillis()
            WebSettings.getDefaultUserAgent(context.applicationContext)
            CookieManager.getInstance()
            Log.d(TAG, "WebView prewarmed in ${System.currentTimeMillis() - startMs}ms")
        } catch (e: Exception) {
            isPrewarmed = false
            Log.w(TAG, "WebView prewarm skipped: ${e.message}")
        }
    }

    fun clearCookies() {
        val runClear = {
            try {
                val cm = CookieManager.getInstance()
                cm.removeAllCookies(null)
                cm.flush()
                Log.d(TAG, "WebView cookies cleared")
            } catch (e: Exception) {
                Log.w(TAG, "Error clearing WebView cookies: ${e.message}")
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            runClear()
        } else {
            handler.post { runClear() }
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    fun open(
        activity: Activity,
        url: String,
        redirectUri: String,
        onComplete: (callbackUrl: String?) -> Unit,
        onFailure: (code: String) -> Unit
    ) {
        activity.runOnUiThread {
            val openStartMs = System.currentTimeMillis()
            var resultDelivered = false
            fun complete(value: String?) {
                if (resultDelivered) return
                resultDelivered = true
                onComplete(value)
            }
            fun failure(code: String) {
                if (resultDelivered) return
                resultDelivered = true
                onFailure(code)
            }
            try {
                if (activity.isFinishing || activity.isDestroyed) {
                    failure("AUTH_ACTIVITY_UNAVAILABLE")
                    return@runOnUiThread
                }
                activeDialog?.dismiss()
                activeDialog = null

                val dialog = Dialog(activity, android.R.style.Theme_DeviceDefault_Light_NoActionBar_Fullscreen)
                dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
                activeDialog = dialog
                activeActivity = activity

                // Root fullscreen container
                val rootLayout = FrameLayout(activity).apply {
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT
                    )
                    setBackgroundColor(0xFFFFFFFF.toInt())
                }

                // In-App WebView (full screen without top bar)
                val webView = WebView(activity).apply {
                    layoutParams = FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT
                    )
                }

                // Thin progress bar indicator at the top edge
                val progressBar = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply {
                    layoutParams = FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        dpToPx(activity, 3)
                    ).apply {
                        gravity = Gravity.TOP
                    }
                    max = 100
                    progress = 0
                }

                // Custom Orbit Loader Overlay View
                val loadingContainer = LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER
                    layoutParams = FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT
                    )
                    setBackgroundColor(0xFFFFFFFF.toInt())
                }

                val loaderSizePx = dpToPx(activity, 128)
                val loaderView = OrbitLoaderView(activity, 64f).apply {
                    layoutParams = LinearLayout.LayoutParams(loaderSizePx, loaderSizePx)
                }
                val loaderText = TextView(activity).apply {
                    text = "Loading secure login..."
                    textSize = 15f
                    setTextColor(0xFF1E293B.toInt())
                    typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                    gravity = Gravity.CENTER
                    setPadding(dpToPx(activity, 24), dpToPx(activity, 12), dpToPx(activity, 24), 0)
                }
                loadingContainer.addView(loaderView)
                loadingContainer.addView(loaderText)

                // Error & Retry Overlay View
                val errorContainer = LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER
                    visibility = View.GONE
                    setPadding(dpToPx(activity, 32), dpToPx(activity, 32), dpToPx(activity, 32), dpToPx(activity, 32))
                    layoutParams = FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT
                    )
                    setBackgroundColor(0xFFFFFFFF.toInt())
                }
                val errorTitle = TextView(activity).apply {
                    text = "Unable to open login page"
                    textSize = 18f
                    setTextColor(0xFF0F172A.toInt())
                    typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                    gravity = Gravity.CENTER
                }
                val errorDetail = TextView(activity).apply {
                    text = "Please check your internet connection and try again."
                    textSize = 14f
                    setTextColor(0xFF64748B.toInt())
                    gravity = Gravity.CENTER
                    setPadding(0, dpToPx(activity, 8), 0, dpToPx(activity, 20))
                }
                val retryBtn = Button(activity).apply {
                    text = "Retry"
                    setTextColor(Color.WHITE)
                    textSize = 14f
                    isAllCaps = false
                    background = GradientDrawable().apply {
                        setColor(0xFF6954DE.toInt())
                        cornerRadius = dpToPx(activity, 10).toFloat()
                    }
                    setPadding(dpToPx(activity, 28), dpToPx(activity, 12), dpToPx(activity, 28), dpToPx(activity, 12))
                }
                errorContainer.addView(errorTitle)
                errorContainer.addView(errorDetail)
                errorContainer.addView(retryBtn)

                // Always-accessible top-right Cancel pill button
                val closeBtn = TextView(activity).apply {
                    text = "Cancel"
                    textSize = 13f
                    setTextColor(0xFF475569.toInt())
                    typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                    background = GradientDrawable().apply {
                        setColor(0xFFF1F5F9.toInt())
                        cornerRadius = dpToPx(activity, 16).toFloat()
                    }
                    setPadding(dpToPx(activity, 14), dpToPx(activity, 7), dpToPx(activity, 14), dpToPx(activity, 7))
                    layoutParams = FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        ViewGroup.LayoutParams.WRAP_CONTENT
                    ).apply {
                        gravity = Gravity.TOP or Gravity.END
                        topMargin = dpToPx(activity, 40)
                        marginEnd = dpToPx(activity, 16)
                    }
                    setOnClickListener { dialog.dismiss() }
                }

                rootLayout.addView(webView)
                rootLayout.addView(progressBar)
                rootLayout.addView(loadingContainer)
                rootLayout.addView(errorContainer)
                rootLayout.addView(closeBtn)

                webView.settings.apply {
                    javaScriptEnabled = true
                    domStorageEnabled = true
                    databaseEnabled = true
                    useWideViewPort = true
                    loadWithOverviewMode = true
                    cacheMode = WebSettings.LOAD_DEFAULT
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                        mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
                    }
                }

                val mainHandler = Handler(Looper.getMainLooper())
                var loaderTimeoutRunnable: Runnable? = null
                var pageCommitted = false
                var loadErrorOccurred = false
                var renderProcessDied = false

                fun hideLoader() {
                    loaderTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
                    loaderView.stop()
                    loadingContainer.animate().cancel()
                    loadingContainer.alpha = 1f
                    loadingContainer.visibility = View.GONE
                    progressBar.visibility = View.GONE
                }

                fun showLoader() {
                    errorContainer.visibility = View.GONE
                    loadingContainer.animate().cancel()
                    loadingContainer.alpha = 1f
                    loadingContainer.visibility = View.VISIBLE
                    loaderView.start()
                }

                fun showError(message: String) {
                    loadErrorOccurred = true
                    hideLoader()
                    errorDetail.text = message
                    errorContainer.visibility = View.VISIBLE
                }

                var hasIntercepted = false
                var pageTimeout: Runnable? = null

                fun failPage(code: String) {
                    if (hasIntercepted) return
                    hasIntercepted = true
                    loaderTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
                    pageTimeout?.let { handler.removeCallbacks(it) }
                    try {
                        dialog.dismiss()
                    } finally {
                        failure(code)
                    }
                }
                pageTimeout = Runnable { failPage("AUTH_PAGE_TIMEOUT") }

                loaderTimeoutRunnable = Runnable {
                    if (loadingContainer.visibility == View.VISIBLE && !pageCommitted) {
                        Log.w(TAG, "Loader timeout (${LOADER_TIMEOUT_MS}ms); progress=${webView.progress}")
                        if (webView.progress >= 35) {
                            hideLoader()
                        } else {
                            showError("Taking longer than expected to reach the login server. Check your connection and tap Retry.")
                        }
                    }
                }

                retryBtn.setOnClickListener {
                    if (renderProcessDied) {
                        dialog.dismiss()
                        return@setOnClickListener
                    }
                    loadErrorOccurred = false
                    pageCommitted = false
                    showLoader()
                    loaderTimeoutRunnable?.let {
                        mainHandler.removeCallbacks(it)
                        mainHandler.postDelayed(it, LOADER_TIMEOUT_MS)
                    }
                    pageTimeout?.let {
                        handler.removeCallbacks(it)
                        handler.postDelayed(it, PAGE_TIMEOUT_MS)
                    }
                    webView.loadUrl(url)
                }

                webView.webChromeClient = object : WebChromeClient() {
                    override fun onProgressChanged(view: WebView?, newProgress: Int) {
                        super.onProgressChanged(view, newProgress)
                        progressBar.progress = newProgress
                        if (newProgress >= 80 && !loadErrorOccurred) {
                            pageCommitted = true
                            hideLoader()
                        } else if (!loadErrorOccurred) {
                            progressBar.visibility = View.VISIBLE
                        }
                    }
                }

                webView.webViewClient = object : WebViewClient() {
                    private fun checkUrl(checkUrl: String?): Boolean {
                        if (checkUrl == null || hasIntercepted) return false
                        val cleanCheck = checkUrl.trim()
                        val target = Uri.parse(redirectUri)
                        val candidate = Uri.parse(cleanCheck)
                        val isCallback = candidate.scheme.equals(target.scheme, ignoreCase = true) &&
                                candidate.host.equals(target.host, ignoreCase = true) &&
                                candidate.port == target.port && candidate.path == target.path &&
                                candidate.userInfo.isNullOrEmpty() && candidate.fragment == null

                        if (isCallback) {
                            hasIntercepted = true
                            Log.d(TAG, "OAuth callback received")
                            loaderTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
                            pageTimeout?.let { handler.removeCallbacks(it) }
                            showLoader()
                            dialog.dismiss()
                            complete(cleanCheck)
                            return true
                        }
                        return false
                    }

                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                        val reqUrl = request?.url?.toString()
                        if (checkUrl(reqUrl)) return true
                        return false
                    }

                    @Deprecated("Deprecated in Java")
                    override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                        if (checkUrl(url)) return true
                        return false
                    }

                    override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                        super.onPageStarted(view, url, favicon)
                        if (checkUrl(url) || hasIntercepted) return
                        pageTimeout?.let {
                            handler.removeCallbacks(it)
                            handler.postDelayed(it, PAGE_TIMEOUT_MS)
                        }
                    }

                    @android.annotation.TargetApi(Build.VERSION_CODES.M)
                    override fun onPageCommitVisible(view: WebView?, url: String?) {
                        super.onPageCommitVisible(view, url)
                        pageCommitted = true
                        Log.d(TAG, "onPageCommitVisible (+${System.currentTimeMillis() - openStartMs}ms)")
                        if (!loadErrorOccurred) hideLoader()
                    }

                    override fun onPageFinished(view: WebView?, url: String?) {
                        super.onPageFinished(view, url)
                        if (checkUrl(url) || hasIntercepted) return
                        pageTimeout?.let { handler.removeCallbacks(it) }
                        hideLoader()
                    }

                    override fun onReceivedError(view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
                        super.onReceivedError(view, request, error)
                        if (request?.isForMainFrame == true) failPage("AUTH_PAGE_LOAD_FAILED")
                    }

                    override fun onReceivedHttpError(view: WebView?, request: WebResourceRequest?, response: WebResourceResponse?) {
                        super.onReceivedHttpError(view, request, response)
                        if (request?.isForMainFrame == true && (response?.statusCode ?: 0) >= 400) {
                            failPage("AUTH_PAGE_HTTP_ERROR")
                        }
                    }

                    override fun onRenderProcessGone(view: WebView?, detail: RenderProcessGoneDetail?): Boolean {
                        failPage("AUTH_RENDERER_UNAVAILABLE")
                        return true
                    }

                    override fun doUpdateVisitedHistory(view: WebView?, url: String?, isReload: Boolean) {
                        super.doUpdateVisitedHistory(view, url, isReload)
                        checkUrl(url)
                    }
                }

                dialog.setContentView(rootLayout)

                // Back button / gesture navigation
                dialog.setOnKeyListener { _, keyCode, event ->
                    if (keyCode == KeyEvent.KEYCODE_BACK && event.action == KeyEvent.ACTION_UP) {
                        if (webView.canGoBack()) {
                            webView.goBack()
                        } else {
                            dialog.dismiss()
                        }
                        true
                    } else {
                        false
                    }
                }

                dialog.setOnDismissListener {
                    loaderTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
                    pageTimeout?.let { handler.removeCallbacks(it) }
                    loaderView.stop()
                    if (activeDialog === dialog) {
                        activeDialog = null
                        activeActivity = null
                    }
                    if (!hasIntercepted) {
                        hasIntercepted = true
                        complete(null)
                    }
                    try { webView.stopLoading() } catch (_: Exception) {}
                    (webView.parent as? ViewGroup)?.removeView(webView)
                    try { webView.destroy() } catch (_: Exception) {}
                }

                dialog.show()
                loaderTimeoutRunnable?.let { mainHandler.postDelayed(it, LOADER_TIMEOUT_MS) }
                pageTimeout?.let { handler.postDelayed(it, PAGE_TIMEOUT_MS) }
                webView.loadUrl(url)
            } catch (e: Exception) {
                Log.e(TAG, "Cannot open OAuth WebView (${e.javaClass.simpleName})")
                failure("AUTH_BROWSER_UNAVAILABLE")
                if (activeActivity === activity) dismiss(activity)
            }
        }
    }

    fun dismiss(activity: Activity? = null) {
        val runDismiss = {
            if (activity == null || activeActivity === activity) {
                try {
                    if (activeDialog?.isShowing == true) {
                        activeDialog?.dismiss()
                    }
                } catch (_: Exception) {
                } finally {
                    activeDialog = null
                    activeActivity = null
                }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            runDismiss()
        } else {
            handler.post { runDismiss() }
        }
    }

    private fun dpToPx(activity: Activity, dp: Int): Int {
        val density = activity.resources.displayMetrics.density
        return (dp * density).toInt()
    }
}

/**
 * Custom Android View that replicates the Flutter [SpinningLogo] loader:
 * - Central rounded app logo
 * - Circular line orbit track (#DCEAF9)
 * - 3 synchronized balls revolving continuously in a circle:
 *   - Top: Vibrant Blue (#147BD1)
 *   - Bottom-Right: Cyan (#00A9CF)
 *   - Bottom-Left: Royal Blue (#3B59D8)
 */
class OrbitLoaderView(context: Context, private val logoSizeDp: Float = 64f) : View(context) {
    private var progress: Float = 0f
    private val animator: ValueAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 2000L
        repeatCount = ValueAnimator.INFINITE
        interpolator = LinearInterpolator()
        addUpdateListener {
            progress = it.animatedValue as Float
            invalidate()
        }
    }

    private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0xFFDCEAF9.toInt()
        style = Paint.Style.STROKE
    }

    private val ballPaints = arrayOf(
        Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF147BD1.toInt(); style = Paint.Style.FILL }, // Top
        Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF00A9CF.toInt(); style = Paint.Style.FILL }, // Bottom-Right
        Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF3B59D8.toInt(); style = Paint.Style.FILL }  // Bottom-Left
    )

    private var logoBitmap: Bitmap? = null
    private val logoPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val logoRect = RectF()
    private val logoPath = Path()

    init {
        loadLogo()
        animator.start()
    }

    fun start() {
        if (!animator.isRunning) {
            animator.start()
        }
    }

    fun stop() {
        if (animator.isRunning) {
            animator.cancel()
        }
    }

    private fun loadLogo() {
        try {
            // 1. Try to load directly from Flutter APK assets
            val assetManager = context.assets
            val inputStream = try {
                assetManager.open("flutter_assets/assets/images/logo.png")
            } catch (_: Exception) {
                try {
                    assetManager.open("flutter_assets/assets/images/logo.webp")
                } catch (_: Exception) {
                    null
                }
            }

            if (inputStream != null) {
                logoBitmap = BitmapFactory.decodeStream(inputStream)
                inputStream.close()
            } else {
                // 2. Fallback to application launcher icon
                val drawable = context.packageManager.getApplicationIcon(context.packageName)
                val sizePx = dpToPx(logoSizeDp).toInt()
                val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bitmap)
                drawable.setBounds(0, 0, sizePx, sizePx)
                drawable.draw(canvas)
                logoBitmap = bitmap
            }
        } catch (e: Exception) {
            Log.e("OrbitLoaderView", "Error loading logo bitmap", e)
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        start()
    }

    override fun onDetachedFromWindow() {
        stop()
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val cx = width / 2f
        val cy = height / 2f

        val logoSizePx = dpToPx(logoSizeDp)
        val orbitRadius = logoSizePx * 0.72f
        val ballRadius = Math.max(dpToPx(3.5f), logoSizePx * 0.085f)
        val strokeWidth = Math.max(dpToPx(1.5f), logoSizePx * 0.025f)

        trackPaint.strokeWidth = strokeWidth

        // 1. Draw circular orbit line track
        canvas.drawCircle(cx, cy, orbitRadius, trackPaint)

        // 2. Draw 3 balls moving synchronously along the circular line
        val baseAngle = progress * 2f * Math.PI.toFloat()
        for (i in 0 until 3) {
            // -Math.PI / 2 starts index 0 at top (12 o'clock)
            val angle = baseAngle - (Math.PI.toFloat() / 2f) + (i * 2f * Math.PI.toFloat() / 3f)
            val bx = cx + orbitRadius * Math.cos(angle.toDouble()).toFloat()
            val by = cy + orbitRadius * Math.sin(angle.toDouble()).toFloat()
            canvas.drawCircle(bx, by, ballRadius, ballPaints[i])
        }

        // 3. Draw Center Logo with rounded squircle corners
        logoBitmap?.let { bmp ->
            val left = cx - (logoSizePx / 2f)
            val top = cy - (logoSizePx / 2f)
            logoRect.set(left, top, left + logoSizePx, top + logoSizePx)
            val cornerRadius = logoSizePx * 0.22f

            canvas.save()
            logoPath.reset()
            logoPath.addRoundRect(logoRect, cornerRadius, cornerRadius, Path.Direction.CW)
            canvas.clipPath(logoPath)
            canvas.drawBitmap(bmp, null, logoRect, logoPaint)
            canvas.restore()
        }
    }

    private fun dpToPx(dp: Float): Float {
        return dp * resources.displayMetrics.density
    }
}
