package dev.roziboyev.native_player

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * One audio focus for all players of the plugin.
 *
 * Each ExoPlayer asking on its own would make two players of the same app
 * silence each other. Shared, they can sound together, and all of them still
 * give way to a phone call or to another app that starts playing.
 */
internal class AudioFocus(context: Context, private val listener: Listener) :
    AudioManager.OnAudioFocusChangeListener {

    interface Listener {
        /** Pauses the players that are sounding and returns them. */
        fun pauseForFocusLoss(): List<PlayerInstance>

        fun resumeAfterFocusLoss(players: List<PlayerInstance>)
    }

    private val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private var held = false

    /** Paused by a short loss (a notification, a call); they resume when it ends. */
    private var waiting: List<PlayerInstance> = emptyList()

    private val request: AudioFocusRequest? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build(),
                )
                .setOnAudioFocusChangeListener(this, handler)
                .build()
        } else {
            null
        }

    /**
     * [wanted]: some player wants to sound. Returns false when the system
     * does not allow sound right now (a call is going on).
     */
    fun update(wanted: Boolean): Boolean {
        if (wanted) {
            if (held) return true
            waiting = emptyList()
            held = acquire() == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            return held
        }
        // While players wait for a short loss to end, the request stays in
        // place: that is how the system tells when it is over.
        if (waiting.isEmpty()) release()
        return true
    }

    /** [player] was paused or closed on purpose: it must not resume by itself. */
    fun forget(player: PlayerInstance) {
        if (waiting.isEmpty()) return
        waiting = waiting - player
    }

    override fun onAudioFocusChange(change: Int) {
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> {
                held = true
                val resumed = waiting
                waiting = emptyList()
                if (resumed.isNotEmpty()) listener.resumeAfterFocusLoss(resumed)
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                held = false
                waiting = listener.pauseForFocusLoss()
            }
            AudioManager.AUDIOFOCUS_LOSS -> {
                held = false
                waiting = emptyList()
                listener.pauseForFocusLoss()
                release()
            }
            // AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK: the system lowers the volume itself.
        }
    }

    @Suppress("DEPRECATION")
    private fun acquire(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.requestAudioFocus(request!!)
        } else {
            manager.requestAudioFocus(this, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        }

    @Suppress("DEPRECATION")
    private fun release() {
        held = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.abandonAudioFocusRequest(request!!)
        } else {
            manager.abandonAudioFocus(this)
        }
    }
}
