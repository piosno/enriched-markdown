package com.swmansion.enriched.markdown.input.model

/**
 * A block-level element occupying a paragraph/line range. Mirrors [FormattingRange]
 * but for block scope: the range always covers whole lines.
 *
 * Deliberately NOT a data class: [start]/[end] mutate as edits shift ranges, so
 * value-based equals/hashCode would silently break set/map lookups. Identity
 * semantics are the safe default for a mutable model.
 *
 * @property type the block kind (PARAGRAPH is the implicit default).
 * @property start inclusive start offset, in plain-text characters.
 * @property end exclusive end offset, in plain-text characters.
 * @property level generic integer payload, 0 by default. Headings use it for the
 *   H-level (1-6); list items use it for nesting depth.
 * @property ordinal 1-based position of an ordered list item among its adjacent
 *   siblings at the same depth; recomputed by the store's list-metadata pass.
 * @property image Budops fork: the `url` and `alt` of an [BlockType.IMAGE] block, set on
 *   (and only on) one.
 */
class BlockRange(
  val type: BlockType,
  override var start: Int,
  override var end: Int,
  var level: Int = 0,
  var ordinal: Int = 1,
  val image: BlockImage? = null,
) : MutableRangeBounds {
  val length: Int get() = end - start

  fun copy(): BlockRange = BlockRange(type, start, end, level, ordinal, image)

  /** A copy at other bounds, payload included (clipboard clipping). */
  fun copy(
    start: Int,
    end: Int,
  ): BlockRange = BlockRange(type, start, end, level, ordinal, image)

  /** Budops fork: whether this is a block image carrying its payload. */
  val isImage: Boolean get() = type == BlockType.IMAGE && image != null
}

/**
 * Budops fork: what a block image (a line holding only `![alt](url)`) carries.
 * Immutable, so ranges and their copies can share it.
 */
data class BlockImage(
  val url: String,
  val alt: String,
)
