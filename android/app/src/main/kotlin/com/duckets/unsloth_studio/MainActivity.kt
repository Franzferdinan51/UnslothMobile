package com.duckets.unsloth_studio

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val videoChannel = "com.duckets.unsloth/video_frames"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, videoChannel)
            .setMethodCallHandler { call, result ->
                if (call.method != "extractFrames") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                val count = call.argument<Int>("count") ?: 6
                val maxHeight = call.argument<Int>("maxHeight") ?: 512
                if (path == null) {
                    result.error("BAD_ARGS", "path is required", null)
                    return@setMethodCallHandler
                }
                thread(name = "video-frames") {
                    try {
                        val retriever = MediaMetadataRetriever()
                        try {
                            retriever.setDataSource(path)
                            val durMs = retriever
                                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                                ?.toLongOrNull() ?: 0L
                            val n = when {
                                durMs <= 0L -> 1
                                durMs < 2500L -> 2
                                else -> count
                            }
                            val frames = ArrayList<ByteArray>()
                            for (i in 0 until n) {
                                val atUs = if (n == 1) 0L else ((durMs - 120).coerceAtLeast(0L) * i / (n - 1)) * 1000L
                                val bmp = retriever.getFrameAtTime(atUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: continue
                                val scaled = if (bmp.height > maxHeight) {
                                    val w = (bmp.width.toFloat() * maxHeight / bmp.height).toInt().coerceAtLeast(1)
                                    Bitmap.createScaledBitmap(bmp, w, maxHeight, true)
                                } else bmp
                                val bos = ByteArrayOutputStream()
                                scaled.compress(Bitmap.CompressFormat.JPEG, 80, bos)
                                frames.add(bos.toByteArray())
                                if (scaled !== bmp) scaled.recycle()
                                bmp.recycle()
                            }
                            runOnUiThread {
                                result.success(mapOf("durationMs" to durMs, "frames" to frames))
                            }
                        } finally {
                            retriever.release()
                        }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("EXTRACT_FAILED", e.message, null) }
                    }
                }
            }
    }
}
