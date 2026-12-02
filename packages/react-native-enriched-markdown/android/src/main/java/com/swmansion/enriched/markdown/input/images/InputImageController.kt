package com.swmansion.enriched.markdown.input.images

import android.graphics.Bitmap
import com.swmansion.enriched.markdown.input.EnrichedMarkdownTextInputView

/**
 * Budops fork: the image side of one input - its image props, the pictures it shows and
 * their loading. Main thread, except [contentWidthPx], which measurement reads.
 *
 * Pictures are loaded for every `uri` in `imageSources` (the map BUDOPS builds holds the
 * images of the note), and held here while the map names them, so the image spans the
 * formatter makes again after an edit draw them at once. A `uri` that fails is not
 * tried again by this input and reports `onImageError` once.
 */
class InputImageController(
  private val view: EnrichedMarkdownTextInputView,
) : InputImageHost {
  private var sources: Map<String, InputImageSource> = emptyMap()
  private var hiddenCaptions: Set<String> = emptySet()
  private var style: InputImageStyle? = null
  private var dirty = false

  private val bitmaps = HashMap<String, Bitmap>()
  private val loading = HashSet<String>()
  private val failed = HashSet<String>()

  @Volatile
  override var contentWidthPx: Int = 0

  var config: InputImageConfig = InputImageConfig.EMPTY
    private set

  val environment: InputImageEnvironment get() = InputImageEnvironment(config, this)

  override fun bitmapFor(uri: String): Bitmap? = if (uri.isEmpty()) null else bitmaps[uri]

  fun setSources(value: Map<String, InputImageSource>) {
    if (value == sources) return
    sources = value
    dirty = true
  }

  fun setHiddenCaptions(value: Set<String>) {
    if (value == hiddenCaptions) return
    hiddenCaptions = value
    dirty = true
  }

  fun setStyle(value: InputImageStyle) {
    if (value == style) return
    style = value
    dirty = true
  }

  /** Makes the props set since the last call current; true when anything changed. */
  fun commit(): Boolean {
    if (!dirty) return false
    dirty = false
    config = InputImageConfig(sources, hiddenCaptions, style ?: InputImageStyle.DEFAULT)
    return true
  }

  /**
   * Starts loading every picture the sources name that is neither here nor failed, and
   * lets go of pictures they no longer name. A picture already in the shared cache is
   * taken at once.
   */
  fun loadMissing() {
    val wanted = sources.values.mapTo(HashSet()) { it.uri }.apply { remove("") }
    bitmaps.keys.retainAll(wanted)
    for (uri in wanted) {
      if (uri in bitmaps || uri in loading || uri in failed) continue
      val cached = InputImageLoader.cached(uri)
      if (cached != null) {
        bitmaps[uri] = cached
        view.onImagePictureChanged(uri)
        continue
      }
      loading.add(uri)
      InputImageLoader.load(view.context, uri, targetWidth()) { bitmap -> onLoaded(uri, bitmap) }
    }
  }

  private fun targetWidth(): Int = contentWidthPx.takeIf { it > 0 } ?: view.resources.displayMetrics.widthPixels

  private fun onLoaded(
    uri: String,
    bitmap: Bitmap?,
  ) {
    loading.remove(uri)
    if (sources.values.none { it.uri == uri }) return
    if (bitmap == null) {
      if (failed.add(uri)) {
        for ((url, source) in sources) {
          if (source.uri == uri) view.eventEmitter.emitImageError(url)
        }
      }
      return
    }
    bitmaps[uri] = bitmap
    view.onImagePictureChanged(uri)
  }
}
