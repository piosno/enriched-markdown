package com.swmansion.enriched.markdown.input.events

import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.WritableMap
import com.facebook.react.uimanager.events.Event

/** Budops fork: a tap on a block image, which the input selects first. */
class OnImagePressEvent(
  surfaceId: Int,
  viewId: Int,
  private val url: String,
  private val alt: String,
  private val start: Int,
) : Event<OnImagePressEvent>(surfaceId, viewId) {
  override fun getEventName(): String = EVENT_NAME

  override fun getEventData(): WritableMap =
    Arguments.createMap().apply {
      putString("url", url)
      putString("alt", alt)
      putInt("start", start)
    }

  companion object {
    const val EVENT_NAME = "onImagePress"
  }
}
