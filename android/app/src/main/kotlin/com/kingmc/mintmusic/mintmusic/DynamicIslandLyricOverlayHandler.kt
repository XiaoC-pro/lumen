package com.kingmc.mintmusic.mintmusic

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.transition.AutoTransition
import android.transition.TransitionManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.max
import kotlin.math.min

/**
 * 灵动岛歌词：Android 顶部居中悬浮胶囊。
 *
 * 收起时是一行歌词胶囊（超长自动跑马灯），点击后展开显示多行歌词、
 * 翻译和音译；歌词时钟由原生按播放锚点推进，不依赖 Flutter 帧率。
 */
class DynamicIslandLyricOverlayHandler(private val activity: Activity) :
    MethodChannel.MethodCallHandler {

    private data class LyricLineData(
        val time: Long,
        val text: String,
        val translation: String?,
        val roman: String?,
    )

    private data class CapsuleConfig(
        var maxLineNum: Int = 2,
        var fontSize: Float = 15f,
        var opacityPercent: Int = 90,
        var playedColor: Int = Color.WHITE,
        var unplayColor: Int = Color.parseColor("#8E8E93"),
        var showTranslation: Boolean = true,
        var showRoman: Boolean = false,
    )

    private val context: Context = activity.applicationContext
    private val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private val config = CapsuleConfig()
    private val lines = mutableListOf<LyricLineData>()

    private var root: FrameLayout? = null
    private var collapsedRow: LinearLayout? = null
    private var collapsedDot: View? = null
    private var collapsedText: TextView? = null
    private var expandedColumn: LinearLayout? = null
    private var expandedDot: View? = null
    private var expandedTitle: TextView? = null
    private var expandedLines: LinearLayout? = null
    private var layoutParams: WindowManager.LayoutParams? = null

    private var isShowing = false
    private var isExpanded = false
    private var activeIndex = 0
    private var lastRenderedIndex = -1
    private var currentTitle = ""
    private var currentArtist = ""

    private var basePositionMs = 0L
    private var anchorRealtimeMs = SystemClock.elapsedRealtime()
    private var isPlaying = false

    private val ticker = object : Runnable {
        override fun run() {
            if (!isShowing) return
            updateActiveByPosition(force = false)
            mainHandler.postDelayed(this, TICK_INTERVAL_MS)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "checkPermission" -> result.success(canDrawOverlays())
                "openPermissionSettings" -> {
                    openPermissionSettings()
                    result.success(null)
                }
                "isShowing" -> result.success(isShowing)
                "show" -> result.success(show())
                "hide" -> {
                    hide()
                    result.success(null)
                }
                "updateConfig" -> {
                    applyConfig(call)
                    result.success(null)
                }
                "updateLyric" -> {
                    applyLyric(call)
                    result.success(null)
                }
                "setPlayState" -> {
                    applyPlayState(call)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            result.error("DYNAMIC_ISLAND_ERROR", error.message ?: "unknown", null)
        }
    }

    fun dispose() {
        hide()
        mainHandler.removeCallbacksAndMessages(null)
    }

    private fun canDrawOverlays(): Boolean {
        return Settings.canDrawOverlays(context)
    }

    private fun openPermissionSettings() {
        val packageUri = Uri.parse("package:${activity.packageName}")
        val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, packageUri).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            activity.startActivity(intent)
        } catch (_: Throwable) {
            try {
                activity.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            } catch (_: Throwable) {
                // 部分定制系统没有可跳转的悬浮窗授权页，用户可手动到设置开启。
            }
        }
    }

    private fun show(): Boolean {
        if (!canDrawOverlays()) return false
        if (isShowing && root != null) return true
        val view = root ?: createView().also { root = it }
        val params = layoutParams ?: createLayoutParams().also { layoutParams = it }
        try {
            windowManager.addView(view, params)
        } catch (_: Throwable) {
            return false
        }
        isShowing = true
        isExpanded = false
        applyExpandedState()
        applyAppearance()
        renderActiveLine()
        mainHandler.removeCallbacks(ticker)
        mainHandler.post(ticker)
        return true
    }

    private fun hide() {
        mainHandler.removeCallbacks(ticker)
        if (!isShowing) return
        val view = root
        if (view != null) {
            try {
                windowManager.removeView(view)
            } catch (_: Throwable) {
                // 已经被系统移走。
            }
        }
        isShowing = false
        isExpanded = false
    }

    private fun createLayoutParams(): WindowManager.LayoutParams {
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        return WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            x = 0
            y = statusBarHeight() + dp(6f)
        }
    }

    private fun createView(): FrameLayout {
        val maxTextWidth = maxTextWidthPx()
        val rootView = FrameLayout(context).apply {
            setPadding(dp(14f), dp(7f), dp(14f), dp(7f))
            elevation = dp(8f).toFloat()
            isClickable = true
            setOnClickListener { toggleExpanded() }
        }

        val contentHost = FrameLayout(context)
        rootView.addView(
            contentHost,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        val collapsed = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val collapsedDotView = makeDot()
        collapsed.addView(collapsedDotView, rowLayoutParams(dp(0f), dp(8f)))
        val lyricView = TextView(context).apply {
            setSingleLine(true)
            ellipsize = TextUtils.TruncateAt.MARQUEE
            marqueeRepeatLimit = -1
            setHorizontallyScrolling(true)
            isSelected = true
            includeFontPadding = false
            maxWidth = maxTextWidth
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, config.fontSize)
        }
        collapsed.addView(
            lyricView,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        contentHost.addView(
            collapsed,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        val expanded = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        val headerRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val expandedDotView = makeDot()
        headerRow.addView(expandedDotView, rowLayoutParams(dp(0f), dp(8f)))
        val titleView = TextView(context).apply {
            setSingleLine(true)
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
            maxWidth = maxTextWidth
            setTextColor(Color.parseColor("#B8B8BE"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
        }
        headerRow.addView(
            titleView,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        expanded.addView(
            headerRow,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        val lineContainer = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(5f), 0, 0)
        }
        expanded.addView(
            lineContainer,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        contentHost.addView(
            expanded,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        collapsedRow = collapsed
        collapsedDot = collapsedDotView
        collapsedText = lyricView
        expandedColumn = expanded
        expandedDot = expandedDotView
        expandedTitle = titleView
        expandedLines = lineContainer
        return rootView
    }

    private fun makeDot(): View {
        return View(context).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.WHITE)
            }
        }
    }

    private fun rowLayoutParams(startMargin: Int, size: Int): LinearLayout.LayoutParams {
        return LinearLayout.LayoutParams(size, size).apply {
            setMargins(startMargin, 0, dp(8f), 0)
        }
    }

    private fun applyExpandedState() {
        val viewRoot = root ?: return
        collapsedRow?.visibility = if (isExpanded) View.GONE else View.VISIBLE
        expandedColumn?.visibility = if (isExpanded) View.VISIBLE else View.GONE
        viewRoot.requestLayout()
    }

    private fun toggleExpanded() {
        if (!isShowing) return
        val viewRoot = root ?: return
        isExpanded = !isExpanded
        try {
            TransitionManager.beginDelayedTransition(viewRoot, AutoTransition().setDuration(180))
        } catch (_: Throwable) {
            // 旧系统退回直接切换。
        }
        applyExpandedState()
        if (isExpanded) renderActiveLine()
    }

    private fun applyAppearance() {
        val viewRoot = root ?: return
        val alpha = (config.opacityPercent / 100f * 255f).toInt().coerceIn(0, 255)
        val background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(24f).toFloat()
            setColor(Color.argb(alpha, 0, 0, 0))
            setStroke(dp(1f), Color.argb(48, 255, 255, 255))
        }
        viewRoot.background = background

        val maxWidth = maxTextWidthPx()
        collapsedText?.let {
            it.maxWidth = maxWidth
            it.setTextSize(TypedValue.COMPLEX_UNIT_SP, config.fontSize)
            it.setTextColor(config.playedColor)
        }
        expandedTitle?.let { it.maxWidth = maxWidth }
        listOfNotNull(collapsedDot, expandedDot).forEach { dot ->
            (dot.background as? GradientDrawable)?.setColor(config.playedColor)
        }
    }

    private fun applyConfig(call: MethodCall) {
        config.maxLineNum = ((call.argument<Number>("maxLineNum")?.toInt() ?: 2).coerceIn(1, 3))
        config.fontSize = (call.argument<Number>("fontSize")?.toFloat() ?: 15f).coerceIn(10f, 30f)
        config.opacityPercent =
            ((call.argument<Number>("opacityPercent")?.toInt() ?: 90).coerceIn(0, 100))
        config.playedColor =
            (call.argument<Number>("playedColor")?.toInt() ?: Color.WHITE.toInt())
        config.unplayColor =
            (call.argument<Number>("unplayColor")?.toInt() ?: Color.parseColor("#8E8E93"))
        config.showTranslation = call.argument<Boolean>("showTranslation") ?: true
        config.showRoman = call.argument<Boolean>("showRoman") ?: false
        if (isShowing) {
            applyAppearance()
            renderActiveLine()
        }
    }

    private fun applyLyric(call: MethodCall) {
        val incoming = call.argument<List<*>>("lines").orEmpty()
        val parsed = ArrayList<LyricLineData>(incoming.size)
        for (item in incoming) {
            val map = item as? Map<*, *> ?: continue
            val text = (map["text"] as? String)?.trim().orEmpty()
            if (text.isEmpty()) continue
            parsed.add(
                LyricLineData(
                    time = (map["time"] as? Number)?.toLong() ?: 0L,
                    text = text,
                    translation = (map["translation"] as? String)?.trim()?.takeIf { it.isNotEmpty() },
                    roman = (map["roman"] as? String)?.trim()?.takeIf { it.isNotEmpty() },
                ),
            )
        }
        lines.clear()
        lines.addAll(parsed)
        currentTitle = call.argument<String>("title")?.trim().orEmpty()
        currentArtist = call.argument<String>("artist")?.trim().orEmpty()
        config.showTranslation = call.argument<Boolean>("showTranslation") ?: config.showTranslation
        config.showRoman = call.argument<Boolean>("showRoman") ?: config.showRoman
        activeIndex = ((call.argument<Number>("activeIndex")?.toInt() ?: 0)
            .coerceIn(0, max(0, lines.size - 1)))
        lastRenderedIndex = -1
        if (isShowing) updateActiveByPosition(force = true)
    }

    private fun applyPlayState(call: MethodCall) {
        basePositionMs =
            (call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0L)
        isPlaying = call.argument<Boolean>("isPlaying") == true
        anchorRealtimeMs = SystemClock.elapsedRealtime()
        if (isShowing) updateActiveByPosition(force = false)
    }

    private fun currentPositionMs(): Long {
        if (!isPlaying) return basePositionMs
        val elapsed = (SystemClock.elapsedRealtime() - anchorRealtimeMs).coerceAtLeast(0L)
        return basePositionMs + elapsed
    }

    private fun updateActiveByPosition(force: Boolean) {
        if (lines.isEmpty()) {
            if (force || lastRenderedIndex != -1) {
                lastRenderedIndex = -1
                renderActiveLine()
            }
            return
        }
        val position = currentPositionMs()
        var index = 0
        for (i in lines.indices) {
            if (lines[i].time <= position) index = i else break
        }
        if (force || index != lastRenderedIndex) {
            activeIndex = index
            lastRenderedIndex = index
            renderActiveLine()
        }
    }

    private fun renderActiveLine() {
        if (!isShowing) return
        val viewRoot = root ?: return
        val collapsed = collapsedText ?: return
        val expandedLinesView = expandedLines ?: return
        val header = expandedTitle

        if (lines.isEmpty()) {
            val fallback = currentTitle.ifBlank { "Lume" }
            setAnimatedText(collapsed, fallback)
            header?.text = buildHeaderText()
            expandedLinesView.removeAllViews()
            expandedLinesView.addView(makeSecondaryLine("暂无歌词"))
            viewRoot.contentDescription = fallback
            return
        }

        val idx = activeIndex.coerceIn(0, lines.lastIndex)
        val current = lines[idx]
        setAnimatedText(collapsed, buildCollapsedText(current))
        header?.text = buildHeaderText()
        viewRoot.contentDescription = current.text

        expandedLinesView.removeAllViews()
        val count = config.maxLineNum.coerceIn(1, 3)
        val start = (idx - (count - 1) / 2).coerceIn(0, max(0, lines.size - count))
        val end = min(lines.size, start + count)
        for (i in start until end) {
            val line = lines[i]
            val active = i == idx
            val textView = TextView(context).apply {
                setSingleLine(true)
                ellipsize = TextUtils.TruncateAt.END
                includeFontPadding = false
                maxWidth = maxTextWidthPx()
                setTextSize(
                    TypedValue.COMPLEX_UNIT_SP,
                    if (active) config.fontSize + 1f else (config.fontSize - 1f).coerceAtLeast(11f),
                )
                setTextColor(if (active) config.playedColor else config.unplayColor)
                if (active) setTypeface(typeface, Typeface.BOLD)
                text = line.text
            }
            expandedLinesView.addView(
                textView,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    if (active) topMargin = dp(2f)
                },
            )
            if (active) {
                val extras = ArrayList<String>(2)
                if (config.showTranslation && !line.translation.isNullOrBlank()) {
                    extras.add(line.translation)
                }
                if (config.showRoman && !line.roman.isNullOrBlank()) {
                    extras.add(line.roman)
                }
                if (extras.isNotEmpty()) {
                    expandedLinesView.addView(makeSecondaryLine(extras.joinToString("  ·  ")))
                }
            }
        }
    }

    private fun makeSecondaryLine(text: String): TextView {
        return TextView(context).apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
            maxWidth = maxTextWidthPx()
            setTextSize(
                TypedValue.COMPLEX_UNIT_SP,
                (config.fontSize - 3f).coerceAtLeast(9f),
            )
            setTextColor(Color.argb(180, 176, 176, 182))
            this.text = text
        }
    }

    private fun buildCollapsedText(line: LyricLineData): CharSequence {
        val extras = ArrayList<String>(2)
        if (config.showTranslation && !line.translation.isNullOrBlank()) {
            extras.add(line.translation)
        }
        if (config.showRoman && !line.roman.isNullOrBlank()) {
            extras.add(line.roman)
        }
        if (extras.isEmpty()) return line.text
        val builder = SpannableStringBuilder(line.text)
        builder.append("  ·  ")
        val start = builder.length
        builder.append(extras.joinToString("  ·  "))
        builder.setSpan(
            RelativeSizeSpan(0.82f),
            start,
            builder.length,
            Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
        )
        builder.setSpan(
            ForegroundColorSpan(Color.argb(175, 210, 210, 216)),
            start,
            builder.length,
            Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
        )
        return builder
    }

    private fun buildHeaderText(): String {
        return when {
            currentTitle.isEmpty() && currentArtist.isEmpty() -> "Lume"
            currentArtist.isEmpty() -> currentTitle
            currentTitle.isEmpty() -> currentArtist
            else -> "$currentTitle  ·  $currentArtist"
        }
    }

    private fun setAnimatedText(view: TextView, text: CharSequence) {
        if (view.text.toString() == text.toString()) return
        view.animate().cancel()
        view.alpha = 0.35f
        view.text = text
        view.animate().alpha(1f).setDuration(180L).start()
    }

    private fun maxTextWidthPx(): Int {
        val screenWidth = context.resources.displayMetrics.widthPixels
        return max(dp(120f), (screenWidth * 0.80f).toInt() - dp(42f))
    }

    private fun statusBarHeight(): Int {
        val resId = context.resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (resId > 0) context.resources.getDimensionPixelSize(resId) else dp(24f)
    }

    private fun dp(value: Float): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value,
            context.resources.displayMetrics,
        ).toInt()
    }

    companion object {
        private const val TICK_INTERVAL_MS = 120L
    }
}
