package com.swmansion.enriched.markdown.input.formatting

import com.swmansion.enriched.markdown.input.model.BlockImage
import com.swmansion.enriched.markdown.input.model.BlockRange
import com.swmansion.enriched.markdown.input.model.BlockType
import com.swmansion.enriched.markdown.input.model.IMAGE_CHAR
import com.swmansion.enriched.markdown.input.model.MAX_LIST_DEPTH
import java.util.Collections

/**
 * Stores the block-level (paragraph-scoped) ranges for the editor, mirroring
 * [FormattingStore]. Unlike inline ranges, block ranges never overlap: at most
 * one block covers any given paragraph, and ranges are kept normalized to
 * whole-line boundaries.
 */
class BlockStore {
  private val ranges = mutableListOf<BlockRange>()

  val allRanges: List<BlockRange> get() = Collections.unmodifiableList(ranges)

  /**
   * Returns the block whose paragraph starts exactly at [lineStart], or null.
   * [ranges] is kept sorted by `start`, so this is an O(log n) binary search —
   * the single lookup the view funnels through instead of the linear
   * `allRanges.firstOrNull { it.start == lineStart }` scans it used to repeat.
   * Relies on the one-block-per-paragraph invariant (starts are unique).
   */
  fun blockStartingAt(lineStart: Int): BlockRange? {
    var lo = 0
    var hi = ranges.size - 1
    while (lo <= hi) {
      val mid = (lo + hi) ushr 1
      val start = ranges[mid].start
      when {
        start < lineStart -> lo = mid + 1
        start > lineStart -> hi = mid - 1
        else -> return ranges[mid]
      }
    }
    return null
  }

  /**
   * Budops fork: whether [position] holds a block image's character - the start of an
   * [BlockType.IMAGE] block carrying its payload, with U+FFFC at that position of [text].
   */
  fun isImageAt(
    position: Int,
    text: CharSequence,
  ): Boolean {
    if (position < 0 || position >= text.length || text[position] != IMAGE_CHAR) return false
    return blockStartingAt(position)?.isImage == true
  }

  /** Budops fork: the block image starting at [position], or null (see [isImageAt]). */
  fun imageAt(
    position: Int,
    text: CharSequence,
  ): BlockRange? = if (isImageAt(position, text)) blockStartingAt(position) else null

  /** Budops fork: whether a block image starts within `[start, end)`, read before an edit adjusts the store. */
  fun containsImageStart(
    start: Int,
    end: Int,
  ): Boolean = ranges.any { it.isImage && it.start >= start && it.start < end }

  /**
   * Incoming ranges are trusted to be non-overlapping and line-scoped — the
   * parser owns that invariant (md4c block structure never overlaps at the same
   * nesting level, and nested containers are not yet mapped). Revisit
   * enforcement here if a container block type (list, blockquote) is added.
   */
  fun setRanges(newRanges: List<BlockRange>) {
    ranges.clear()
    ranges.addAll(newRanges.sortedBy { it.start })
    recomputeListMetadata()
  }

  fun clearAll() {
    ranges.clear()
  }

  /**
   * Sets/replaces the block on every paragraph the given range touches, expanding
   * to whole-line boundaries within [text]. Removes any block previously covering
   * those paragraphs.
   */
  fun setBlock(
    type: BlockType,
    level: Int,
    paragraphStart: Int,
    paragraphEnd: Int,
    text: CharSequence,
    image: BlockImage? = null,
  ) {
    val (start, end) = paragraphBounds(paragraphStart, paragraphEnd, text)
    if (type == BlockType.IMAGE) {
      // Budops fork: a block image needs its line to hold exactly its character.
      if (image == null || end != start + 1 || text[start] != IMAGE_CHAR) return
    } else if (ranges.any { it.type == BlockType.IMAGE && it.start == start }) {
      // Budops fork: a block image is its line; heading and list toggles pass over it.
      return
    }
    removeBlocksOverlapping(start, end)
    // An anchored block (heading, list item) on an empty line is kept as a zero-length
    // anchor (see adjustForEdit); other blocks need real content.
    if (end < start || (end == start && type !in BlockType.ANCHORED)) return

    val block = BlockRange(type, start, end, level, image = if (type == BlockType.IMAGE) image else null)
    ranges.add(sortedInsertionIndex(ranges, start), block)
  }

