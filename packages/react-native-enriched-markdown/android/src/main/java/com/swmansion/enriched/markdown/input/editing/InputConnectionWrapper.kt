package com.swmansion.enriched.markdown.input.editing

import android.os.SystemClock
import android.view.KeyEvent
import android.view.inputmethod.InputConnection
import com.swmansion.enriched.markdown.input.EnrichedMarkdownTextInputView
import android.view.inputmethod.InputConnectionWrapper as AndroidInputConnectionWrapper

/**
 * Intercepts IME traffic for two purposes: atomic link deletion (a backspace
 * right after a link removes the whole link) and the `onKeyPress` event.
 *
 * Key derivation mirrors React Native's ReactEditTextInputConnectionWrapper.
 * Soft keyboards don't report discrete key presses; the pressed key is inferred
 * from InputConnection side effects:
 * - [setComposingText] receives the whole composing region, not a one-character
 *   diff, so the key is derived from cursor movement: a cursor that moved
 *   backwards (or stayed put while collapsing a selection) means "Backspace",
 *   otherwise the key is the character left of the cursor.
 * - [commitText] with an empty string means "Backspace"; short strings (a char,
 *   or a surrogate pair) are the key itself; longer strings are autocomplete
 *   insertions, not key presses.
 * - [deleteSurroundingText] is a backspace with nothing to compose.
 * - [sendKeyEvent] is used by some keyboards (e.g. SwiftKey) for delete/enter
 *   and by number-pad keys.
 * IMEs wrap composed-word commits in a batch edit that ends with the actual
 * user input, so during a batch only the last inferred key is emitted at
 * [endBatchEdit]. Newlines are normalized to "Enter".
 */
