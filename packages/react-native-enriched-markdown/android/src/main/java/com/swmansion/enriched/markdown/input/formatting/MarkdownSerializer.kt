package com.swmansion.enriched.markdown.input.formatting

import android.util.Log
import com.swmansion.enriched.markdown.input.model.BlockImage
import com.swmansion.enriched.markdown.input.model.BlockRange
import com.swmansion.enriched.markdown.input.model.BlockType
import com.swmansion.enriched.markdown.input.model.FormattingRange
import com.swmansion.enriched.markdown.input.model.IMAGE_CHAR
import com.swmansion.enriched.markdown.input.model.StyleType

object MarkdownSerializer {
  private const val TAG = "MarkdownSerializer"

  // Zero-width space used by the editor to anchor an empty bullet line; it is an
  // internal editing aid and must never appear in serialized markdown.
  private const val ZWSP = "\u200B"

  /**
   * Single choke point for scrubbing the empty-line ZWSP anchor out of anything
   * bound for JS (serialized markdown here, plain text in `InputEventEmitter`).
   * Route new output paths through this rather than scattering `replace(ZWSP, "")`
   * calls, so the anchor can never leak because one path forgot to strip.
   */
  fun stripZwsp(text: String): String = text.replace(ZWSP, "")

  /**
   * Block-aware serialization: serializes inline styles exactly as the inline-only
   * overload, then prepends each line's block prefix. [blockPrefixProvider] is
   * asked, per block range, for the markdown line marker (e.g. `"# "`, `"- "`);
   * returning `""` leaves the line unprefixed. With empty [blockRanges] the output
   * is identical to the inline-only overload. Any ZWSP empty-line anchor is stripped
   * so an empty bullet still serializes to a bare `"- "` rather than `"- ​"`.
   */
  fun serialize(
    text: String,
    ranges: List<FormattingRange>,
    blockRanges: List<BlockRange>,
    blockPrefixProvider: (BlockRange) -> String,
  ): String {
    // Budops fork: each U+FFFC is written as its block image's Markdown (or dropped when
    // no image block claims it), after the block pass, so the line-count invariant there
    // still holds. Styles never cover an image character.
    val replacements = imageReplacements(text, blockRanges)
    if (replacements == null) {
      return stripZwsp(serializeWithAnchors(text, ranges, blockRanges, blockPrefixProvider))
    }
    val kept = withoutImageCharacters(ranges, replacements.keys)
    val markdown = serializeWithAnchors(text, kept, blockRanges, blockPrefixProvider)
    return stripZwsp(substituteImages(markdown, replacements))
  }

  /**
   * Budops fork: the Markdown of a block image. `alt` keeps to one line and holds no
   * brackets, so the line reads back as the same image; the url is written like a link
   * destination.
   */
  fun imageMarkdown(image: BlockImage): String {
    val alt =
      image.alt
        .replace(Regex("[\\[\\]\r\n]"), " ")
        .replace(IMAGE_CHAR.toString(), "")
    return "![$alt](${linkDestination(image.url)})"
  }

  /**
   * A bare destination ends at the first whitespace and at an unbalanced ")", so a url
   * carrying either goes in angle brackets, where "<" and ">" need escaping as well.
   * Backslashes are doubled first, and line endings are percent-encoded: no form admits
   * one, and one reaching the output would break the line-count invariant. Mirrors the
   * web serializer.
   */
  private fun linkDestination(url: String): String {
    val escaped =
      url
        .replace("\\", "\\\\")
        .replace("\r", "%0D")
        .replace("\n", "%0A")
    if (escaped.none { it.isWhitespace() } && hasBalancedParens(escaped)) return escaped
    return "<" + escaped.replace("<", "\\<").replace(">", "\\>") + ">"
  }

  private fun hasBalancedParens(url: String): Boolean {
    var depth = 0
    for (char in url) {
      if (char == '(') {
        depth++
      } else if (char == ')' && --depth < 0) {
        return false
      }
    }
    return depth == 0
  }

