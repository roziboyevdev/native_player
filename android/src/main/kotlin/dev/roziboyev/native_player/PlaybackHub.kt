package dev.roziboyev.native_player

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.media3.session.MediaSession

/**
 * The app's single media session and the foreground service behind it.
 *
 * The session follows the player that started playing last. It gives the
 * system its controls: the lock screen, the media notification, headset
 * buttons and the buttons of the picture-in-picture window. The service is
 * only running while that player has background playback switched on.
 */
internal object PlaybackHub {
    private const val TAG = "NativePlayer"

    var session: MediaSession? = null
        private set

    private var service: NativePlayerService? = null
    private var serviceRequested = false
    private var current: PlayerInstance? = null

    /**
     * Brings the session and the service in line with [players].
     *
     * [visible]: the activity is on screen, including as a
     * picture-in-picture window.
     */
    fun update(context: Context, players: Collection<PlayerInstance>, visible: Boolean) {
        val primary = players
            .filter { it.systemControls && it.hasMedia }
            .maxByOrNull { it.activeOrder }
        // A player without background playback is paused once the app is
        // hidden; without a session a headset button cannot start it again.
        val wanted = primary?.takeIf { visible || it.backgroundPlayback }
        current = wanted

        if (wanted == null) {
            release(context)
            return
        }

        val existing = session
        if (existing == null) {
            session = MediaSession.Builder(context, wanted.sessionPlayer)
                .setId("native_player")
                .apply { launchIntent(context)?.let(::setSessionActivity) }
                .build()
        } else if (existing.player !== wanted.sessionPlayer) {
            existing.player = wanted.sessionPlayer
        }

        if (wanted.backgroundPlayback) {
            // Started while the app is on screen, as Android requires.
            if (!serviceRequested && visible && wanted.wantsToPlay) startService(context)
            if (serviceRequested) attachSession()
        } else {
            stopService(context)
        }
    }

    fun onServiceCreated(service: NativePlayerService) {
        this.service = service
        // Not `serviceRequested`: the previous service may have been destroyed
        // after this one was asked for, which cleared the flag.
        if (current?.backgroundPlayback == true) {
            serviceRequested = true
            attachSession()
        }
    }

    fun onServiceDestroyed(service: NativePlayerService) {
        if (this.service === service) {
            this.service = null
            serviceRequested = false
        }
    }

    fun onTaskRemoved() {
        current?.exo?.pause()
    }

    private fun startService(context: Context) {
        try {
            context.startService(Intent(context, NativePlayerService::class.java))
            serviceRequested = true
        } catch (e: RuntimeException) {
            // Not allowed right now; tried again at the next change.
            Log.w(TAG, "Could not start the playback service", e)
        }
    }

    /**
     * Hands the session to the running service, which shows the notification
     * for it. Also covers a service that outlived an earlier stop request
     * because the system was still bound to it.
     */
    private fun attachSession() {
        val session = session ?: return
        val service = service ?: return
        if (!service.isSessionAdded(session)) service.addSession(session)
    }

    private fun detachSession() {
        val session = session ?: return
        val service = service ?: return
        // The service is destroyed some time after it was asked to stop, so
        // this can run more than once for the same session.
        if (service.isSessionAdded(session)) service.removeSession(session)
    }

    private fun stopService(context: Context) {
        if (!serviceRequested && service == null) return
        serviceRequested = false
        detachSession()
        try {
            context.stopService(Intent(context, NativePlayerService::class.java))
        } catch (e: RuntimeException) {
            Log.w(TAG, "Could not stop the playback service", e)
        }
    }

    private fun release(context: Context) {
        stopService(context)
        detachSession()
        session?.release()
        session = null
    }

    /** Tapping the notification opens the app. */
    private fun launchIntent(context: Context): PendingIntent? {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?: return null
        intent.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
        return PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }
}
