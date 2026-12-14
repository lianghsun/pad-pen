package io.github.lianghsun.slidepen

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.view.MotionEvent
import android.view.SurfaceView
import androidx.graphics.lowlatency.CanvasFrontBufferedRenderer
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.min

enum class Tool { PEN, HIGHLIGHTER, ERASER }

/** One stroke, points normalized to the Mac screen image (x, y, pressure triplets). */
class InkStroke(val id: Int, val color: Int, val width: Float) {
    var pts = FloatArray(96); var n = 0
    @Volatile var committed = false
    var endedAt = 0L
    val isHighlighter get() = Color.alpha(color) < 230
    fun add(x: Float, y: Float, p: Float) {
        if (n + 3 > pts.size) pts = pts.copyOf(pts.size * 2)
        pts[n] = x; pts[n + 1] = y; pts[n + 2] = p; n += 3
    }
}

/** A segment to paint on the front buffer, in view pixels. */
class Seg(val x0: Float, val y0: Float, val p0: Float, val x1: Float, val y1: Float, val p1: Float,
          val color: Int, val widthPx: Float, val highlighter: Boolean)

/**
 * Ink surface using front-buffered rendering: the stroke being written is drawn straight into
 * the buffer that is on screen, skipping the usual double-buffer + vsync queue.
 */
