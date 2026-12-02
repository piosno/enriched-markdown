package com.swmansion.enriched.markdown.input.editing

import android.text.Editable
import com.swmansion.enriched.markdown.input.formatting.BlockStore
import com.swmansion.enriched.markdown.input.formatting.FormattingStore
import com.swmansion.enriched.markdown.input.model.IMAGE_CHAR

/**
 * Budops fork: applies the block image rules to an edit the text watcher reports after
 * the fact. The web input rewrites an edit before it lands; on Android the IME has
 * already changed the text, so the same outcome is reached by fixing the text up right
 * after it, inside the text-change pass (the same way list continuation does):
 *
 * - a deletion that took an image with its whole line takes the line break along;
 * - a deletion that would join an image's line with its neighbour keeps a line break;
 * - text typed, pasted or Entered next to an image moves to a line of its own;
 * - a U+FFFC no image block claims (typed, pasted, or restored by the framework's undo
 *   without its block) is deleted.
 *
 * Each fix-up mutates the buffer inside [EditPipelineHost.runAsATransaction] and
 * adjusts both stores, and returns the edit context widened to cover it, so the later
 * phases (pending styles, block continuation, link detection) see one edit.
 */
class ImageEditCoordinator(
  private val formattingStore: FormattingStore,
  private val blockStore: BlockStore,
  private val host: EditPipelineHost,
) {
  /**
   * Run right after the stores followed the edit. [deletedImage] says whether the
   * deleted text held a block image, read from the store before it was adjusted.
   * [setCaret] receives the caret position the rules chose, if any.
   */
  fun applyAfterEdit(
    context: EditContext,
    deletedImage: Boolean,
    setCaret: (Int) -> Unit,
  ): EditContext {
    val editable = host.editable ?: return context
    var start = context.editStart
    var deleted = context.deletedLength
    var inserted = context.insertedLength
    if (start < 0 || start + inserted > editable.length) return context

    if (inserted == 0 && deleted > 0) {
      val atLineStart = start == 0 || editable[start - 1] == NEWLINE
      val atLineEnd = start == editable.length || editable[start] == NEWLINE
      if (deletedImage && atLineStart && atLineEnd && editable.isNotEmpty()) {
        // A deleted image takes its line along: deleting only what was on the line
        // would leave an empty line where the image stood.
        // The caret follows the deletion on its own.
        if (start < editable.length) {
          delete(editable, start)
        } else {
          start--
          delete(editable, start)
        }
        deleted++
      } else if (isImageAt(editable, start - 1) && start < editable.length && editable[start] != NEWLINE) {
        // A deletion that would join an image's line with the line under it keeps the
        // line break between them; the caret moves past it on its own.
        insertNewline(editable, start)
        inserted = 1
      } else if (isImageAt(editable, start) && start > 0 && editable[start - 1] != NEWLINE) {
        insertNewline(editable, start)
        inserted = 1
        setCaret(start)
      }
    } else if (inserted > 0) {
      val imageBefore = isImageAt(editable, start - 1)
      val imageAfter = isImageAt(editable, start + inserted)
      if (imageBefore && editable[start] != NEWLINE) {
        // The caret, at the end of the typed text, moves along with it.
        insertNewline(editable, start)
        inserted++
      }
      val end = start + inserted
      if (imageAfter && editable[end - 1] != NEWLINE) {
        // The caret stays at the end of what was typed, above the image.
        insertNewline(editable, end)
        inserted++
        setCaret(end)
      } else if (imageAfter && !imageBefore && inserted == 1 && editable[start] == NEWLINE) {
        // Enter in front of an image: a new line above it, the caret on it.
        setCaret(start)
      }
    }

    if (start == context.editStart && deleted == context.deletedLength && inserted == context.insertedLength) {
      return context
    }
    return context.copy(
      editStart = start,
      deletedLength = deleted,
      insertedLength = inserted,
      preEditText = editable.toString(),
    )
  }

  /**
   * Deletes every U+FFFC that does not start a block image. Run once the block store is
   * normalized (which drops an image block whose line no longer holds only its
   * character). Returns [context] shifted for what went inside or before the edit.
   */
  fun stripOrphanImageChars(context: EditContext): EditContext {
    val editable = host.editable ?: return context
    var start = context.editStart
    var inserted = context.insertedLength
    var at = lastIndexOfImageChar(editable, editable.length - 1)
    var changed = false
    while (at >= 0) {
      if (!blockStore.isImageAt(at, editable)) {
        delete(editable, at)
        changed = true
        when {
          at < start -> start--
          at < start + inserted -> inserted--
        }
      }
      at = lastIndexOfImageChar(editable, at - 1)
    }
    if (!changed) return context
    blockStore.normalizeToLineBounds(editable)
    return context.copy(editStart = start, insertedLength = inserted, preEditText = editable.toString())
  }

  private fun lastIndexOfImageChar(
    text: CharSequence,
    from: Int,
  ): Int {
    var index = from.coerceAtMost(text.length - 1)
    while (index >= 0 && text[index] != IMAGE_CHAR) index--
    return index
  }

  private fun isImageAt(
    editable: Editable,
    position: Int,
  ): Boolean = blockStore.isImageAt(position, editable)

  private fun insertNewline(
    editable: Editable,
    at: Int,
  ) {
    host.runAsATransaction { editable.insert(at, NEWLINE.toString()) }
    formattingStore.adjustForEdit(at, 0, 1)
    blockStore.adjustForEdit(at, 0, 1)
  }

  private fun delete(
    editable: Editable,
    at: Int,
  ) {
    host.runAsATransaction { editable.delete(at, at + 1) }
    formattingStore.adjustForEdit(at, 1, 0)
    blockStore.adjustForEdit(at, 1, 0)
  }

  private companion object {
    const val NEWLINE = '\n'
  }
}
