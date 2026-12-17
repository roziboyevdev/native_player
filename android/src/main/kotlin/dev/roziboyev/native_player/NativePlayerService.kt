package dev.roziboyev.native_player

import android.content.Intent
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/**
 * Keeps the process alive, and the media notification on screen, while a
 * player with background playback is in use.
 *
 * The players live in the plugin; this service only hosts the media session
 * that [PlaybackHub] points at the player currently in charge.
 */
class NativePlayerService : MediaSessionService() {

    override fun onCreate() {
        super.onCreate()
        PlaybackHub.onServiceCreated(this)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        PlaybackHub.session

    /** The app was swiped away from the recents: nothing is left to control it. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        PlaybackHub.onTaskRemoved()
        stopSelf()
    }

    override fun onDestroy() {
        PlaybackHub.onServiceDestroyed(this)
        super.onDestroy()
    }
}