  /**
   * Clears any block on the paragraphs the given range touches (reverting them to
   * the implicit paragraph default).
   */
  fun removeBlock(
    paragraphStart: Int,
    paragraphEnd: Int,
    text: CharSequence,
  ) {
    val (start, end) = paragraphBounds(paragraphStart, paragraphEnd, text)
    // Budops fork: toggling a heading or list off leaves block images alone; an image
    // goes only with its character.
    removeBlocksOverlapping(start, end, keepImages = true)
  }

  /**
   * Shifts/clips block ranges to follow a text edit (see [RangeEditAdjustment]),
   * with anchored-block (heading / list item) persistence layered on top: a block
   * deleted exactly to its end collapses to a zero-length anchor at the edit
   * location (its line survives), and existing anchors shift/keep/drop with their
   * line. The view's prune/normalize pass reconciles anchors against the final text.
   */
  fun adjustForEdit(
    editLocation: Int,
    deletedLength: Int,
    insertedLength: Int,
  ) {
    if (deletedLength == 0 && insertedLength == 0) return

    val deleteEnd = editLocation + deletedLength
    val delta = insertedLength - deletedLength

    val anchors = ranges.filter { it.length == 0 && it.type in BlockType.ANCHORED }
    ranges.removeAll { it.length == 0 }

    // At most one range can end exactly at deleteEnd, so this restores at most
    // one collapsed block.
    val collapsed =
      ranges.firstOrNull {
        it.type in BlockType.ANCHORED && it.start >= editLocation && it.end == deleteEnd
      }

    // Budops fork: a block image is its one character. Text typed or Entered in front of
    // it never joins it (it would take the image's line), and text typed over it
    // replaces it rather than inheriting the block.
    RangeEditAdjustment.adjustForEdit(
      ranges,
      editLocation,
      deletedLength,
      insertedLength,
      inheritsReplacementAtStart = { it.type != BlockType.IMAGE },
      growsAtStartOnInsert = { it.type != BlockType.IMAGE },
    )

    for (anchor in anchors) {
      when {
        anchor.start <= editLocation -> { /* keeps its position */ }

        anchor.start >= deleteEnd -> {
          anchor.start += delta
          anchor.end = anchor.start
        }

        else -> {
          continue // the anchor's line was deleted
        }
      }
      ranges.add(sortedInsertionIndex(ranges, anchor.start), anchor)
    }

    if (collapsed != null && collapsed !in ranges) {
      ranges.add(
        sortedInsertionIndex(ranges, editLocation),
        BlockRange(collapsed.type, editLocation, editLocation, collapsed.level),
      )
    }
  }

  /**
   * Clips the block starting at [lineStart] back to that line. Unlike
   * [normalizeToLineBounds] it leaves other ranges and list depths alone, so it
   * is safe mid-edit, before every line has its block.
   */
  fun clipToLine(
    lineStart: Int,
    text: CharSequence,
  ) {
    val block = blockStartingAt(lineStart) ?: return
    val (_, lineEnd) = paragraphBounds(lineStart, lineStart, text)
    if (block.end > lineEnd) block.end = lineEnd
  }

