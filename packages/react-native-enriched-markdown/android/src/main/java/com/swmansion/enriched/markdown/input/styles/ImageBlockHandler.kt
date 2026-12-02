package com.swmansion.enriched.markdown.input.styles

import com.facebook.react.views.text.TextAttributes
import com.swmansion.enriched.markdown.input.images.InputImageEnvironment
import com.swmansion.enriched.markdown.input.images.InputImageSpan
import com.swmansion.enriched.markdown.input.model.BlockRange
import com.swmansion.enriched.markdown.input.model.BlockType
import com.swmansion.enriched.markdown.input.model.InputFormatterStyle

/**
 * Budops fork: block handler for block images. The image is drawn by an
 * [InputImageSpan] over its one character; its whole Markdown line is written by
 * [com.swmansion.enriched.markdown.input.formatting.MarkdownSerializer], so there is no
 * line prefix. [environment] is read when spans are made, so they draw with the image
 * props current at that moment.
 */
class ImageBlockHandler(
  private val environment: () -> InputImageEnvironment,
) : BlockHandler {
  override val blockType: BlockType = BlockType.IMAGE

  override fun createSpans(
    blockRange: BlockRange,
    style: InputFormatterStyle,
    bodyTextAttributes: TextAttributes,
  ): List<Any> = createImageSpans(blockRange)

  /** The spans of an image block; they depend on the image props only, not on the markdown style. */
  fun createImageSpans(blockRange: BlockRange): List<Any> {
    val image = blockRange.image ?: return emptyList()
    val environment = environment()
    return listOf(
      InputImageSpan(
        url = image.url,
        alt = image.alt,
        config = environment.config,
        host = environment.host,
        layoutWidthPx = environment.host?.contentWidthPx ?: 0,
      ),
    )
  }

  override fun spanClasses(): List<Class<*>> = listOf(InputImageSpan::class.java)

  override fun markdownLinePrefix(blockRange: BlockRange): String = ""
}
