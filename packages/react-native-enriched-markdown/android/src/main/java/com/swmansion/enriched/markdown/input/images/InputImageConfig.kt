package com.swmansion.enriched.markdown.input.images

import android.content.res.Resources
import android.graphics.Bitmap
import android.graphics.Color
import android.util.TypedValue
import com.facebook.react.bridge.ReadableArray
import com.facebook.react.bridge.ReadableMap
import com.facebook.react.bridge.ReadableType
import com.facebook.react.uimanager.PixelUtil

/**
 * Budops fork: what one block image shows, from the `imageSources` prop (looked up by
 * the image's Markdown url). Empty strings and 0 mean "not given".
 */
data class InputImageSource(
  val uri: String,
  val label: String,
  val aspectRatio: Float,
  /** A non-empty title draws the image as a compact card (a link preview, as in Apple Notes). */
  val cardTitle: String = "",
  val cardSubtitle: String = "",
) {
  val isCard: Boolean get() = cardTitle.isNotEmpty()
}

/** Budops fork: how block images are drawn, from the `imageStyle` prop, in px. */
data class InputImageStyle(
  val maxHeightPx: Float,
  val borderRadiusPx: Float,
  val placeholderColor: Int,
  val labelColor: Int,
  val captionColor: Int,
  val captionFontSizePx: Float,
  val selectedBorderColor: Int,
  val cardBackgroundColor: Int = Color.WHITE,
  val cardBorderColor: Int = Color.rgb(0xD1, 0xD5, 0xDB),
  val cardTitleColor: Int = Color.rgb(0x11, 0x18, 0x27),
) {
  companion object {
    // INPUT_IMAGE_STYLE_DEFAULTS in src/types/InputImages.ts; JS always sends a complete
    // style, these only cover a measure that runs before the props arrive.
    // System metrics rather than PixelUtil, so the default is safe to build anywhere.
    val DEFAULT: InputImageStyle by lazy {
      val metrics = Resources.getSystem().displayMetrics
      InputImageStyle(
        maxHeightPx = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, 320f, metrics),
        borderRadiusPx = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, 8f, metrics),
        placeholderColor = Color.rgb(0xEE, 0xF0, 0xF3),
        labelColor = Color.rgb(0x4B, 0x55, 0x63),
        captionColor = Color.rgb(0x6B, 0x72, 0x80),
        captionFontSizePx = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 13f, metrics),
        selectedBorderColor = Color.rgb(0x25, 0x63, 0xEB),
      )
    }

    fun fromProps(map: ReadableMap?): InputImageStyle {
      val defaults = DEFAULT
      if (map == null) return defaults
      return InputImageStyle(
        maxHeightPx = map.positiveFloat("maxHeight")?.let { PixelUtil.toPixelFromDIP(it) } ?: defaults.maxHeightPx,
        borderRadiusPx = map.nonNegativeFloat("borderRadius")?.let { PixelUtil.toPixelFromDIP(it) } ?: defaults.borderRadiusPx,
        placeholderColor = map.color("placeholderColor") ?: defaults.placeholderColor,
        labelColor = map.color("labelColor") ?: defaults.labelColor,
        captionColor = map.color("captionColor") ?: defaults.captionColor,
        captionFontSizePx = map.positiveFloat("captionFontSize")?.let { PixelUtil.toPixelFromSP(it) } ?: defaults.captionFontSizePx,
        selectedBorderColor = map.color("selectedBorderColor") ?: defaults.selectedBorderColor,
        cardBackgroundColor = map.color("cardBackgroundColor") ?: defaults.cardBackgroundColor,
        cardBorderColor = map.color("cardBorderColor") ?: defaults.cardBorderColor,
        cardTitleColor = map.color("cardTitleColor") ?: defaults.cardTitleColor,
      )
    }

    private fun ReadableMap.number(key: String): Double? = if (hasKey(key) && getType(key) == ReadableType.Number) getDouble(key) else null

    private fun ReadableMap.positiveFloat(key: String): Float? = number(key)?.toFloat()?.takeIf { it > 0f }

    private fun ReadableMap.nonNegativeFloat(key: String): Float? = number(key)?.toFloat()?.takeIf { it >= 0f }

    // processColor sends a signed 32-bit ARGB number.
    private fun ReadableMap.color(key: String): Int? = number(key)?.toLong()?.toInt()
  }
}

/**
 * Budops fork: the image props of one input, as one immutable value, so a measurement
 * snapshot on the layout thread reads the same values the view draws with.
 */
data class InputImageConfig(
  val sources: Map<String, InputImageSource>,
  val hiddenCaptions: Set<String>,
  val style: InputImageStyle,
) {
  fun sourceFor(url: String): InputImageSource? = sources[url]

  /** The caption drawn under an image: its alt, unless empty or hidden. */
  fun captionFor(alt: String): String? = alt.takeIf { it.isNotBlank() && it !in hiddenCaptions }

  companion object {
    val EMPTY: InputImageConfig by lazy { InputImageConfig(emptyMap(), emptySet(), InputImageStyle.DEFAULT) }

    fun sourcesFromProps(array: ReadableArray?): Map<String, InputImageSource> {
      if (array == null) return emptyMap()
      val sources = LinkedHashMap<String, InputImageSource>()
      for (index in 0 until array.size()) {
        if (array.getType(index) != ReadableType.Map) continue
        val entry = array.getMap(index) ?: continue
        val url = entry.stringOrEmpty("url")
        if (url.isEmpty()) continue
        sources[url] =
          InputImageSource(
            uri = entry.stringOrEmpty("uri"),
            label = entry.stringOrEmpty("label"),
            aspectRatio =
              if (entry.hasKey("aspectRatio") && entry.getType("aspectRatio") == ReadableType.Number) {
                entry.getDouble("aspectRatio").toFloat().takeIf { it.isFinite() && it > 0f } ?: 0f
              } else {
                0f
              },
            cardTitle = entry.stringOrEmpty("cardTitle"),
            cardSubtitle = entry.stringOrEmpty("cardSubtitle"),
          )
      }
      return sources
    }

    fun captionsFromProps(array: ReadableArray?): Set<String> {
      if (array == null) return emptySet()
      return (0 until array.size())
        .filter { array.getType(it) == ReadableType.String }
        .mapNotNull { array.getString(it) }
        .toSet()
    }

    private fun ReadableMap.stringOrEmpty(key: String): String =
      if (hasKey(key) && getType(key) == ReadableType.String) getString(key).orEmpty() else ""
  }
}

/**
 * Budops fork: what an [InputImageSpan] asks of the view it is drawn in. Only the view's
 * own spans draw, on the main thread; a measurement snapshot only sizes.
 */
interface InputImageHost {
  /** The width an image takes, in px: the text area of the view (0 before the first measure). */
  val contentWidthPx: Int

  /** The picture to draw for [uri], or null while it loads or after it failed. */
  fun bitmapFor(uri: String): Bitmap?
}

/** Budops fork: the image props and the host, as the formatter hands them to the image block handler. */
data class InputImageEnvironment(
  val config: InputImageConfig,
  val host: InputImageHost?,
) {
  companion object {
    val NONE: InputImageEnvironment by lazy { InputImageEnvironment(InputImageConfig.EMPTY, null) }
  }
}