  /**
   * Snaps every stored range to the line bounds of its start position.
   * Absorbs edge-typed chars, clips split ranges to first line, drops
   * duplicates. On an empty line an anchored block (heading, list item)
   * persists as a zero-length anchor; any other collapsed range is dropped.
   * List depths are clamped so an item nests at most one level under the
   * previous adjacent item (CommonMark cannot represent orphan nesting).
   * Call after [adjustForEdit] once [text] is final. Idempotent.
   */
  fun normalizeToLineBounds(text: CharSequence) {
    if (ranges.isEmpty()) return

    var previousEnd = -1
    val iterator = ranges.listIterator()
    while (iterator.hasNext()) {
      val range = iterator.next()
      val (lineStart, lineEnd) = paragraphBounds(range.start, range.start, text)
      val isEmptyLine = lineEnd == lineStart
      // Budops fork: a block image lives only on a line holding exactly its character;
      // the edit rules keep text off that line, so this only drops a block whose
      // character went.
      val brokenImage =
        range.type == BlockType.IMAGE &&
          (range.image == null || lineEnd != lineStart + 1 || text[lineStart] != IMAGE_CHAR)
      if ((isEmptyLine && range.type !in BlockType.ANCHORED) || lineStart <= previousEnd || brokenImage) {
        // Dedup: drop a range that resolves to an already-claimed paragraph. This is
        // a legitimate self-heal path (a heading anchor and the block it merges into
        // can briefly share a start after a line-join), so it is deliberately silent.
        iterator.remove()
        continue
      }
      range.start = lineStart
      range.end = lineEnd
      previousEnd = lineEnd
    }

    recomputeListMetadata()
  }

  /**
   * Clamps list depths to valid ancestry (an item nests at most one level under
   * the previous adjacent list item — CommonMark cannot represent orphan nesting)
   * and renumbers ordered items among their adjacent same-depth, same-type run.
   */
  private fun recomputeListMetadata() {
    var prevEnd = -2
    var prevDepth = -1
    val counters = IntArray(MAX_LIST_DEPTH + 2)
    val counterTypes = arrayOfNulls<BlockType>(MAX_LIST_DEPTH + 2)
    for (range in ranges) {
      if (range.type !in BlockType.LIST_ITEMS) {
        prevDepth = -1
        continue
      }
      val adjacent = prevDepth >= 0 && range.start == prevEnd + 1
      if (!adjacent) {
        counters.fill(0)
        counterTypes.fill(null)
      }
      val maxDepth = if (adjacent) prevDepth + 1 else 0
      if (range.level > maxDepth) range.level = maxDepth
      val depth = range.level
      for (i in depth + 1..MAX_LIST_DEPTH + 1) {
        counters[i] = 0
        counterTypes[i] = null
      }
      if (counterTypes[depth] != range.type) {
        counters[depth] = 0
        counterTypes[depth] = range.type
      }
      counters[depth]++
      range.ordinal = counters[depth]
      prevEnd = range.end
      prevDepth = range.level
    }
  }

  /**
   * Drops any stored block overlapping `[start, end)`. Blocks never partially
   * overlap, so a touched block is removed wholesale; a zero-length anchor is
   * dropped when it sits within the bounds (so toggle-off clears an empty line).
   */
  private fun removeBlocksOverlapping(
    start: Int,
    end: Int,
    keepImages: Boolean = false,
  ) {
    ranges.removeAll {
      !(keepImages && it.type == BlockType.IMAGE) &&
        ((it.end > start && it.start < end) || (it.length == 0 && it.start in start..end))
    }
  }

  /** Expands a selection to cover whole lines (line-scoped block boundaries). */
  private fun paragraphBounds(
    rangeStart: Int,
    rangeEnd: Int,
    text: CharSequence,
  ): Pair<Int, Int> {
    if (text.isEmpty()) return 0 to 0

    val clampedStart = rangeStart.coerceIn(0, text.length)
    val clampedEnd = rangeEnd.coerceIn(clampedStart, text.length)

    var lineStart = clampedStart
    while (lineStart > 0 && text[lineStart - 1] != '\n') lineStart--

    var lineEnd = clampedEnd
    while (lineEnd < text.length && text[lineEnd] != '\n') lineEnd++

    return lineStart to lineEnd
  }
}
