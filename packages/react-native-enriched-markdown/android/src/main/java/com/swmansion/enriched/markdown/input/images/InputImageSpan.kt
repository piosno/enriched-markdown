package com.swmansion.enriched.markdown.input.images

import android.content.res.Resources
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.text.Layout
import android.text.Selection
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.text.style.ReplacementSpan
import android.util.TypedValue
import com.swmansion.enriched.markdown.input.formatting.MarkdownSpan
import com.swmansion.enriched.markdown.input.model.BlockImage
import kotlin.math.ceil
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Budops fork: draws a block image - the one U+FFFC on its line - as a picture the width
 * of the text area, as tall as its aspect ratio allows up to `imageStyle.maxHeight`,
 * fitted (`contain`) on a rounded placeholder. Before the picture loads (or when it
 * fails, or there is no `uri`) the placeholder keeps the source's `aspectRatio` (or
 * 4:3) and shows an image mark over the source's `label`; a picture with a label gets
 * a dark strip with the label along its bottom. The caption (`alt`) is drawn under the
 * picture unless it is empty or listed in `hiddenImageCaptions`. Selected - the
 * selection is exactly its character - it gets an outline.
 *
 * The span reads everything it sizes by from immutable values ([config], the loader's
 * aspect ratios), so a measurement snapshot on the layout thread sizes it exactly as the
 * view does. Only the view's own spans draw, and only they ask [host] for a picture.
 */
