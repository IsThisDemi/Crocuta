package dev.riccardo.crocuta

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenter
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * The subject of an image cut out from the background, for the raised
 * covers (see lib/services/subject_lift.dart): the Android twin of
 * SubjectLifter.swift, with Google's ML Kit instead of Vision.
 *
 * The model is kept by Google Play services, not the app: it's downloaded
 * the first time it's needed. Until it's there (or on a phone without Play
 * services) the computation fails, and the app retries with the next cover.
 *
 * Returns a PNG as large as the image, transparent outside the subject, or
 * nothing if there is no subject or it is not needed, as on the Mac.
 */
object SubjectLifter {
    /** The longest side to work at, as on Mac and iPhone. */
    private const val MAX_SIDE = 1024

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private val segmenter: SubjectSegmenter by lazy {
        SubjectSegmentation.getClient(
            SubjectSegmenterOptions.Builder()
                .enableForegroundConfidenceMask()
                .enableForegroundBitmap()
                .build()
        )
    }

    fun register(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "crocuta/subject").setMethodCallHandler { call, result ->
            val bytes = call.arguments as? ByteArray
            if (call.method != "lift" || bytes == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            worker.execute {
                try {
                    val png = lift(bytes)
                    main.post { result.success(png) }
                } catch (e: Exception) {
                    main.post { result.error("lift", e.message, null) }
                }
            }
        }
        // The model is requested right away, not at the first cover: without
        // it, the first covers stay flat until it has arrived.
        try {
            ModuleInstall.getClient(context)
                .installModules(ModuleInstallRequest.newBuilder().addApi(segmenter).build())
                .addOnFailureListener { Log.i("Crocuta", "lift: model not installed ($it)") }
        } catch (e: Exception) {
            Log.i("Crocuta", "lift: Play services unavailable ($e)")
        }
    }

    private fun lift(bytes: ByteArray): ByteArray? {
        val image = decode(bytes) ?: return null
        val result = Tasks.await(segmenter.process(InputImage.fromBitmap(image, 0)))
        val mask = result.foregroundConfidenceMask ?: return null
        // How much of the image is subject, one pixel in four per
        // side. Less than a twentieth: it wouldn't be visible. More than four
        // fifths: it's not a subject, it's the whole image.
        val w = image.width
        val h = image.height
        var sum = 0.0
        var count = 0
        for (y in 0 until h step 4) {
            for (x in 0 until w step 4) {
                sum += mask.get(y * w + x)
                count++
            }
        }
        val coverage = if (count == 0) 0.0 else sum / count
        if (coverage <= 0.05 || coverage >= 0.8) return null
        val subject = result.foregroundBitmap ?: return null
        return ByteArrayOutputStream().use {
            subject.compress(Bitmap.CompressFormat.PNG, 100, it)
            it.toByteArray()
        }
    }

    /** The image no larger than [MAX_SIDE], without decoding it whole. */
    private fun decode(bytes: ByteArray): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= MAX_SIDE) sample *= 2
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        val side = max(bitmap.width, bitmap.height)
        if (side <= MAX_SIDE) return bitmap
        val k = MAX_SIDE.toFloat() / side
        return Bitmap.createScaledBitmap(
            bitmap,
            (bitmap.width * k).roundToInt(),
            (bitmap.height * k).roundToInt(),
            true,
        )
    }
}
