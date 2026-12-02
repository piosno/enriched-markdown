package com.swmansion.enriched.markdown.input

import com.swmansion.enriched.markdown.input.editing.ImageEditRules
import com.swmansion.enriched.markdown.input.editing.ImageKeyAction
import com.swmansion.enriched.markdown.input.formatting.MarkdownSerializer
import com.swmansion.enriched.markdown.input.model.BlockImage
import com.swmansion.enriched.markdown.input.model.BlockRange
import com.swmansion.enriched.markdown.input.model.BlockType
import com.swmansion.enriched.markdown.input.model.FormattingRange
import com.swmansion.enriched.markdown.input.model.StyleType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Budops fork: block images in the serializer and the pure edit rules. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class BlockImageSerializerTest {
  private fun serialize(
    text: String,
    ranges: List<FormattingRange>,
    blocks: List<BlockRange>,
  ): String = MarkdownSerializer.serialize(text, ranges, blocks) { "" }

  private fun image(
    at: Int,
    url: String,
    alt: String,
  ) = BlockRange(BlockType.IMAGE, at, at + 1, image = BlockImage(url, alt))

  @Test
  fun keepsOneLineNoBracketsAndAnEncodedUrl() {
    assertEquals(
      "![a  b  c](<file:///a b(1).jpg>)",
      MarkdownSerializer.imageMarkdown(BlockImage("file:///a b(1).jpg", "a [b]\nc")),
    )
    assertEquals("![](budops-photo:a)", MarkdownSerializer.imageMarkdown(BlockImage("budops-photo:a", "")))
    assertEquals("![x](<a)b>)", MarkdownSerializer.imageMarkdown(BlockImage("a)b", "x")))
  }

  @Test
  fun writesImagesBetweenLinesAndBlankLines() {
    val text = "$IMG\n$IMG\n\ntekst\n\n$IMG"
    assertEquals(
      "![A](budops-photo:a)\n![B](budops-photo:b)\n\ntekst\n\n![C](budops-photo:c)",
      serialize(
        text,
        emptyList(),
        listOf(image(0, "budops-photo:a", "A"), image(2, "budops-photo:b", "B"), image(12, "budops-photo:c", "C")),
      ),
    )
  }

  @Test
  fun writesNoStyleDelimitersAroundAnImage() {
    val text = "a\n$IMG\nb"
    assertEquals(
      "**a**\n![x](u)\n**b**",
      serialize(text, listOf(FormattingRange(StyleType.BOLD, 0, text.length)), listOf(image(2, "u", "x"))),
    )
  }

  @Test
  fun dropsAnObjectReplacementCharacterNoImageClaims() {
    assertEquals("ab", serialize("a${IMG}b", emptyList(), emptyList()))
  }

  @Test
  fun keepsListPrefixesOnTheLinesAroundAnImage() {
    val text = "punkt\n$IMG\ntekst"
    val markdown =
      MarkdownSerializer.serialize(
        text,
        emptyList(),
        listOf(BlockRange(BlockType.UNORDERED_LIST_ITEM, 0, 5), image(6, "budops-photo:a", "A")),
      ) { if (it.type == BlockType.UNORDERED_LIST_ITEM) "- " else "" }
    assertEquals("- punkt\n![A](budops-photo:a)\ntekst", markdown)
  }

  @Test
  fun backspaceSelectsStepsOrDropsAnEmptyLine() {
    val text = "a\n$IMG\nb"
    val isImage = { at: Int -> at == 2 }
    assertEquals(ImageKeyAction.Select(2), ImageEditRules.backspace(text, 3, isImage))
    assertEquals(ImageKeyAction.Select(2), ImageEditRules.backspace(text, 4, isImage))
    assertEquals(ImageKeyAction.Move(1), ImageEditRules.backspace(text, 2, isImage))
    assertEquals(ImageKeyAction.Delete(2, 3), ImageEditRules.backspace("a\n\n$IMG", 3) { it == 3 })
    assertNull(ImageEditRules.backspace(text, 1, isImage))
  }

  @Test
  fun deleteForwardMirrorsBackspace() {
    val text = "a\n$IMG\nb"
    val isImage = { at: Int -> at == 2 }
    assertEquals(ImageKeyAction.Select(2), ImageEditRules.deleteForward(text, 2, isImage))
    assertEquals(ImageKeyAction.Select(2), ImageEditRules.deleteForward(text, 1, isImage))
    assertEquals(ImageKeyAction.Move(4), ImageEditRules.deleteForward(text, 3, isImage))
    assertEquals(ImageKeyAction.Delete(1, 2), ImageEditRules.deleteForward("$IMG\n\na", 1) { it == 0 })
    assertNull(ImageEditRules.deleteForward(text, 5, isImage))
  }

  @Test
  fun placesAnInsertedImageOnItsOwnLine() {
    val atEnd = ImageEditRules.insertion("abc", 3, 3)
    assertEquals("\n$IMG\n", atEnd.insertedText)
    assertEquals(1, atEnd.imageOffset)
    assertEquals(3, atEnd.caretOffset)
    val inside = ImageEditRules.insertion("abcd", 2, 2)
    assertEquals("\n$IMG\n", inside.insertedText)
    val beforeLine = ImageEditRules.insertion("a\nb", 2, 2)
    assertEquals("$IMG\n", beforeLine.insertedText)
    val afterLine = ImageEditRules.insertion("a\nb", 1, 1)
    assertEquals("\n$IMG", afterLine.insertedText)
    assertEquals(3, afterLine.caretOffset)
  }

  @Test
  fun padsPastedTextNextToImages() {
    val text = "a\n$IMG\nb"
    val isImage = { at: Int -> at == 2 }
    assertEquals("\n" to "", ImageEditRules.insertionPadding(text, 3, 3, "z", { false }, isImage))
    assertEquals("" to "\n", ImageEditRules.insertionPadding(text, 2, 2, "z", { false }, isImage))
    assertEquals("\n" to "\n", ImageEditRules.insertionPadding("abc", 1, 1, IMG.toString(), { it == 0 }, { false }))
    assertEquals("" to "", ImageEditRules.insertionPadding("abc", 1, 1, "z", { false }, { false }))
  }

  private companion object {
    const val IMG = '￼'
  }
}
