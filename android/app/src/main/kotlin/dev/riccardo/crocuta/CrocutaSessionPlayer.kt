package dev.riccardo.crocuta

import android.net.Uri
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/**
 * Crocuta's player reflection for the Media3 session: it plays nothing,
 * it tells the system what mpv is playing and passes it the commands
 * (`play`, `pause`, `next`, `previous`, `seek`) the way the Control
 * Center does on iPhone.
 *
 * Next and previous, for Media3, are neighbouring tracks in the playlist:
 * there are two placeholders on either side of the real one, so the keys
 * exist and end up in [handleSeek]. What "previous" means (restart or go
 * back to the previous track) is decided by the app, as with the button
 * in the player.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class CrocutaSessionPlayer(
    private val send: (String, Double?) -> Unit,
) : SimpleBasePlayer(Looper.getMainLooper()) {

    data class Info(
        val id: String,
        val title: String,
        val artist: String,
        val artworkUrl: String?,
        val positionMs: Long,
        val durationMs: Long,
        val playing: Boolean,
        val hasNext: Boolean,
        val hasPrevious: Boolean,
    )

    private var info: Info? = null

    fun show(next: Info?) {
        info = next
        invalidateState()
    }

    fun isPlayingNow() = info?.playing == true

    private val commands = Player.Commands.Builder()
        .addAll(
            COMMAND_PLAY_PAUSE,
            COMMAND_STOP,
            COMMAND_SEEK_TO_NEXT,
            COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            COMMAND_SEEK_TO_PREVIOUS,
            COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            COMMAND_GET_CURRENT_MEDIA_ITEM,
            COMMAND_GET_METADATA,
            COMMAND_GET_TIMELINE,
        )
        .build()

    override fun getState(): State {
        val i = info
            ?: return State.Builder()
                .setAvailableCommands(commands)
                .setPlaybackState(STATE_IDLE)
                .build()
        val metadata = MediaMetadata.Builder()
            .setTitle(i.title)
            .setArtist(i.artist)
            .setDisplayTitle(i.title)
            .setArtworkUri(i.artworkUrl?.takeIf { it.isNotEmpty() }?.let(Uri::parse))
            .build()
        val current = MediaItemData.Builder(i.id)
            .setMediaItem(MediaItem.Builder().setMediaId(i.id).setMediaMetadata(metadata).build())
            .setMediaMetadata(metadata)
            .setDurationUs(if (i.durationMs > 0) i.durationMs * 1000 else C.TIME_UNSET)
            .setIsSeekable(i.durationMs > 0)
            .build()
        val playlist = buildList {
            if (i.hasPrevious) add(placeholder("previous:${i.id}"))
            add(current)
            if (i.hasNext) add(placeholder("next:${i.id}"))
        }
        return State.Builder()
            .setAvailableCommands(commands)
            .setPlaylist(playlist)
            .setCurrentMediaItemIndex(if (i.hasPrevious) 1 else 0)
            .setContentPositionMs(
                PositionSupplier.getExtrapolating(i.positionMs, if (i.playing) 1f else 0f)
            )
            .setPlayWhenReady(i.playing, PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setPlaybackState(STATE_READY)
            .build()
    }

    private fun placeholder(uid: String) = MediaItemData.Builder(uid)
        .setMediaItem(MediaItem.Builder().setMediaId(uid).build())
        .build()

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        send(if (playWhenReady) "play" else "pause", null)
        // Immediately as asked: the real state arrives from the app a
        // moment later.
        info = info?.copy(playing = playWhenReady)
        return Futures.immediateVoidFuture()
    }

    override fun handleStop(): ListenableFuture<*> {
        send("pause", null)
        info = info?.copy(playing = false)
        return Futures.immediateVoidFuture()
    }

    override fun handleSeek(
        mediaItemIndex: Int,
        positionMs: Long,
        seekCommand: Int,
    ): ListenableFuture<*> {
        when (seekCommand) {
            COMMAND_SEEK_TO_NEXT, COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> send("next", null)
            COMMAND_SEEK_TO_PREVIOUS, COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> send("previous", null)
            COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM, COMMAND_SEEK_TO_DEFAULT_POSITION -> {
                send("seek", positionMs.coerceAtLeast(0) / 1000.0)
                info = info?.copy(positionMs = positionMs.coerceAtLeast(0))
            }
        }
        return Futures.immediateVoidFuture()
    }
}
