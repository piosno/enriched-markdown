package com.swmansion.enriched.markdown.input.events

import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.WritableMap
import com.facebook.react.uimanager.events.Event

class OnChangeStateEvent(
  surfaceId: Int,
  viewId: Int,
  private val isBold: Boolean,
  private val isItalic: Boolean,
  private val isUnderline: Boolean,
  private val isStrikethrough: Boolean,
  private val isSpoiler: Boolean,
  private val isLink: Boolean,
  private val linkDestination: String,
  private val headingLevel: Int,
  private val isUnorderedList: Boolean,
  private val unorderedListDepth: Int,
  private val isOrderedList: Boolean,
  private val orderedListDepth: Int,
  // Budops fork: the block image the selection is exactly on.
  private val image: ImageState = ImageState.NONE,
) : Event<OnChangeStateEvent>(surfaceId, viewId) {
  /** Budops fork: `start` is -1 and the strings empty when no image is selected. */
  data class ImageState(
    val isActive: Boolean,
    val url: String,
    val alt: String,
    val start: Int,
  ) {
    companion object {
      val NONE = ImageState(false, "", "", -1)
    }
  }

  override fun getEventName(): String = EVENT_NAME

  override fun getEventData(): WritableMap =
    Arguments.createMap().apply {
      putMap(
        "bold",
        Arguments.createMap().apply { putBoolean("isActive", isBold) },
      )
      putMap(
        "italic",
        Arguments.createMap().apply { putBoolean("isActive", isItalic) },
      )
      putMap(
        "underline",
        Arguments.createMap().apply { putBoolean("isActive", isUnderline) },
      )
      putMap(
        "strikethrough",
        Arguments.createMap().apply { putBoolean("isActive", isStrikethrough) },
      )
      putMap(
        "spoiler",
        Arguments.createMap().apply { putBoolean("isActive", isSpoiler) },
      )
      putMap(
        "link",
        Arguments.createMap().apply {
          putBoolean("isActive", isLink)
          putString("destination", linkDestination)
        },
      )
      putMap(
        "heading",
        Arguments.createMap().apply {
          putBoolean("isActive", headingLevel > 0)
          putInt("level", headingLevel)
        },
      )
      putMap(
        "unorderedList",
        Arguments.createMap().apply {
          putBoolean("isActive", isUnorderedList)
          putInt("depth", unorderedListDepth)
        },
      )
      putMap(
        "orderedList",
        Arguments.createMap().apply {
          putBoolean("isActive", isOrderedList)
          putInt("depth", orderedListDepth)
        },
      )
      putMap(
        "image",
        Arguments.createMap().apply {
          putBoolean("isActive", image.isActive)
          putString("url", image.url)
          putString("alt", image.alt)
          putInt("start", image.start)
        },
      )
    }

  companion object {
    const val EVENT_NAME = "onChangeState"
  }
}
