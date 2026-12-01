package dev.riccardo.crocuta

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.util.Log
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Il brano di adesso fuori dall'app: notifica, schermata di blocco, tasti
 * delle cuffie e del Bluetooth. Il gemello Android di
 * NowPlayingController.swift, sugli stessi canali.
 *
 * La musica la suona mpv, nell'app; qui c'e' solo il suo riflesso,
 * [CrocutaSessionPlayer], dentro una sessione di Media3 tenuta da
 * [PlaybackService]. Il servizio tiene viva l'app mentre suona a schermo
 * spento, e la sessione disegna la notifica da se'.
 *
 * Fa anche quello che un lettore deve al sistema: si ferma se un'altra
 * app prende l'audio (una chiamata, un video) e quando si staccano le
 * cuffie.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
object NowPlaying {
    private var context: Context? = null
    private var remote: MethodChannel? = null
    private var controller: ListenableFuture<MediaController>? = null

    val player: CrocutaSessionPlayer by lazy { CrocutaSessionPlayer(::send) }

    fun register(context: Context, messenger: BinaryMessenger) {
        this.context = context.applicationContext
        remote = MethodChannel(messenger, "crocuta/remote_commands")
        MethodChannel(messenger, "crocuta/now_playing").setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args != null) update(args)
                    result.success(null)
                }
                "clear" -> {
                    clear()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** L'app si chiude: via la notifica e il servizio. */
    fun detach() {
        clear()
        controller?.let { MediaController.releaseFuture(it) }
        controller = null
        context?.let { it.stopService(Intent(it, PlaybackService::class.java)) }
        remote = null
    }

    private fun send(command: String, position: Double? = null) {
        remote?.invokeMethod(command, position?.let { mapOf("position" to it) })
    }

    private fun update(args: Map<*, *>) {
        val playing = args["playing"] as? Boolean == true
        player.show(
            CrocutaSessionPlayer.Info(
                id = args["id"] as? String ?: (args["title"] as? String ?: ""),
                title = args["title"] as? String ?: "",
                artist = args["artist"] as? String ?: "",
                artworkUrl = args["artworkUrl"] as? String,
                positionMs = ((args["position"] as? Number)?.toDouble() ?: 0.0).times(1000).toLong(),
                durationMs = ((args["duration"] as? Number)?.toDouble() ?: 0.0).times(1000).toLong(),
                playing = playing,
                hasNext = args["hasNext"] as? Boolean != false,
                hasPrevious = args["hasPrevious"] as? Boolean != false,
            )
        )
        if (playing) {
            connect()
            holdAudio()
        } else if (!pausedForFocus) {
            releaseAudio()
        }
    }

    private fun clear() {
        player.show(null)
        releaseAudio()
    }

    /**
     * Ci si collega alla sessione: e' questo che avvia [PlaybackService].
     * Una volta sola, al primo brano che suona.
     */
    private fun connect() {
        val ctx = context ?: return
        if (controller != null) return
        val token = SessionToken(ctx, ComponentName(ctx, PlaybackService::class.java))
        controller = MediaController.Builder(ctx, token).buildAsync()
    }

    // --- L'audio condiviso con le altre app ---

    private var focus: AudioFocusRequest? = null
    private var pausedForFocus = false
    private var noisyRegistered = false

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                // Un'altra app suona per conto suo: ci si ferma e basta.
                pausedForFocus = false
                send("pause")
                releaseAudio()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                // Una chiamata, un messaggio vocale: si riprende dopo.
                if (player.isPlayingNow()) {
                    pausedForFocus = true
                    send("pause")
                }
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                if (pausedForFocus) {
                    pausedForFocus = false
                    send("play")
                }
            }
        }
    }

    /** Le cuffie staccate: la musica non deve uscire dall'altoparlante. */
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(c: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) send("pause")
        }
    }

    private fun holdAudio() {
        val ctx = context ?: return
        pausedForFocus = false
        if (!noisyRegistered) {
            val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
            if (Build.VERSION.SDK_INT >= 33) {
                ctx.registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                ctx.registerReceiver(noisy, filter)
            }
            noisyRegistered = true
        }
        if (focus != null || Build.VERSION.SDK_INT < 26) return
        val audio = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setWillPauseWhenDucked(false)
            .setOnAudioFocusChangeListener(focusListener)
            .build()
        if (audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            focus = request
        } else {
            Log.i("Crocuta", "audio: focus non concesso")
        }
    }

    private fun releaseAudio() {
        val ctx = context ?: return
        if (noisyRegistered) {
            try { ctx.unregisterReceiver(noisy) } catch (_: Exception) {}
            noisyRegistered = false
        }
        val request = focus ?: return
        focus = null
        if (Build.VERSION.SDK_INT >= 26) {
            (ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager).abandonAudioFocusRequest(request)
        }
    }
}