  /**
   * What stands in for each U+FFFC of [text]: a block image's Markdown, or nothing for a
   * character no image block claims (pasted from elsewhere). Null when the text holds
   * none, the common case.
   */
  private fun imageReplacements(
    text: String,
    blockRanges: List<BlockRange>,
  ): Map<Int, String>? {
    if (text.indexOf(IMAGE_CHAR) < 0) return null
    val replacements = sortedMapOf<Int, String>()
    var at = text.indexOf(IMAGE_CHAR)
    while (at >= 0) {
      replacements[at] = ""
      at = text.indexOf(IMAGE_CHAR, at + 1)
    }
    for (block in blockRanges) {
      val image = block.image ?: continue
      if (block.type == BlockType.IMAGE && block.start in text.indices && text[block.start] == IMAGE_CHAR) {
        replacements[block.start] = imageMarkdown(image)
      }
    }
    return replacements
  }

  /** Splits each range around the image characters, so no delimiter wraps one. */
  private fun withoutImageCharacters(
    ranges: List<FormattingRange>,
    positions: Set<Int>,
  ): List<FormattingRange> {
    val result = ArrayList<FormattingRange>(ranges.size)
    for (range in ranges) {
      var start = range.start
      for (at in positions) {
        if (at < start || at >= range.end) continue
        if (at > start) result.add(FormattingRange(range.type, start, at, range.url))
        start = at + 1
      }
      if (range.end > start) result.add(FormattingRange(range.type, start, range.end, range.url))
    }
    return result
  }

  /**
   * Replaces the image characters of the serialized [markdown] in order: inline and block
   * serialization add delimiters and prefixes but never drop or reorder a character of
   * the text, so the n-th U+FFFC of the output is the n-th of the text.
   */
  private fun substituteImages(
    markdown: String,
    replacements: Map<Int, String>,
  ): String {
    val inOrder = replacements.values.iterator()
    val result = StringBuilder(markdown.length + replacements.size * 24)
    var written = 0
    var at = markdown.indexOf(IMAGE_CHAR)
    while (at >= 0 && inOrder.hasNext()) {
      result.append(markdown, written, at)
      result.append(inOrder.next())
      written = at + 1
      at = markdown.indexOf(IMAGE_CHAR, written)
    }
    result.append(markdown, written, markdown.length)
    return result.toString()
  }

  private fun serializeWithAnchors(
    text: String,
    ranges: List<FormattingRange>,
    blockRanges: List<BlockRange>,
    blockPrefixProvider: (BlockRange) -> String,
  ): String {
    val inlineMarkdown = serialize(text, ranges)
    if (blockRanges.isEmpty()) return inlineMarkdown

    // Block prefixes attach per line. Inline serialization only inserts inline
    // delimiters (never newlines), so the serialized output has the same line
    // count as the plain text — we map a block's plain-text range to line indices
    // and prefix the corresponding serialized lines.
    val plainLines = text.split("\n")
    val markdownLines = inlineMarkdown.split("\n").toMutableList()

    // Inline ranges are split at every newline, so delimiters never cross one and
    // the line partition is preserved.
    // If this ever breaks, prefixes would land on the wrong lines. Contract on
    // both platforms: log and fall back to inline-only output — a library must
    // not crash the host app over lost block prefixes.
    if (plainLines.size != markdownLines.size) {
      Log.e(TAG, "Block serialization line-count invariant violated: plain=${plainLines.size} markdown=${markdownLines.size}")
      return inlineMarkdown
    }

    // Plain-text character offset at the start of each line.
    val lineStartOffsets = IntArray(plainLines.size)
    var runningOffset = 0
    for (i in plainLines.indices) {
      lineStartOffsets[i] = runningOffset
      runningOffset += plainLines[i].length + 1 // +1 for the '\n' separator
    }

    for (blockRange in blockRanges) {
      val prefix = blockPrefixProvider(blockRange)
      if (prefix.isEmpty()) continue

      val isZeroLength = blockRange.length == 0
      val isListItem = blockRange.type in BlockType.LIST_ITEMS
      for (lineIndex in plainLines.indices) {
        val lineStart = lineStartOffsets[lineIndex]
        val lineEnd = lineStart + plainLines[lineIndex].length
        val overlaps = if (isZeroLength) lineStart == blockRange.start else lineEnd >= blockRange.start && lineStart < blockRange.end
        if (overlaps) {
          // A marker-only list line ("- " with no content) re-parses as a setext
          // underline for the previous line; emit an empty list line bare. An
          // empty "# " heading is valid ATX and keeps its prefix.
          if (isListItem && stripZwsp(plainLines[lineIndex]).isEmpty()) continue
          markdownLines[lineIndex] = prefix + markdownLines[lineIndex]
        }
      }
    }

    return markdownLines.joinToString("\n")
  }