class InputImageSpan(
  val url: String,
  val alt: String,
  private val config: InputImageConfig,
  private val host: InputImageHost?,
  layoutWidthPx: Int,
) : ReplacementSpan(),
  MarkdownSpan {
  /** The width the image takes: the text area of the layout it sits in. */
  @Volatile
  var layoutWidthPx: Int = layoutWidthPx

  val source: InputImageSource? = config.sourceFor(url)
  val uri: String get() = source?.uri.orEmpty()
  private val label: String = source?.label.orEmpty()
  private val caption: String? = config.captionFor(alt)
  private val style: InputImageStyle = config.style

  private val density = Resources.getSystem().displayMetrics.density
  private val verticalPaddingPx = 4 * density
  private val captionGapPx = 4 * density

  private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
  private val bitmapPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
  private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
  private val captionPaint =
    TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
      color = this@InputImageSpan.style.captionColor
      textSize = this@InputImageSpan.style.captionFontSizePx
    }
  private val labelPaint =
    TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
      color = this@InputImageSpan.style.labelColor
      textSize = sp(13f)
    }
  private val stripTextPaint =
    TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
      color = Color.WHITE
      textSize = sp(12f)
    }

  // A card (a link preview): fixed height, thumbnail on the right.
  private val isCard: Boolean = source?.isCard == true
  private val cardTitlePaint =
    TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
      color = this@InputImageSpan.style.cardTitleColor
      textSize = sp(15f)
      isFakeBoldText = false
      typeface = android.graphics.Typeface.create(android.graphics.Typeface.DEFAULT, android.graphics.Typeface.BOLD)
    }
  private val cardSubtitlePaint =
    TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
      color = this@InputImageSpan.style.captionColor
      textSize = sp(13f)
    }

  private val box = RectF()
  private val clip = Path()
  private val iconPath = Path()

  // Text layouts depend only on the width, so they are kept for the last one.
  private var captionLayout: StaticLayout? = null
  private var captionLayoutWidth = -1
  private var labelLayout: StaticLayout? = null
  private var labelLayoutWidth = -1

  /** Whether this span already draws [image] the way [environment] says. */
  fun matches(
    image: BlockImage,
    environment: InputImageEnvironment,
  ): Boolean =
    url == image.url &&
      alt == image.alt &&
      host === environment.host &&
      source == environment.config.sourceFor(url) &&
      caption == environment.config.captionFor(alt) &&
      style == environment.config.style

  private fun width(): Int = layoutWidthPx.coerceAtLeast(1)

  /** Width / height to size the picture box by. */
  private fun aspectRatio(): Float {
    val loaded = InputImageLoader.aspectRatioOf(uri)
    if (loaded != null && loaded > 0f) return loaded
    val given = source?.aspectRatio ?: 0f
    return if (given > 0f) given else DEFAULT_ASPECT_RATIO
  }

  private fun boxHeight(width: Int): Int {
    val fitted = width / aspectRatio()
    val capped = if (style.maxHeightPx > 0f) min(fitted, style.maxHeightPx) else fitted
    return capped.roundToInt().coerceAtLeast(1)
  }

  private fun captionLayout(width: Int): StaticLayout? {
    val text = caption ?: return null
    if (captionLayoutWidth != width) {
      captionLayout = buildLayout(text, captionPaint, width, Layout.Alignment.ALIGN_NORMAL, Int.MAX_VALUE)
      captionLayoutWidth = width
    }
    return captionLayout
  }

  private fun labelLayout(width: Int): StaticLayout? {
    if (label.isEmpty()) return null
    val available = (width - 16 * density).toInt().coerceAtLeast(1)
    if (labelLayoutWidth != available) {
      labelLayout = buildLayout(label, labelPaint, available, Layout.Alignment.ALIGN_CENTER, 2)
      labelLayoutWidth = available
    }
    return labelLayout
  }

  /** The whole line: padding, picture box, caption. */
  fun totalHeight(width: Int = width()): Int {
    if (isCard) return ceil(verticalPaddingPx * 2 + CARD_HEIGHT_DP * density).toInt()
    var height = verticalPaddingPx * 2 + boxHeight(width)
    captionLayout(width)?.let { height += captionGapPx + it.height }
    return ceil(height).toInt()
  }

  override fun getSize(
    paint: Paint,
    text: CharSequence?,
    start: Int,
    end: Int,
    fm: Paint.FontMetricsInt?,
  ): Int {
    val width = width()
    if (fm != null) {
      // The whole height sits above the baseline, the text's own descent below it, so
      // the line is exactly as tall as the image (the line break after it adds nothing).
      paint.getFontMetricsInt(fm)
      val descent = fm.descent
      fm.ascent = descent - totalHeight(width)
      fm.top = fm.ascent
      fm.bottom = descent
    }
    return width
  }

  override fun draw(
    canvas: Canvas,
    text: CharSequence?,
    start: Int,
    end: Int,
    x: Float,
    top: Int,
    y: Int,
    bottom: Int,
    paint: Paint,
  ) {
    val width = width()
    if (isCard) {
      drawCard(canvas, text, start, end, x, top, width)
      return
    }
    val boxTop = top + verticalPaddingPx
    box.set(x, boxTop, x + width, boxTop + boxHeight(width))
    val radius = style.borderRadiusPx
    clip.reset()
    clip.addRoundRect(box, radius, radius, Path.Direction.CW)

    fillPaint.color = style.placeholderColor
    canvas.drawRoundRect(box, radius, radius, fillPaint)

    val bitmap = host?.bitmapFor(uri)
    if (bitmap != null && !bitmap.isRecycled) {
      drawPicture(canvas, bitmap)
    } else {
      drawPlaceholder(canvas, width)
    }

    if (isSelected(text, start, end)) {
      val strokeWidth = 2 * density
      strokePaint.color = style.selectedBorderColor
      strokePaint.strokeWidth = strokeWidth
      val inset = strokeWidth / 2
      val outline = RectF(box.left + inset, box.top + inset, box.right - inset, box.bottom - inset)
      canvas.drawRoundRect(outline, radius, radius, strokePaint)
    }

    captionLayout(width)?.let { layout ->
      canvas.save()
      canvas.translate(x, box.bottom + captionGapPx)
      layout.draw(canvas)
      canvas.restore()
    }
  }

  // A link preview as a compact card: a rounded box with a hairline, the title on one line
  // and the subtitle under it, the picture as a square on the right (cropped to fill), or a
  // link mark on the placeholder.
  private fun drawCard(
    canvas: Canvas,
    text: CharSequence?,
    start: Int,
    end: Int,
    x: Float,
    top: Int,
    width: Int,
  ) {
    val radius = CARD_RADIUS_DP * density
    val boxTop = top + verticalPaddingPx
    box.set(x + 0.5f, boxTop + 0.5f, x + width - 0.5f, boxTop + CARD_HEIGHT_DP * density - 0.5f)
    fillPaint.color = style.cardBackgroundColor
    canvas.drawRoundRect(box, radius, radius, fillPaint)
    strokePaint.color = style.cardBorderColor
    strokePaint.strokeWidth = 1 * density
    canvas.drawRoundRect(box, radius, radius, strokePaint)

    val side = CARD_THUMBNAIL_DP * density
    val padding = CARD_PADDING_DP * density
    val thumb = RectF(box.right - padding - side, box.centerY() - side / 2, box.right - padding, box.centerY() + side / 2)
    val thumbRadius = 6 * density
    clip.reset()
    clip.addRoundRect(thumb, thumbRadius, thumbRadius, Path.Direction.CW)
    canvas.save()
    canvas.clipPath(clip)
    fillPaint.color = style.placeholderColor
    canvas.drawRect(thumb, fillPaint)
    val bitmap = host?.bitmapFor(uri)
    if (bitmap != null && !bitmap.isRecycled) {
      val scale = maxOf(side / bitmap.width, side / bitmap.height)
      val w = bitmap.width * scale
      val h = bitmap.height * scale
      canvas.drawBitmap(bitmap, null, RectF(thumb.centerX() - w / 2, thumb.centerY() - h / 2, thumb.centerX() + w / 2, thumb.centerY() + h / 2), bitmapPaint)
    } else {
      drawLinkMark(canvas, thumb.centerX(), thumb.centerY(), 22 * density)
    }
    canvas.restore()

    val left = box.left + 12 * density
    val textWidth = (thumb.left - 12 * density - left).coerceAtLeast(1f)
    val title = TextUtils.ellipsize(source?.cardTitle.orEmpty(), cardTitlePaint, textWidth, TextUtils.TruncateAt.END)
    val subtitleText = source?.cardSubtitle.orEmpty()
    val titleMetrics = cardTitlePaint.fontMetrics
    val subtitleMetrics = cardSubtitlePaint.fontMetrics
    val titleHeight = titleMetrics.descent - titleMetrics.ascent
    val subtitleHeight = if (subtitleText.isEmpty()) 0f else subtitleMetrics.descent - subtitleMetrics.ascent + 2 * density
    val textTop = box.centerY() - (titleHeight + subtitleHeight) / 2
    canvas.drawText(title, 0, title.length, left, textTop - titleMetrics.ascent, cardTitlePaint)
    if (subtitleText.isNotEmpty()) {
      val subtitle = TextUtils.ellipsize(subtitleText, cardSubtitlePaint, textWidth, TextUtils.TruncateAt.END)
      canvas.drawText(subtitle, 0, subtitle.length, left, textTop + titleHeight + 2 * density - subtitleMetrics.ascent, cardSubtitlePaint)
    }

    if (isSelected(text, start, end)) {
      val strokeWidth = 2 * density
      strokePaint.color = style.selectedBorderColor
      strokePaint.strokeWidth = strokeWidth
      val inset = strokeWidth / 2
      canvas.drawRoundRect(RectF(box.left + inset, box.top + inset, box.right - inset, box.bottom - inset), radius, radius, strokePaint)
    }
  }

  // The "link" glyph (two rounded halves and a bar, 24 units), stroked.
  private fun drawLinkMark(
    canvas: Canvas,
    centerX: Float,
    centerY: Float,
    size: Float,
  ) {
    val unit = size / 24f
    strokePaint.color = style.labelColor
    strokePaint.alpha = (Color.alpha(style.labelColor) * 0.7f).roundToInt()
    strokePaint.strokeWidth = 2 * unit
    strokePaint.strokeCap = Paint.Cap.ROUND
    canvas.save()
    canvas.translate(centerX - size / 2, centerY - size / 2)
    canvas.drawRoundRect(RectF(2 * unit, 7 * unit, 12 * unit, 17 * unit), 5 * unit, 5 * unit, strokePaint)
    canvas.drawRoundRect(RectF(12 * unit, 7 * unit, 22 * unit, 17 * unit), 5 * unit, 5 * unit, strokePaint)
    canvas.drawLine(8 * unit, 12 * unit, 16 * unit, 12 * unit, strokePaint)
    canvas.restore()
    strokePaint.alpha = 255
  }

  private fun drawPicture(
    canvas: Canvas,
    bitmap: Bitmap,
  ) {
    val scale = min(box.width() / bitmap.width, box.height() / bitmap.height)
    val drawnWidth = bitmap.width * scale
    val drawnHeight = bitmap.height * scale
    val left = box.left + (box.width() - drawnWidth) / 2
    val top = box.top + (box.height() - drawnHeight) / 2
    canvas.save()
    canvas.clipPath(clip)
    canvas.drawBitmap(bitmap, null, RectF(left, top, left + drawnWidth, top + drawnHeight), bitmapPaint)
    if (label.isNotEmpty()) drawStrip(canvas)
    canvas.restore()
  }

  // A picture with a status (still uploading): a strip along its bottom.
  private fun drawStrip(canvas: Canvas) {
    val horizontal = 8 * density
    val vertical = 4 * density
    val available = (box.width() - horizontal * 2).toInt().coerceAtLeast(1)
    val text = TextUtils.ellipsize(label, stripTextPaint, available.toFloat(), TextUtils.TruncateAt.END)
    val metrics = stripTextPaint.fontMetrics
    val textHeight = metrics.descent - metrics.ascent
    val stripTop = box.bottom - textHeight - vertical * 2
    fillPaint.color = STRIP_COLOR
    canvas.drawRect(box.left, stripTop, box.right, box.bottom, fillPaint)
    canvas.drawText(text, 0, text.length, box.left + horizontal, stripTop + vertical - metrics.ascent, stripTextPaint)
  }

  // No picture (yet, or one that failed): an image mark over the status text, centred.
  private fun drawPlaceholder(
    canvas: Canvas,
    width: Int,
  ) {
    val labelLayout = labelLayout(width)
    val iconSize = 28 * density
    val centerX = box.centerX()
    val iconCenterY = if (labelLayout == null) box.centerY() else box.centerY() - 12 * density
    drawImageMark(canvas, centerX - iconSize / 2, iconCenterY - iconSize / 2, iconSize)
    if (labelLayout != null) {
      canvas.save()
      canvas.clipPath(clip)
      canvas.translate(box.left + 8 * density, box.centerY() + 12 * density)
      labelLayout.draw(canvas)
      canvas.restore()
    }
  }

  // The "image" glyph of the web placeholder (a 24-unit frame, sun and hill), stroked.
  private fun drawImageMark(
    canvas: Canvas,
    left: Float,
    top: Float,
    size: Float,
  ) {
    val unit = size / 24f
    strokePaint.color = style.labelColor
    strokePaint.alpha = (Color.alpha(style.labelColor) * 0.7f).roundToInt()
    strokePaint.strokeWidth = 2 * unit
    strokePaint.strokeCap = Paint.Cap.ROUND
    strokePaint.strokeJoin = Paint.Join.ROUND
    canvas.save()
    canvas.translate(left, top)
    canvas.drawRoundRect(RectF(3 * unit, 3 * unit, 21 * unit, 21 * unit), 2 * unit, 2 * unit, strokePaint)
    canvas.drawCircle(9 * unit, 9 * unit, 2 * unit, strokePaint)
    iconPath.reset()
    iconPath.moveTo(21 * unit, 15 * unit)
    iconPath.lineTo(17.9f * unit, 11.9f * unit)
    iconPath.quadTo(16.5f * unit, 10.5f * unit, 15.1f * unit, 11.9f * unit)
    iconPath.lineTo(6 * unit, 21 * unit)
    canvas.drawPath(iconPath, strokePaint)
    canvas.restore()
    strokePaint.alpha = 255
  }

  private fun isSelected(
    text: CharSequence?,
    start: Int,
    end: Int,
  ): Boolean {
    if (text !is Spanned) return false
    val selectionStart = Selection.getSelectionStart(text)
    val selectionEnd = Selection.getSelectionEnd(text)
    return min(selectionStart, selectionEnd) == start && maxOf(selectionStart, selectionEnd) == end
  }

  /**
   * What a screen reader says for the image (API 28+, through
   * `AccessibilityNodeInfo.setText`): the caption, or the status while there is no
   * picture.
   */
  override fun getContentDescription(): CharSequence? {
    if (isCard) {
      return listOf(source?.cardTitle.orEmpty(), source?.cardSubtitle.orEmpty()).filter { it.isNotEmpty() }.joinToString(", ").ifEmpty { null }
    }
    val loaded = host?.bitmapFor(uri) != null
    val parts =
      listOf(alt.trim().ifEmpty { label }, if (loaded) "" else label)
        .filter { it.isNotEmpty() }
        .distinct()
    return parts.joinToString(". ").ifEmpty { null }
  }

  private companion object {
    const val DEFAULT_ASPECT_RATIO = 4f / 3f
    const val CARD_HEIGHT_DP = 64f
    const val CARD_THUMBNAIL_DP = 48f
    const val CARD_PADDING_DP = 8f
    const val CARD_RADIUS_DP = 12f
    val STRIP_COLOR = Color.argb(153, 17, 24, 39)

    fun buildLayout(
      text: CharSequence,
      paint: TextPaint,
      width: Int,
      alignment: Layout.Alignment,
      maxLines: Int,
    ): StaticLayout =
      StaticLayout.Builder
        .obtain(text, 0, text.length, paint, width.coerceAtLeast(1))
        .setAlignment(alignment)
        .setIncludePad(false)
        .setMaxLines(maxLines)
        .setEllipsize(if (maxLines == Int.MAX_VALUE) null else TextUtils.TruncateAt.END)
        .build()

    fun sp(value: Float): Float = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, value, Resources.getSystem().displayMetrics)
  }
}
