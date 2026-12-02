package com.swmansion.enriched.markdown.input.editing

import com.swmansion.enriched.markdown.input.model.IMAGE_CHAR

/**
 * Budops fork: what Backspace or Delete does at a caret next to a block image, before
 * any text is deleted.
 */
sealed interface ImageKeyAction {
  /** Select the image starting at [start] (its one character). */
  data class Select(
    val start: Int,
  ) : ImageKeyAction

  /** Move the caret to [to], deleting nothing. */
  data class Move(
    val to: Int,
  ) : ImageKeyAction

  /** Delete `[start, end)` (an empty line next to an image). */
  data class Delete(
    val start: Int,
    val end: Int,
  ) : ImageKeyAction
}

/** Budops fork: where `insertImage` puts a block image over a selection. */
data class ImageInsertion(
  /** The U+FFFC with the line breaks it needs. */
  val insertedText: String,
  /** The image's offset within [insertedText]. */
  val imageOffset: Int,
  /** Where the caret lands, relative to the selection start. */
  val caretOffset: Int,
)

/**
 * Budops fork: the edit rules around block images, a port of the web input's
 * `ImageEdits.ts`. A block image is a line holding exactly one U+FFFC; these keep text
 * off that line and take the line along when the image goes. Pure, so each rule is
 * tested on its own.
 */
object ImageEditRules {
  private const val NEWLINE = '\n'

  /**
   * What Backspace does at [caret] next to an image: select the image (right after it,
   * or at the start of the line under it), or - with the caret in front of an image -
   * drop an empty line above it or step to the end of the line above. Null when no
   * image is involved.
   */
  fun backspace(
    text: CharSequence,
    caret: Int,
    isImageAt: (Int) -> Boolean,
  ): ImageKeyAction? {
    if (caret > 0 && isImageAt(caret - 1)) return ImageKeyAction.Select(caret - 1)
    if (caret > 1 && text[caret - 1] == NEWLINE && isImageAt(caret - 2)) return ImageKeyAction.Select(caret - 2)
    if (caret > 0 && isImageAt(caret)) {
      val emptyLineAbove = text[caret - 1] == NEWLINE && (caret == 1 || text[caret - 2] == NEWLINE)
      return if (emptyLineAbove) ImageKeyAction.Delete(caret - 1, caret) else ImageKeyAction.Move(caret - 1)
    }
    return null
  }

  /** The mirror of [backspace] for Delete. */
  fun deleteForward(
    text: CharSequence,
    caret: Int,
    isImageAt: (Int) -> Boolean,
  ): ImageKeyAction? {
    if (isImageAt(caret)) return ImageKeyAction.Select(caret)
    if (caret < text.length && text[caret] == NEWLINE && isImageAt(caret + 1)) return ImageKeyAction.Select(caret + 1)
    if (caret > 0 && caret < text.length && isImageAt(caret - 1) && text[caret] == NEWLINE) {
      val emptyLineBelow = caret + 1 == text.length || text[caret + 1] == NEWLINE
      return if (emptyLineBelow) ImageKeyAction.Delete(caret, caret + 1) else ImageKeyAction.Move(caret + 1)
    }
    return null
  }

  /**
   * Where a block image goes for `insertImage` over `[start, end)`: always on a line of
   * its own (splitting the line when needed), the caret at the start of the line under
   * it - an existing line, or a new empty one when the image is last.
   */
  fun insertion(
    text: CharSequence,
    start: Int,
    end: Int,
  ): ImageInsertion {
    val atLineStart = start == 0 || text[start - 1] == NEWLINE
    val atLineEnd = end == text.length || text[end] == NEWLINE
    val before = if (atLineStart) "" else NEWLINE.toString()
    val after = if (atLineEnd && end < text.length) "" else NEWLINE.toString()
    val insertedText = before + IMAGE_CHAR + after
    val caretOffset = if (after.isNotEmpty()) insertedText.length else insertedText.length + 1
    return ImageInsertion(insertedText, before.length, caretOffset)
  }

  /**
   * The range that deletes the image at [at] with its line: the line break after it, or
   * - for the last line - the one before it. The text around stays as it was.
   */
  fun lineDeletion(
    text: CharSequence,
    at: Int,
  ): Pair<Int, Int> =
    when {
      at + 1 < text.length && text[at + 1] == NEWLINE -> at to at + 2
      at > 0 && text[at - 1] == NEWLINE -> at - 1 to at + 1
      else -> at to at + 1
    }

  /**
   * Line breaks that keep block images on lines of their own when [inserted] (already
   * parsed) replaces `[start, end)` of [text]: one in front when it starts with an image
   * away from a line start, or lands right after an image; one after it when it ends
   * with an image away from a line end, or lands right before an image.
   */
  fun insertionPadding(
    text: CharSequence,
    start: Int,
    end: Int,
    inserted: CharSequence,
    insertedImageAt: (Int) -> Boolean,
    isImageAt: (Int) -> Boolean,
  ): Pair<String, String> {
    if (inserted.isEmpty()) return "" to ""
    val atLineStart = start == 0 || text[start - 1] == NEWLINE
    val atLineEnd = end == text.length || text[end] == NEWLINE
    val prefix =
      (insertedImageAt(0) && !atLineStart) ||
        (start > 0 && isImageAt(start - 1) && inserted[0] != NEWLINE)
    val suffix =
      (insertedImageAt(inserted.length - 1) && !atLineEnd) ||
        (end < text.length && isImageAt(end) && inserted[inserted.length - 1] != NEWLINE)
    return (if (prefix) NEWLINE.toString() else "") to (if (suffix) NEWLINE.toString() else "")
  }
}
