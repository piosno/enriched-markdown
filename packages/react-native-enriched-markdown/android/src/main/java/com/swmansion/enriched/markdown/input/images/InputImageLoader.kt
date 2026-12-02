package com.swmansion.enriched.markdown.input.images

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.LruCache
import androidx.core.graphics.scale
import com.swmansion.enriched.markdown.utils.text.ImageDownloader
import com.swmansion.enriched.markdown.utils.text.LocalImageLoader
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Budops fork: loads the pictures of block images in the input. http(s) goes through the
 * read component's [ImageDownloader] (OkHttp, disk cache, de-duplicated requests);
 * file://, content:// and the other local forms through [LocalImageLoader], off the
 * main thread. Every picture is scaled down to the width it is drawn at before it is
 * kept, so a 4000 px photo costs what the field shows.
 *
 * The aspect ratio of every picture that loaded stays in [sizes], read without locks by
 * measurement on the layout thread, so a measured image is as tall as the drawn one.
 */
object InputImageLoader {
  private const val TAG = "InputImageLoader"
  private const val CACHE_BYTES = 24 * 1024 * 1024

  private val mainHandler = Handler(Looper.getMainLooper())
  private val executor: ExecutorService =
    Executors.newFixedThreadPool(2) { runnable ->
      Thread(runnable, "enrm-input-images").apply { isDaemon = true }
    }

  // width / height of each uri that loaded.
  private val sizes = ConcurrentHashMap<String, Float>()

  // Scaled pictures, shared by inputs (an editor opened again shows them at once).
  private val cache =
    object : LruCache<String, Bitmap>(CACHE_BYTES) {
      override fun sizeOf(
        key: String,
        value: Bitmap,
      ): Int = value.allocationByteCount
    }

  private val inFlight = HashMap<String, MutableList<(Bitmap?) -> Unit>>()

  /** The width / height of the picture at [uri] once it has loaded, or null. */
  fun aspectRatioOf(uri: String): Float? = if (uri.isEmpty()) null else sizes[uri]

  /** A picture already loaded for [uri], or null. Main thread. */
  fun cached(uri: String): Bitmap? = cache.get(uri)

  /**
   * Loads [uri] scaled to at most [targetWidth] px wide; [callback] runs on the main
   * thread with the picture, or null when it cannot be loaded.
   */
  fun load(
    context: Context,
    uri: String,
    targetWidth: Int,
    callback: (Bitmap?) -> Unit,
  ) {
    val appContext = context.applicationContext
    synchronized(inFlight) {
      val waiting = inFlight[uri]
      if (waiting != null) {
        waiting.add(callback)
        return
      }
      inFlight[uri] = mutableListOf(callback)
    }
    val scheme = Uri.parse(uri).scheme?.lowercase()
    if (scheme == "http" || scheme == "https") {
      ImageDownloader.download(appContext, uri) { bitmap ->
        if (bitmap == null) {
          finish(uri, null)
        } else {
          executor.execute { finish(uri, scaled(bitmap, targetWidth)) }
        }
      }
    } else {
      executor.execute {
        val bitmap =
          try {
            LocalImageLoader.load(appContext, uri)?.let { scaled(it, targetWidth) }
          } catch (e: Exception) {
            Log.w(TAG, "Failed to load image: $uri", e)
            null
          }
        finish(uri, bitmap)
      }
    }
  }

  private fun scaled(
    bitmap: Bitmap,
    targetWidth: Int,
  ): Bitmap {
    if (targetWidth <= 0 || bitmap.width <= targetWidth) return bitmap
    val height = (bitmap.height.toLong() * targetWidth / bitmap.width).toInt().coerceAtLeast(1)
    return try {
      bitmap.scale(targetWidth, height)
    } catch (_: OutOfMemoryError) {
      bitmap
    }
  }

  private fun finish(
    uri: String,
    bitmap: Bitmap?,
  ) {
    if (bitmap != null && bitmap.width > 0 && bitmap.height > 0) {
      sizes[uri] = bitmap.width.toFloat() / bitmap.height
    }
    mainHandler.post {
      if (bitmap != null) cache.put(uri, bitmap)
      val callbacks = synchronized(inFlight) { inFlight.remove(uri) } ?: return@post
      callbacks.forEach { it(bitmap) }
    }
  }
}
