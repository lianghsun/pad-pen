package io.github.lianghsun.slidepen

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

class MainActivity : Activity() {
    private lateinit var ink: InkSurface
    private lateinit var status: TextView
    private lateinit var link: Link
    private val toolButtons = mutableListOf<Pair<TextView, () -> Boolean>>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        link = Link(
            ctx = applicationContext,
            onFrame = { bmp -> ink.setBackground(bmp) },
            onClear = { ink.clearInk(notify = false) },
            onState = { mode -> runOnUiThread { setStatus(mode) } },
            onPaired = { p -> runOnUiThread { toast(getString(R.string.paired_toast, p.name)) } },
            onMode = { on -> runOnUiThread { if (ink.tabletMode != on) { ink.tabletMode = on; ink.clearInk(notify = false); setStatus(connMode) } } },
        )
        ink = InkSurface(this, link)
        ink.fingerDraws = getSharedPreferences("slidepen", MODE_PRIVATE).getBoolean("fingerDraws", false)

        val root = FrameLayout(this)
        root.addView(ink, FrameLayout.LayoutParams(-1, -1))
        root.addView(buildToolbar(), FrameLayout.LayoutParams(-2, -2, Gravity.START or Gravity.CENTER_VERTICAL)
            .apply { marginStart = dp(10) })
        status = TextView(this).apply {
            textSize = 12f; setPadding(dp(10), dp(4), dp(10), dp(4))
            background = GradientDrawable().apply { cornerRadius = dp(12).toFloat(); setColor(0xCC000000.toInt()) }
        }
        root.addView(status, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.END).apply { setMargins(0, dp(10), dp(10), 0) })
        root.addView(buildNavBar(), FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, dp(12), dp(12)) })
        setContentView(root)
        setStatus(null)
        hideSystemBars()
        link.start()
    }

    private var connMode: String? = null

    private fun setStatus(mode: String?) {
        connMode = mode
        status.text = when {
            mode != null && ink.tabletMode -> getString(R.string.status_connected, mode) + " · " + getString(R.string.tablet_mode)
            mode != null -> getString(R.string.status_connected, mode)
            link.pair != null -> getString(R.string.status_searching, link.pair!!.name)
            else -> getString(R.string.status_waiting)
        }
        status.setTextColor(if (mode != null) Color.rgb(102, 220, 140) else Color.rgb(250, 180, 80))
    }

    /** Bottom-right: previous / next slide, settings. */
    private fun buildNavBar(): View {
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(6), dp(4), dp(6), dp(4))
            background = GradientDrawable().apply { cornerRadius = dp(22).toFloat(); setColor(0xD9202024.toInt()) }
        }
        val grey = Color.rgb(60, 60, 66)
        bar.addView(toolButton("◀", grey, null, horizontal = true) { link.key(next = false) })
        bar.addView(toolButton("▶", grey, null, horizontal = true) { link.key(next = true) })
        bar.addView(toolButton("⚙", grey, null, horizontal = true) { showSettings() })
        return bar
    }

    private fun showSettings() {
        val p = link.pair
        val items = arrayOf(
            getString(R.string.settings_scan),
            (if (ink.fingerDraws) "☑ " else "☐ ") + getString(R.string.settings_finger),
            if (p != null) getString(R.string.settings_unpair, p.name) else getString(R.string.settings_not_paired),
        )
        android.app.AlertDialog.Builder(this)
            .setTitle(R.string.settings_title)
            .setItems(items) { _, which ->
                when (which) {
                    0 -> scanQr()
                    1 -> {
                        ink.fingerDraws = !ink.fingerDraws
                        getSharedPreferences("slidepen", MODE_PRIVATE).edit().putBoolean("fingerDraws", ink.fingerDraws).apply()
                        toast(getString(if (ink.fingerDraws) R.string.finger_on else R.string.finger_off))
                    }
                    2 -> if (p != null) { link.setPairing(null); setStatus(null); toast(getString(R.string.unpaired)) }
                }
            }
            .show()
    }

    private fun scanQr() {
        com.google.mlkit.vision.codescanner.GmsBarcodeScanning.getClient(this).startScan()
            .addOnSuccessListener { code ->
                val p = code.rawValue?.let(PairInfo::parse)
                if (p == null) toast(getString(R.string.not_slidepen_qr)) else { link.setPairing(p); setStatus(null) }
            }
            .addOnFailureListener { toast(getString(R.string.scanner_failed, it.message ?: "")) }
    }

    private fun toast(msg: String) = android.widget.Toast.makeText(this, msg, android.widget.Toast.LENGTH_LONG).show()

    private fun buildToolbar(): View {
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(6), dp(8), dp(6), dp(8))
            background = GradientDrawable().apply { cornerRadius = dp(22).toFloat(); setColor(0xD9202024.toInt()) }
        }
        val colors = listOf("#E53935", "#1E88E5", "#43A047", "#FFFFFF", "#111111")
        for (c in colors) {
            val col = Color.parseColor(c)
            bar.addView(toolButton("", col, { ink.tool == Tool.PEN && ink.penColor == col }) {
                ink.tool = Tool.PEN; ink.penColor = col
            })
        }
        bar.addView(toolButton(getString(R.string.tool_highlighter), Color.argb(200, 255, 214, 0), { ink.tool == Tool.HIGHLIGHTER }) { ink.tool = Tool.HIGHLIGHTER })
        bar.addView(toolButton(getString(R.string.tool_eraser), Color.rgb(90, 90, 96), { ink.tool == Tool.ERASER }) { ink.tool = Tool.ERASER })
        bar.addView(toolButton("↶", Color.rgb(60, 60, 66), null) { ink.undo() })
        bar.addView(toolButton(getString(R.string.tool_clear), Color.rgb(60, 60, 66), null) { ink.clearInk(notify = true) })
        refreshToolbar()
        return bar
    }

    private fun toolButton(label: String, fill: Int, selected: (() -> Boolean)?, horizontal: Boolean = false, onTap: () -> Unit): View {
        val size = dp(44)
        val tv = TextView(this).apply {
            text = label; gravity = Gravity.CENTER; textSize = if (label.length > 2) 11f else 13f
            setTextColor(if (Color.luminance(fill) > 0.5f) Color.BLACK else Color.WHITE)
            setOnClickListener { onTap(); refreshToolbar() }
        }
        tv.tag = fill
        if (selected != null) toolButtons += tv to selected
        tv.background = circle(fill, false)
        return tv.also { it.layoutParams = LinearLayout.LayoutParams(size, size).apply {
            if (horizontal) setMargins(dp(4), 0, dp(4), 0) else setMargins(0, dp(4), 0, dp(4))
        } }
    }

    private fun refreshToolbar() {
        for ((tv, sel) in toolButtons) tv.background = circle(tv.tag as Int, sel())
    }

    private fun circle(fill: Int, ring: Boolean) = GradientDrawable().apply {
        shape = GradientDrawable.OVAL; setColor(fill)
        if (ring) setStroke(dp(3), Color.rgb(120, 200, 255)) else setStroke(dp(1), 0x55FFFFFF)
    }

    private fun hideSystemBars() {
        window.insetsController?.let {
            it.hide(WindowInsets.Type.systemBars())
            it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) { super.onWindowFocusChanged(hasFocus); if (hasFocus) hideSystemBars() }
    override fun onDestroy() { link.stop(); ink.release(); super.onDestroy() }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
}
