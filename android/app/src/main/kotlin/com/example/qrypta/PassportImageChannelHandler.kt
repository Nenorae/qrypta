package com.example.qrypta

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import com.gemalto.jp2.JP2Decoder
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Handles MethodChannel calls to decode ICAO 9303 DG2 JPEG 2000 (.jp2 / .j2k)
 * portrait bytes into lossless PNG bytes via OpenJPEG (jp2-android).
 */
class PassportImageChannelHandler(
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != METHOD_DECODE_JP2) {
            result.notImplemented()
            return
        }

        val jp2Bytes = call.argument<ByteArray>("bytes")
        if (jp2Bytes == null || jp2Bytes.isEmpty()) {
            result.error(
                "INVALID_ARGS",
                "Payload byte JPEG 2000 kosong atau tidak ditemukan.",
                null,
            )
            return
        }

        executor.execute {
            try {
                val bitmap: Bitmap? = JP2Decoder(jp2Bytes).decode()
                if (bitmap == null || bitmap.width <= 0 || bitmap.height <= 0) {
                    mainHandler.post {
                        result.error(
                            "JP2_DECODE_FAILED",
                            "Decoder OpenJPEG mengembalikan bitmap kosong/null.",
                            null,
                        )
                    }
                    return@execute
                }

                val pngBytes = ByteArrayOutputStream().use { stream ->
                    val compressed = bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
                    bitmap.recycle()
                    if (!compressed) {
                        throw IllegalStateException("Gagal mengompresi bitmap hasil dekode ke PNG.")
                    }
                    stream.toByteArray()
                }

                mainHandler.post {
                    result.success(pngBytes)
                }
            } catch (e: Throwable) {
                mainHandler.post {
                    result.error(
                        "JP2_DECODE_ERROR",
                        e.message ?: "Gagal mendekode gambar JPEG 2000.",
                        null,
                    )
                }
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        executor.shutdownNow()
    }

    companion object {
        const val CHANNEL_NAME = "com.example.qrypta/passport_image"
        const val METHOD_DECODE_JP2 = "decodeJpeg2000ToPng"
    }
}
