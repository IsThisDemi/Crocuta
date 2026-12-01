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
 * Il soggetto di un'immagine staccato dallo sfondo, per le copertine in
 * rilievo (vedi lib/services/subject_lift.dart): il gemello Android di
 * SubjectLifter.swift, con ML Kit di Google invece di Vision.
 *
 * Il modello lo tiene Google Play services, non l'app: si scarica la prima
 * volta che serve. Finche' non c'e' (o su un telefono senza Play services)
 * il calcolo da' errore, e l'app riprova con la copertina successiva.
 *
 * Torna un PNG grande quanto l'immagine, trasparente fuori dal soggetto, o
 * niente se il soggetto non c'e' o non serve, con la stessa misura del Mac.
 */
object SubjectLifter {
    /** Il lato piu' lungo con cui si lavora, come su Mac e iPhone. */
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
        // Il modello si chiede subito, non alla prima copertina: senza,
        // le prime copertine restano piatte finche' non e' arrivato.
        try {
            ModuleInstall.getClient(context)
                .installModules(ModuleInstallRequest.newBuilder().addApi(segmenter).build())
                .addOnFailureListener { Log.i("Crocuta", "rilievo: modello non installato ($it)") }
        } catch (e: Exception) {
            Log.i("Crocuta", "rilievo: Play services non disponibili ($e)")
        }
    }

    private fun lift(bytes: ByteArray): ByteArray? {
        val image = decode(bytes) ?: return null
        val result = Tasks.await(segmenter.process(InputImage.fromBitmap(image, 0)))
        val mask = result.foregroundConfidenceMask ?: return null
        // Quanta parte dell'immagine e' soggetto, un pixel ogni quattro per
        // lato. Meno di un ventesimo: non si vedrebbe. Piu' di quattro
        // quinti: non e' un soggetto, e' tutta l'immagine.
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

    /** L'immagine non piu' grande di [MAX_SIDE], senza decodificarla intera. */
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