class InputConnectionWrapper(
  target: InputConnection,
  private val editText: EnrichedMarkdownTextInputView,
) : AndroidInputConnectionWrapper(target, false) {
  var isBatchEdit = false
    private set

  private var pendingKey: String? = null

  // Budops fork: keyboards (Gboard) delete a selection by collapsing it to one end and
  // deleting the characters next to the caret. For a selected block image that Backspace
  // would otherwise read as one in front of the image - which selects it again - so the
  // collapse is remembered for the delete that follows it.
  private var collapsedImageStart = -1
  private var collapsedImageAt = 0L

  override fun setSelection(
    start: Int,
    end: Int,
  ): Boolean {
    val selectedImage = editText.selectedImage()?.start ?: -1
    val result = super.setSelection(start, end)
    val collapsesImage = selectedImage >= 0 && start == end && (start == selectedImage || start == selectedImage + 1)
    collapsedImageStart = if (collapsesImage) selectedImage else -1
    collapsedImageAt = SystemClock.uptimeMillis()
    return result
  }

  // The image the keyboard just collapsed a selection of, when [beforeLength] /
  // [afterLength] delete exactly it.
  private fun takeCollapsedImage(
    beforeLength: Int,
    afterLength: Int,
  ): Int {
    val image = collapsedImageStart
    collapsedImageStart = -1
    if (image < 0 || SystemClock.uptimeMillis() - collapsedImageAt > COLLAPSE_WINDOW_MS) return -1
    val caret = editText.selectionStart
    if (caret != editText.selectionEnd) return -1
    val deletesImage =
      (beforeLength == 1 && afterLength == 0 && caret == image + 1) ||
        (beforeLength == 0 && afterLength == 1 && caret == image)
    return if (deletesImage && editText.isImageAt(image)) image else -1
  }

  override fun beginBatchEdit(): Boolean {
    isBatchEdit = true
    return super.beginBatchEdit()
  }

  override fun endBatchEdit(): Boolean {
    isBatchEdit = false
    pendingKey?.let {
      dispatchKeyPress(it)
      pendingKey = null
    }
    return super.endBatchEdit()
  }

  override fun setComposingText(
    text: CharSequence,
    newCursorPosition: Int,
  ): Boolean {
    collapsedImageStart = -1
    val previousSelectionStart = editText.selectionStart
    val previousSelectionEnd = editText.selectionEnd

    val consumed = super.setComposingText(text, newCursorPosition)

    val currentSelectionStart = editText.selectionStart
    val noPreviousSelection = previousSelectionStart == previousSelectionEnd
    val cursorDidNotMove = currentSelectionStart == previousSelectionStart
    val cursorMovedBackwardsOrAtBeginningOfInput =
      currentSelectionStart < previousSelectionStart || currentSelectionStart <= 0

    val key =
      if (cursorMovedBackwardsOrAtBeginningOfInput || (!noPreviousSelection && cursorDidNotMove)) {
        BACKSPACE_KEY_VALUE
      } else {
        codePointBeforeCursor(currentSelectionStart)
      }
    if (key.isNotEmpty()) {
      dispatchKeyPressOrEnqueue(key)
    }
    return consumed
  }

  private fun codePointBeforeCursor(cursor: Int): String {
    val content = editText.text ?: return ""
    val end = cursor.coerceAtMost(content.length)
    if (end < 1) return ""
    return String(Character.toChars(Character.codePointBefore(content, end)))
  }

  override fun commitText(
    text: CharSequence,
    newCursorPosition: Int,
  ): Boolean {
    collapsedImageStart = -1
    if (text.toString() == NEWLINE_RAW_VALUE) editText.moveCaretOffSelectedImage()
    val key = text.toString()
    if (key.length <= 2) {
      dispatchKeyPressOrEnqueue(key.ifEmpty { BACKSPACE_KEY_VALUE })
    }
    return super.commitText(text, newCursorPosition)
  }

  override fun deleteSurroundingText(
    beforeLength: Int,
    afterLength: Int,
  ): Boolean {
    dispatchKeyPress(BACKSPACE_KEY_VALUE)
    // Budops fork: a selected image the keyboard is deleting goes with its line; next to a
    // block image Backspace selects it first (and Delete, which some keyboards send as
    // deleteSurroundingText(0, 1), likewise).
    val collapsedImage = takeCollapsedImage(beforeLength, afterLength)
    if (collapsedImage >= 0) {
      editText.deleteImageWithLine(collapsedImage)
      return true
    }
    if (beforeLength == 1 && afterLength == 0 && editText.handleImageBackspace()) {
      return true
    }
    if (beforeLength == 0 && afterLength == 1 && editText.handleImageDeleteForward()) {
      return true
    }
    if (beforeLength == 1 && afterLength == 0 && editText.deleteLinkBeforeCursor()) {
      return true
    }
    return super.deleteSurroundingText(beforeLength, afterLength)
  }

  override fun sendKeyEvent(event: KeyEvent): Boolean {
    if (event.action == KeyEvent.ACTION_DOWN) {
      val isNumberKey = event.unicodeChar in 48..57
      when (event.keyCode) {
        KeyEvent.KEYCODE_DEL -> dispatchKeyPress(BACKSPACE_KEY_VALUE)
        KeyEvent.KEYCODE_ENTER -> dispatchKeyPress(ENTER_KEY_VALUE)
        else -> if (isNumberKey) dispatchKeyPress(event.number.toString())
      }
      // Budops fork: block images first, see deleteSurroundingText and commitText.
      if (event.keyCode == KeyEvent.KEYCODE_ENTER) editText.moveCaretOffSelectedImage()
      if (event.keyCode == KeyEvent.KEYCODE_DEL && editText.handleImageBackspace()) {
        return true
      }
      if (event.keyCode == KeyEvent.KEYCODE_FORWARD_DEL && editText.handleImageDeleteForward()) {
        return true
      }
      if (event.keyCode == KeyEvent.KEYCODE_DEL && editText.deleteLinkBeforeCursor()) {
        return true
      }
    }
    return super.sendKeyEvent(event)
  }

  private fun dispatchKeyPressOrEnqueue(key: String) {
    if (isBatchEdit) {
      pendingKey = key
    } else {
      dispatchKeyPress(key)
    }
  }

  private fun dispatchKeyPress(key: String) {
    val resolved =
      when (key) {
        NEWLINE_RAW_VALUE -> ENTER_KEY_VALUE
        TAB_RAW_VALUE -> TAB_KEY_VALUE
        else -> key
      }
    editText.eventEmitter.emitKeyPress(resolved)
  }

  companion object {
    // How long after collapsing a selected image a delete still belongs to it.
    private const val COLLAPSE_WINDOW_MS = 300L
    private const val NEWLINE_RAW_VALUE = "\n"
    private const val TAB_RAW_VALUE = "\t"
    private const val BACKSPACE_KEY_VALUE = "Backspace"
    private const val ENTER_KEY_VALUE = "Enter"
    private const val TAB_KEY_VALUE = "Tab"
  }
}
