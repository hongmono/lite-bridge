package com.litebridge.android

import android.content.Context
import android.content.res.Configuration
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.content.res.ColorStateList
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView

/** Material You colors from the system palette, picked for the current light or dark mode. */
class Palette(context: Context) {
    private val night = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    private fun c(context: Context, dark: Int, light: Int) = context.getColor(if (night) dark else light)

    val background = c(context, android.R.color.system_neutral1_900, android.R.color.system_neutral1_10)
    val surface = c(context, android.R.color.system_neutral1_800, android.R.color.system_neutral2_50)
    val field = c(context, android.R.color.system_neutral1_900, android.R.color.system_neutral1_0)
    val outline = c(context, android.R.color.system_neutral2_600, android.R.color.system_neutral2_200)
    val text = c(context, android.R.color.system_neutral1_50, android.R.color.system_neutral1_900)
    val muted = c(context, android.R.color.system_neutral2_300, android.R.color.system_neutral2_600)
    val accent = c(context, android.R.color.system_accent1_200, android.R.color.system_accent1_600)
    val onAccent = c(context, android.R.color.system_accent1_800, android.R.color.system_accent1_0)
    val accentSoft = c(context, android.R.color.system_accent1_700, android.R.color.system_accent1_100)
    val onAccentSoft = c(context, android.R.color.system_accent1_100, android.R.color.system_accent1_800)
    val ok = if (night) 0xFF7DD99A.toInt() else 0xFF1E8E3E.toInt()
    val pending = if (night) 0xFFF6C453.toInt() else 0xFFB06000.toInt()
    val problem = if (night) 0xFFF2B8B5.toInt() else 0xFFB3261E.toInt()

    fun tone(tone: Status.Tone) = when (tone) {
        Status.Tone.OK -> ok
        Status.Tone.PENDING -> pending
        Status.Tone.PROBLEM -> problem
        Status.Tone.OFF -> muted
    }
}

/** Small view builders so the screen code reads as a list of sections. */
class Ui(private val context: Context, val palette: Palette) {
    fun dp(value: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), context.resources.displayMetrics).toInt()

    fun rounded(color: Int, radiusDp: Int, strokeColor: Int? = null) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radiusDp).toFloat()
        if (strokeColor != null) setStroke(dp(1), strokeColor)
    }

    fun text(value: CharSequence, sizeSp: Float = 15f, color: Int = palette.text, bold: Boolean = false) = TextView(context).apply {
        text = value
        textSize = sizeSp
        setTextColor(color)
        if (bold) typeface = Typeface.create(Typeface.DEFAULT, 600, false)
        setLineSpacing(0f, 1.2f)
    }

    fun column(spacingDp: Int = 0, vararg children: View) = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        children.forEachIndexed { index, child ->
            addView(child, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { if (index > 0) topMargin = dp(spacingDp) })
        }
    }

    fun card(vararg children: View) = column(12, *children).apply {
        background = rounded(palette.surface, 20)
        setPadding(dp(18), dp(18), dp(18), dp(18))
    }

    fun sectionTitle(value: String) = text(value, 13f, palette.muted, bold = true).apply {
        setPadding(dp(6), dp(20), 0, dp(8))
    }

    fun field(hintText: String, password: Boolean) = EditText(context).apply {
        hint = hintText
        textSize = 16f
        setSingleLine()
        setTextColor(palette.text)
        setHintTextColor(palette.muted)
        background = rounded(palette.field, 12, palette.outline)
        setPadding(dp(14), dp(12), dp(14), dp(12))
        inputType = InputType.TYPE_CLASS_TEXT or
            if (password) InputType.TYPE_TEXT_VARIATION_PASSWORD else InputType.TYPE_TEXT_VARIATION_URI
    }

    fun labeled(label: String, field: View) = column(6, text(label, 13f, palette.muted), field)

    fun button(label: String, filled: Boolean, onClick: () -> Unit) = TextView(context).apply {
        text = label
        textSize = 15f
        gravity = Gravity.CENTER
        typeface = Typeface.create(Typeface.DEFAULT, 600, false)
        val fill = if (filled) palette.accent else palette.accentSoft
        setTextColor(if (filled) palette.onAccent else palette.onAccentSoft)
        background = RippleDrawable(ColorStateList.valueOf(palette.muted), rounded(fill, 24), null)
        setPadding(dp(20), dp(12), dp(20), dp(12))
        minHeight = dp(48)
        isClickable = true
        setOnClickListener { onClick() }
    }

    fun dot(color: Int) = View(context).apply {
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(color) }
        layoutParams = LinearLayout.LayoutParams(dp(10), dp(10)).apply { marginEnd = dp(10) }
    }
}

/** Centers its content and caps the width, so the inner Fold display gets a readable column. */
class MaxWidthColumn(context: Context, private val maxWidthPx: Int) : LinearLayout(context) {
    init {
        orientation = VERTICAL
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val available = MeasureSpec.getSize(widthMeasureSpec)
        val side = ((available - maxWidthPx) / 2).coerceAtLeast(0)
        setPadding(side + basePadding.left, basePadding.top, side + basePadding.right, basePadding.bottom)
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    /** Insets and gutters; the centering margin is added on top during measure. */
    var basePadding = android.graphics.Rect()
        set(value) {
            field = value
            requestLayout()
        }
}