  fun serialize(
    text: String,
    ranges: List<FormattingRange>,
  ): String {
    if (ranges.isEmpty()) return text

    val events = ArrayList<BoundaryEvent>(ranges.size * 2)
    for (range in ranges) {
      val rangeStart = range.start.coerceIn(0, text.length)
      val rangeEnd = range.end.coerceIn(0, text.length)

      // One delimiter pair per line. Block prefixes ("- ", "# ") attach per line,
      // so a span that crosses a newline crosses a block boundary: "- **One\n- Two**"
      // re-parses as two items with literal asterisks. Inside a single paragraph
      // the split is harmless — "**a**\n**b**" renders the same as "**a\nb**".
      var segmentStart = rangeStart
      for (index in rangeStart until rangeEnd) {
        if (text[index] == '\n') {
          addSegmentEvents(events, text, segmentStart, index, range)
          segmentStart = index + 1
        }
      }
      addSegmentEvents(events, text, segmentStart, rangeEnd, range)
    }

    events.sortWith(BOUNDARY_COMPARATOR)

    val markdown = StringBuilder(text.length + events.size * 4)
    var lastPosition = 0

    for (event in events) {
      val position = event.position.coerceAtMost(text.length)

      if (position > lastPosition) {
        markdown.append(text, lastPosition, position)
        lastPosition = position
      }

      if (event.isOpening) {
        markdown.append(openingDelimiter(event.type))
      } else {
        markdown.append(closingDelimiter(event.type, event.url))
      }
    }

    if (lastPosition < text.length) {
      markdown.append(text, lastPosition, text.length)
    }

    return markdown.toString()
  }

  private fun addSegmentEvents(
    events: MutableList<BoundaryEvent>,
    text: String,
    segmentStart: Int,
    segmentEnd: Int,
    range: FormattingRange,
  ) {
    var start = segmentStart
    var end = segmentEnd

    // Trim leading/trailing whitespace so delimiters hug non-whitespace content.
    // The empty-bullet ZWSP anchor is trimmed too: once stripped it would leave a
    // bare "****", which re-parses as a thematic break.
    while (start < end && isTrimmable(text[start])) start++
    while (end > start && isTrimmable(text[end - 1])) end--

    if (start >= end) return

    events.add(BoundaryEvent(start, true, range.type, range.url))
    events.add(BoundaryEvent(end, false, range.type, range.url))
  }

  private fun isTrimmable(char: Char): Boolean = char.isWhitespace() || char == ZWSP.single()

  private fun openingDelimiter(type: StyleType): String =
    when (type) {
      StyleType.BOLD -> "**"
      StyleType.ITALIC -> "*"
      StyleType.UNDERLINE -> "_"
      StyleType.STRIKETHROUGH -> "~~"
      StyleType.LINK -> "["
      StyleType.SPOILER -> "||"
    }

  private fun closingDelimiter(
    type: StyleType,
    url: String?,
  ): String =
    when (type) {
      StyleType.BOLD -> "**"
      StyleType.ITALIC -> "*"
      StyleType.UNDERLINE -> "_"
      StyleType.STRIKETHROUGH -> "~~"
      StyleType.LINK -> "](${url ?: ""})"
      StyleType.SPOILER -> "||"
    }

  // Lower value = outermost wrapper. Font styles wrap around structural styles (link).
  private fun nestingPriority(type: StyleType): Int =
    when (type) {
      StyleType.ITALIC -> 0
      StyleType.BOLD -> 1
      StyleType.UNDERLINE -> 2
      StyleType.STRIKETHROUGH -> 3
      StyleType.SPOILER -> 4
      StyleType.LINK -> 5
    }

  private data class BoundaryEvent(
    val position: Int,
    val isOpening: Boolean,
    val type: StyleType,
    val url: String?,
  )

  private val BOUNDARY_COMPARATOR =
    Comparator<BoundaryEvent> { a, b ->
      if (a.position != b.position) {
        return@Comparator a.position - b.position
      }
      // Closing events before opening events at the same position
      if (a.isOpening != b.isOpening) {
        return@Comparator if (a.isOpening) 1 else -1
      }
      // Among openings: outer first (lower priority emitted first)
      // Among closings: inner first (higher priority emitted first) — LIFO order
      if (a.isOpening) {
        nestingPriority(a.type) - nestingPriority(b.type)
      } else {
        nestingPriority(b.type) - nestingPriority(a.type)
      }
    }
}