@SuppressLint("ViewConstructor")
class InkSurface(ctx: Context, private val link: Link) : SurfaceView(ctx),
    CanvasFrontBufferedRenderer.Callback<Seg> {

    var tool = Tool.PEN
    var penColor = Color.parseColor("#E53935")
    /** For tablets without a stylus: the finger writes, and slides change with the ◀ ▶ buttons. */
    var fingerDraws = false
    /**
     * Drawing-tablet mode (set by the Mac): the app on the Mac draws the ink itself, so local ink is
     * only a stand-in until a screenshot that contains the real stroke arrives. The eraser is sent
     * to the Mac as a stroke with a fully transparent color.
     */
    @Volatile var tabletMode = false

    private val lock = Any()
    private val strokes = ArrayList<InkStroke>()      // guarded by lock
    @Volatile private var background: Bitmap? = null
    @Volatile private var current: InkStroke? = null
    private var nextId = 1
    private var lastX = 0f; private var lastY = 0f; private var lastP = 0f
    private var fingerDownX = 0f; private var fingerDownY = 0f

    private val renderer = CanvasFrontBufferedRenderer(this, this)

    init {
        // After the screen sleeps or the app comes back, the surface is new and empty: repaint it,
        // and forget a stroke whose pen-up never arrived (it would hold every new screenshot back).
        holder.addCallback(object : android.view.SurfaceHolder.Callback {
            override fun surfaceCreated(h: android.view.SurfaceHolder) {}
            override fun surfaceChanged(h: android.view.SurfaceHolder, f: Int, w: Int, ht: Int) { recover() }
            override fun surfaceDestroyed(h: android.view.SurfaceHolder) { current = null }
        })
    }

    private fun recover() {
        current?.let { it.endedAt = System.currentTimeMillis(); it.committed = true; link.end(it.id) }
        current = null
        pendingBackground?.let { pendingBackground = null; background = it }
        postDelayed({ redrawAll() }, 50)
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility == VISIBLE) recover()
    }
    private val paint = Paint().apply {
        isAntiAlias = true; style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
    }
    private val bmpPaint = Paint(Paint.FILTER_BITMAP_FLAG)

    // ---- geometry: where the Mac screenshot sits inside this view ----
    private fun imageRect(): RectF {
        val w = width.toFloat(); val h = height.toFloat()
        val bg = background ?: return RectF(0f, 0f, w, h)
        val s = min(w / bg.width, h / bg.height)
        val iw = bg.width * s; val ih = bg.height * s
        return RectF((w - iw) / 2, (h - ih) / 2, (w + iw) / 2, (h + ih) / 2)
    }

    // ---- public API used by the activity / link ----
    @Volatile private var pendingBackground: Bitmap? = null

    /** New Mac screenshot. While the pen is down we hold it, so redraws never compete with ink. */
    fun setBackground(bmp: Bitmap) {
        if (current != null) { pendingBackground = bmp; return }
        if (tabletMode) dropStandIns()
        background = bmp; redrawAll()
    }

    fun clearInk(notify: Boolean) {
        synchronized(lock) { strokes.clear() }
        if (notify) link.clear()
        redrawAll()
    }

    fun undo() {
        val s = synchronized(lock) { strokes.removeLastOrNull() } ?: return
        link.erase(s.id); redrawAll()
    }

    /** Tablet mode: strokes that ended a while ago are in the Mac screenshot by now. */
    private fun dropStandIns() {
        val cutoff = System.currentTimeMillis() - 450
        synchronized(lock) { strokes.removeAll { it.committed && it.endedAt < cutoff } }
    }

    fun release() = renderer.release(true)

    private fun redrawAll() = post { renderer.renderMultiBufferedLayer(emptyList()) }

    // ---- input ----
    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val tt = e.getToolType(0)
        val isPen = tt == MotionEvent.TOOL_TYPE_STYLUS || tt == MotionEvent.TOOL_TYPE_ERASER
        if (!isPen && !(fingerDraws && tt == MotionEvent.TOOL_TYPE_FINGER)) return onFinger(e)
        if (!isPen && e.pointerCount > 1) return true   // finger mode: ignore extra fingers / palm
        val r = imageRect()
        val erasing = tool == Tool.ERASER || tt == MotionEvent.TOOL_TYPE_ERASER ||
            (e.buttonState and MotionEvent.BUTTON_STYLUS_PRIMARY) != 0
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                requestUnbufferedDispatch(e)   // deliver every sample immediately, not once per vsync
                link.hover(-1f, -1f)
                if (erasing && !tabletMode) { eraseAt(e.x, e.y, r); return true }
                val hl = tool == Tool.HIGHLIGHTER && !tabletMode
                val color = when {
                    erasing -> Color.TRANSPARENT          // tablet mode: the eraser end of the pen
                    hl -> Color.argb(110, 255, 214, 0)
                    else -> penColor
                }
                val s = InkStroke(nextId++, color, if (hl) 0.014f else 0.0028f)
                val (nx, ny) = norm(e.x, e.y, r)
                s.add(nx, ny, e.pressure)
                synchronized(lock) { strokes.add(s) }
                current = s
                lastX = e.x; lastY = e.y; lastP = e.pressure
                link.begin(s.id, s.color, s.width, nx, ny, e.pressure)
                renderer.renderFrontBufferedLayer(seg(s, e.x, e.y, e.pressure, r))
            }
            MotionEvent.ACTION_MOVE -> {
                val s = current
                for (i in 0 until e.historySize) {
                    val x = e.getHistoricalX(i); val y = e.getHistoricalY(i); val p = e.getHistoricalPressure(i)
                    if (s == null) { if (erasing) eraseAt(x, y, r) } else addPoint(s, x, y, p, r)
                }
                if (s == null) { if (erasing) eraseAt(e.x, e.y, r) } else addPoint(s, e.x, e.y, e.pressure, r)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                current?.let { it.endedAt = System.currentTimeMillis(); it.committed = true; link.end(it.id) }
                current = null
                renderer.commit()
                pendingBackground?.let { pendingBackground = null; background = it; redrawAll() }
            }
        }
        return true
    }

    private fun addPoint(s: InkStroke, x: Float, y: Float, p: Float, r: RectF) {
        val (nx, ny) = norm(x, y, r)
        s.add(nx, ny, p)
        link.point(s.id, nx, ny, p)
        renderer.renderFrontBufferedLayer(seg(s, x, y, p, r))
        lastX = x; lastY = y; lastP = p
    }

    private fun seg(s: InkStroke, x: Float, y: Float, p: Float, r: RectF) =
        Seg(lastX, lastY, lastP, x, y, p, s.color, s.width * r.width(), s.isHighlighter)

    private fun norm(x: Float, y: Float, r: RectF) =
        Pair((x - r.left) / r.width(), (y - r.top) / r.height())

    private fun eraseAt(x: Float, y: Float, r: RectF) {
        val radius = 0.012f * r.width()
        val hit = synchronized(lock) {
            val h = strokes.filter { s ->
                var i = 0; var found = false
                while (i < s.n && !found) {
                    val px = r.left + s.pts[i] * r.width(); val py = r.top + s.pts[i + 1] * r.height()
                    if (hypot(px - x, py - y) < radius + s.width * r.width() / 2) found = true
                    i += 3
                }
                found
            }
            strokes.removeAll(h.toSet()); h
        }
        if (hit.isNotEmpty()) { hit.forEach { link.erase(it.id) }; redrawAll() }
    }

    /** Finger: horizontal swipe = previous / next slide. Palms and other touches are ignored. */
    private fun onFinger(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { fingerDownX = e.x; fingerDownY = e.y }
            MotionEvent.ACTION_UP -> {
                val dx = e.x - fingerDownX; val dy = e.y - fingerDownY
                val minDist = 120 * resources.displayMetrics.density
                if (e.pointerCount == 1 && abs(dx) > minDist && abs(dx) > 2 * abs(dy)) link.key(next = dx < 0)
            }
        }
        return true
    }

    override fun onHoverEvent(e: MotionEvent): Boolean {
        val r = imageRect()
        when (e.actionMasked) {
            MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE -> {
                val (nx, ny) = norm(e.x, e.y, r); link.hover(nx, ny)
            }
            MotionEvent.ACTION_HOVER_EXIT -> link.hover(-1f, -1f)
        }
        return true
    }

    // ---- rendering (called on the renderer's thread) ----
    override fun onDrawFrontBufferedLayer(canvas: Canvas, bufferWidth: Int, bufferHeight: Int, param: Seg) {
        paint.color = param.color
        if (param.highlighter) {
            paint.strokeWidth = param.widthPx
        } else {
            paint.strokeWidth = param.widthPx * (0.35f + 0.65f * (param.p0 + param.p1) / 2)
        }
        canvas.drawLine(param.x0, param.y0, param.x1, param.y1, paint)
    }

    override fun onDrawMultiBufferedLayer(canvas: Canvas, bufferWidth: Int, bufferHeight: Int, params: Collection<Seg>) {
        canvas.drawColor(Color.rgb(24, 24, 27))
        val r = imageRect()
        background?.let { canvas.drawBitmap(it, null, r, bmpPaint) }
        val snapshot = synchronized(lock) { strokes.filter { it.committed } }
        val path = Path()
        for (s in snapshot) {
            if (s.n == 0) continue
            paint.color = s.color
            val base = s.width * r.width()
            fun px(i: Int) = r.left + s.pts[i] * r.width()
            fun py(i: Int) = r.top + s.pts[i + 1] * r.height()
            if (s.isHighlighter || s.n == 3) {
                paint.strokeWidth = base
                path.reset(); path.moveTo(px(0), py(0))
                if (s.n == 3) path.lineTo(px(0) + 0.01f, py(0))
                var i = 3; while (i < s.n) { path.lineTo(px(i), py(i)); i += 3 }
                canvas.drawPath(path, paint)
            } else {
                var i = 3
                while (i < s.n) {
                    paint.strokeWidth = base * (0.35f + 0.65f * (s.pts[i - 1] + s.pts[i + 2]) / 2)
                    canvas.drawLine(px(i - 3), py(i - 3), px(i), py(i), paint)
                    i += 3
                }
            }
        }
    }
}
