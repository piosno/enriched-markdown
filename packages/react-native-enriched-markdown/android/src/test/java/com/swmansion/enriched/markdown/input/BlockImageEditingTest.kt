package com.swmansion.enriched.markdown.input

import android.view.inputmethod.EditorInfo
import com.swmansion.enriched.markdown.input.editing.EditPhase
import com.swmansion.enriched.markdown.input.formatting.MarkdownSerializer
import com.swmansion.enriched.markdown.input.model.BlockImage
import com.swmansion.enriched.markdown.input.model.BlockRange
import com.swmansion.enriched.markdown.input.model.BlockType
import com.swmansion.enriched.markdown.input.model.StyleType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * Budops fork: editing around block images - the rules of the web input's
 * `web-input-image-editing.test.ts` (except undo, which the Android input has not), as
 * the view applies them to keys, typed text and commands. md4c is native, so the text
 * is loaded as plain text with its image blocks instead of being parsed.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class BlockImageEditingTest {
  private val view = EnrichedMarkdownTextInputView(RuntimeEnvironment.getApplication())

  // `text` with "#" standing for each image's U+FFFC, in order of [images].
  private fun load(
    text: String,
    vararg images: BlockImage,
  ) {
    val plain = text.replace('#', IMG)
    val starts = plain.indices.filter { plain[it] == IMG }
    view.editSession.scoped(EditPhase.Importing) {
      view.formattingStore.clearAll()
      view.blockStore.setRanges(starts.zip(images).map { (at, image) -> BlockRange(BlockType.IMAGE, at, at + 1, image = image) })
      view.setText(plain)
      view.setSelection(plain.length)
    }
    view.applyFormatting()
  }

  private fun caret(at: Int) = view.setSelection(at)

  private fun type(text: String) {
    for (char in text) {
      val start = minOf(view.selectionStart, view.selectionEnd)
      val end = maxOf(view.selectionStart, view.selectionEnd)
      view.text!!.replace(start, end, char.toString())
    }
  }

  // What a keyboard does for Backspace when the image rules do not take it.
  private fun backspace() {
    if (view.handleImageBackspace()) return
    val start = minOf(view.selectionStart, view.selectionEnd)
    val end = maxOf(view.selectionStart, view.selectionEnd)
    if (start != end) view.text!!.delete(start, end) else if (start > 0) view.text!!.delete(start - 1, start)
  }

  private fun deleteForward() {
    if (view.handleImageDeleteForward()) return
    val start = minOf(view.selectionStart, view.selectionEnd)
    val end = maxOf(view.selectionStart, view.selectionEnd)
    if (start != end) view.text!!.delete(start, end) else if (start < view.text!!.length) view.text!!.delete(start, start + 1)
  }

  private fun markdown(): String =
    MarkdownSerializer.serialize(
      view.text.toString(),
      view.allFormattingRangesForSerialization(),
      view.blockStore.allRanges,
    ) { block -> view.formatter.handlerForBlock(block.type)?.markdownLinePrefix(block) ?: "" }

  private fun value(): String = view.text.toString().replace(IMG, '#')

  @Test
  fun writesTheImageBackOnItsLine() {
    load("a\n#\nb", X)
    assertEquals("a\n![X](u)\nb", markdown())
  }

  @Test
  fun selectsTheImageFirstThenDeletesItWithItsLine() {
    load("a\n#\nb", X)
    caret(3)
    backspace()
    assertEquals(2, view.selectionStart)
    assertEquals(3, view.selectionEnd)
    assertEquals("a\n![X](u)\nb", markdown())
    backspace()
    assertEquals("a\nb", markdown())
    assertEquals(2, view.selectionStart)
  }

  @Test
  fun selectsTheImageFromTheStartOfTheLineUnderIt() {
    load("a\n#\nb", X)
    caret(4)
    backspace()
    assertEquals("a\n![X](u)\nb", markdown())
    assertEquals(X, view.selectedImage()?.image)
    backspace()
    assertEquals("a\nb", markdown())
  }

  @Test
  fun stepsToTheLineAboveInsteadOfJoiningIt() {
    load("a\n#", X)
    caret(2)
    backspace()
    assertEquals("a\n![X](u)", markdown())
    assertEquals(1, view.selectionStart)
    type("b")
    assertEquals("ab\n![X](u)", markdown())
  }

  @Test
  fun dropsAnEmptyLineAboveTheImage() {
    load("a\n\n#", X)
    caret(3)
    backspace()
    assertEquals("a\n![X](u)", markdown())
  }

  @Test
  fun selectsWithDeleteFromInFrontOfTheImageOrTheEndOfTheLineAbove() {
    load("a\n#\nb", X)
    caret(1)
    deleteForward()
    assertEquals("a\n![X](u)\nb", markdown())
    assertEquals(2, view.selectionStart)
    deleteForward()
    assertEquals("a\nb", markdown())
  }

  @Test
  fun keepsTheLineBreakWhenTheKeyboardDeletesIt() {
    // A keyboard that deletes the line break above the image itself.
    load("a\n#", X)
    view.setSelection(2)
    view.text!!.delete(1, 2)
    assertEquals("a\n![X](u)", markdown())
    assertEquals(1, view.selectionStart)
  }

  @Test
  fun takesTheLineAlongWhenTheKeyboardDeletesTheImage() {
    load("a\n#\nb", X)
    view.setSelection(2, 3)
    view.text!!.delete(2, 3)
    assertEquals("a\nb", markdown())
    assertEquals("a\nb", value())
  }

  @Test
  fun deletesASelectedImageWithText() {
    load("a\n#\nbc", X)
    view.setSelection(2, 5)
    backspace()
    assertEquals("a\nc", markdown())
  }

  @Test
  fun movesTextTypedAfterTheImageToALineOfItsOwn() {
    load("a\n#\nb", X)
    caret(3)
    type("z")
    assertEquals("a\n![X](u)\nz\nb", markdown())
    type("y")
    assertEquals("a\n![X](u)\nzy\nb", markdown())
  }

  @Test
  fun movesTextTypedBeforeTheImageToALineOfItsOwn() {
    load("a\n#\nb", X)
    caret(2)
    type("z")
    assertEquals("a\nz\n![X](u)\nb", markdown())
    assertEquals(3, view.selectionStart)
    type("y")
    assertEquals("a\nzy\n![X](u)\nb", markdown())
  }

  @Test
  fun opensALineAboveOrBelowWithEnter() {
    load("#", X)
    caret(1)
    type("\n")
    assertEquals("#\n", value())
    caret(0)
    type("\n")
    assertEquals(0, view.selectionStart)
    type("Przed")
    assertEquals("Przed\n![X](u)\n", markdown())
  }

  @Test
  fun opensALineUnderASelectedImageWithEnter() {
    load("a\n#\nb", X)
    view.setSelection(2, 3)
    view.onCreateInputConnection(EditorInfo())!!.commitText("\n", 1)
    assertEquals("a\n![X](u)\n\nb", markdown())
    assertEquals(4, view.selectionStart)
  }

  @Test
  fun deletesASelectedImageAKeyboardDeletesByCollapsingTheSelection() {
    // What Gboard does for Backspace over a selection.
    load("a\n#\nb", X)
    view.setSelection(2, 3)
    val connection = view.onCreateInputConnection(EditorInfo())!!
    connection.beginBatchEdit()
    connection.setSelection(3, 3)
    connection.deleteSurroundingText(1, 0)
    connection.endBatchEdit()
    assertEquals("a\nb", markdown())
  }

  @Test
  fun selectsTheImageWhenAKeyboardSendsBackspaceAfterIt() {
    load("a\n#\nb", X)
    caret(3)
    view.onCreateInputConnection(EditorInfo())!!.deleteSurroundingText(1, 0)
    assertEquals(X, view.selectedImage()?.image)
    assertEquals("a\n![X](u)\nb", markdown())
  }

  @Test
  fun replacesASelectedImageWithTypedText() {
    load("a\n#\nb", X)
    view.setSelection(2, 3)
    type("z")
    assertEquals("a\nz\nb", markdown())
  }

  @Test
  fun dropsATypedObjectReplacementCharacter() {
    load("ab")
    caret(1)
    view.text!!.insert(1, "x${IMG}y")
    assertEquals("axyb", value())
    assertEquals("axyb", markdown())
  }

  @Test
  fun leavesAnImageLineOutOfListAndHeadingToggles() {
    load("a\n#\nb", X)
    view.setSelection(0, view.text!!.length)
    view.toggleUnorderedList()
    assertEquals("- a\n![X](u)\n- b", markdown())
    view.toggleHeading(2)
    assertEquals("## a\n![X](u)\n## b", markdown())
  }

  @Test
  fun writesNoStyleAroundAnImage() {
    load("a\n#\nb", X)
    view.setSelection(0, view.text!!.length)
    view.toggleInlineStyle(StyleType.BOLD)
    assertEquals("**a**\n![X](u)\n**b**", markdown())
  }

  @Test
  fun insertsAnImageOnItsOwnLineWithTheCaretOnTheLineUnderIt() {
    load("abc")
    caret(3)
    view.insertImage("budops-photo:x", "Zdjęcie")
    assertEquals("abc\n#\n", value())
    assertEquals("abc\n![Zdjęcie](budops-photo:x)\n", markdown())
    type("Po:")
    assertEquals("abc\n![Zdjęcie](budops-photo:x)\nPo:", markdown())
  }

  @Test
  fun splitsALineToInsertAnImage() {
    load("abcd")
    caret(2)
    view.insertImage("u", "A")
    assertEquals("ab\n#\ncd", value())
    assertEquals(5, view.selectionStart)
  }

  @Test
  fun changesTheCaptionOfASelectedImage() {
    load("#", BlockImage("u", "Zdjęcie"))
    view.setSelection(0, 1)
    view.insertImage("u", "Zbrojenie przed wylaniem")
    assertEquals("![Zbrojenie przed wylaniem](u)", markdown())
    assertEquals(0, view.selectionStart)
    assertEquals(1, view.selectionEnd)
  }

  @Test
  fun removesTheSelectedImageWithItsLine() {
    load("a\n#\nb", X)
    view.setSelection(0, 1)
    view.removeImage()
    assertEquals("a\n![X](u)\nb", markdown())
    view.setSelection(2, 3)
    view.removeImage()
    assertEquals("a\nb", markdown())
  }

  @Test
  fun removesTheLastImageWithTheLineBreakAboveIt() {
    load("a\n#", X)
    view.setSelection(2, 3)
    view.removeImage()
    assertEquals("a", markdown())
  }

  @Test
  fun reportsTheSelectedImage() {
    load("a\n#\nb", X)
    caret(2)
    assertNull(view.selectedImage())
    view.setSelection(2, 3)
    assertEquals(2, view.selectedImage()?.start)
    assertTrue(view.isImageAt(2))
    assertFalse(view.isImageAt(0))
  }

  @Test
  fun copiesASelectedImageAsItsMarkdown() {
    load("a\n#\nb", X)
    view.setSelection(2, 3)
    assertEquals("![X](u)", view.markdownForSelectedRange())
  }

  private companion object {
    const val IMG = '￼'
    val X = BlockImage("u", "X")
  }
}
