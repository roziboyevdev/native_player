@file:OptIn(UnstableApi::class)

package dev.roziboyev.native_player

import android.content.Context
import android.graphics.Rect
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import io.flutter.view.TextureRegistry
import java.io.File
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * One ExoPlayer and the Flutter texture it draws into.
 *
 * The same ExoPlayer keeps running through picture-in-picture and background
 * playback: only its surface comes and goes with the Flutter view.
 */
internal class PlayerInstance(
    val id: Int,
    private val context: Context,
    textures: TextureRegistry,
    private val host: Host,
    val systemControls: Boolean,
) : Player.Listener, TextureRegistry.SurfaceProducer.Callback {

    interface Host {
        fun emit(event: Map<String, Any?>)

        /** Playback, the picture or a setting changed: PiP and the session follow. */
        fun onPlayerChanged(player: PlayerInstance)

        /** Resolves a Flutter asset name to its path inside the APK. */
        fun assetPath(name: String, packageName: String?): String

        fun isPictureInPictureAvailable(player: PlayerInstance): Boolean
    }

    private val producer: TextureRegistry.SurfaceProducer = textures.createSurfaceProducer()
    private val handler = Handler(Looper.getMainLooper())
    private val ticker = Runnable { tick() }

    val exo: ExoPlayer = ExoPlayer.Builder(context)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(),
            // The plugin holds one focus for all its players; see AudioFocus.
            /* handleAudioFocus= */ false,
        )
        .setHandleAudioBecomingNoisy(true)
        .setWakeMode(C.WAKE_MODE_NETWORK)
        .setLoadControl(loadControl())
        .build()

    val textureId: Long get() = producer.id()

    var backgroundPlayback = false
    var pictureInPicture = false
    var autoEnterPictureInPicture = true

    /** Where a Flutter view shows this player, in window pixels; null while none does. */
    var viewRect: Rect? = null

    var pipActive = false

    /** Bumped every time this player starts playing; the highest one owns the session. */
    var activeOrder = 0L
    var wasPlaying = false

    var hasMedia = false
        private set
    var displayWidth = 0
        private set
    var displayHeight = 0
        private set

    private var token = 0
    private var everReady = false
    private var rotation = 0
    private var error: PlaybackException? = null
    private var metadata: MediaMetadata = MediaMetadata.EMPTY
    private var skipNext = false
    private var skipPrevious = false
    private var disposed = false

    /** The resolution and the subtitle track chosen by the app; null for none. */
    private var quality: String? = null
    private var subtitle: String? = null

    /** What was last told about the tracks, to tell it once. */
    private var toldTracks: Any? = null

    /** The long side of the largest picture wanted; 0 for any. */
    private var maxSide = 0

    /** What the media session controls; replaced when the skip buttons or metadata change. */
    var sessionPlayer: Player = SessionPlayer()
        private set

    /** Whether playback is wanted and possible. */
    val wantsToPlay: Boolean
        get() = hasMedia && error == null && exo.playWhenReady &&
            exo.playbackState != Player.STATE_ENDED

    val hasPicture: Boolean get() = displayWidth > 0 && displayHeight > 0

    init {
        exo.addListener(this)
        producer.setCallback(this)
        exo.setVideoSurface(producer.surface)
    }

    // ---------------------------------------------------------------------
    // Commands
    // ---------------------------------------------------------------------

    fun open(token: Int, media: Map<*, *>, startMs: Long, autoPlay: Boolean) {
        this.token = token
        error = null
        hasMedia = true
        everReady = false
        metadata = metadataOf(media["metadata"] as? Map<*, *>)
        sessionPlayer = SessionPlayer()

        // A new media starts with the player choosing the resolution, and
        // without subtitles: the app turns them on.
        quality = null
        subtitle = null
        toldTracks = null

        // The largest picture wanted, by its long side; adaptive streams only.
        val maxResolution = (media["maxResolution"] as? Number)?.toInt() ?: 0
        maxSide = maxResolution
        exo.trackSelectionParameters = exo.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .apply {
                if (maxResolution > 0) {
                    setMaxVideoSize(maxResolution, maxResolution)
                } else {
                    clearVideoSizeConstraints()
                }
            }
            .build()

        val source = sourceOf(media)
        if (startMs > 0) exo.setMediaSource(source, startMs) else exo.setMediaSource(source)
        exo.prepare()
        exo.playWhenReady = autoPlay
        changed()
    }

    fun stop(token: Int) {
        this.token = token
        error = null
        hasMedia = false
        everReady = false
        exo.stop()
        exo.clearMediaItems()
        setPicture(0, 0, 0)
        changed()
    }

    fun play() {
        if (!hasMedia) return
        when {
            // A failed player is idle: preparing again resumes where it stopped.
            error != null || exo.playbackState == Player.STATE_IDLE -> {
                error = null
                exo.prepare()
            }
            exo.playbackState == Player.STATE_ENDED -> exo.seekTo(0)
        }
        exo.play()
        changed()
    }

    fun pause() {
        exo.pause()
    }

    fun seek(positionMs: Long) {
        if (hasMedia) exo.seekTo(positionMs)
    }

    fun setSpeed(speed: Float) = exo.setPlaybackSpeed(speed)

    fun setVolume(volume: Float) {
        exo.volume = volume
        changed()
    }

    /** Whether this player needs the audio focus. */
    val wantsSound: Boolean get() = wantsToPlay && exo.volume > 0f

    fun setLooping(looping: Boolean) {
        exo.repeatMode = if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
    }

    /**
     * Plays the resolution with [id] (see [emitTracks]) whatever the
     * connection, or lets the player choose again with null.
     */
    fun setQuality(id: String?) {
        quality = id
        val parameters = exo.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
        val side = id?.toIntOrNull()
        if (side != null) {
            var chosen: Pair<Tracks.Group, Int>? = null
            var chosenBitrate = Int.MIN_VALUE
            for (group in exo.currentTracks.groups) {
                if (group.type != C.TRACK_TYPE_VIDEO) continue
                for (index in 0 until group.length) {
                    if (!group.isTrackSupported(index)) continue
                    val format = group.getTrackFormat(index)
                    if (shortSide(format) != side || format.bitrate <= chosenBitrate) continue
                    chosen = group to index
                    chosenBitrate = format.bitrate
                }
            }
            chosen?.let { (group, index) ->
                parameters.addOverride(TrackSelectionOverride(group.mediaTrackGroup, index))
            }
        }
        exo.trackSelectionParameters = parameters.build()
        emitTracks()
    }

    /** Shows the subtitle track with [id] (see [emitTracks]), or none with null. */
    fun setSubtitle(id: String?) {
        subtitle = id
        val parameters = exo.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_TEXT)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, id == null)
        val place = id?.split(":")?.mapNotNull(String::toIntOrNull)
        if (place != null && place.size == 2) {
            val group = exo.currentTracks.groups
                .filter { it.type == C.TRACK_TYPE_TEXT }
                .getOrNull(place[0])
            if (group != null && place[1] < group.length) {
                parameters.addOverride(
                    TrackSelectionOverride(group.mediaTrackGroup, place[1]),
                )
            }
        }
        exo.trackSelectionParameters = parameters.build()
        if (id == null) emitCues("")
        emitTracks()
    }

    fun setMetadata(map: Map<*, *>?) {
        metadata = metadataOf(map)
        sessionPlayer = SessionPlayer()
        host.onPlayerChanged(this)
    }

    fun setSkipControls(next: Boolean, previous: Boolean) {
        if (next == skipNext && previous == skipPrevious) return
        skipNext = next
        skipPrevious = previous
        sessionPlayer = SessionPlayer()
        host.onPlayerChanged(this)
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        handler.removeCallbacks(ticker)
        exo.removeListener(this)
        exo.release()
        producer.release()
    }

    // ---------------------------------------------------------------------
    // Media
    // ---------------------------------------------------------------------

    /**
     * Starts playing once a second of the media has been read, not the
     * default two and a half: the first fragment of a video is enough to
     * show it. After the picture stopped for want of data, five seconds are
     * read again before it goes on, as by default, so that a slow network
     * does not stop it again and again.
     */
    private fun loadControl() = DefaultLoadControl.Builder()
        .setBufferDurationsMs(
            DefaultLoadControl.DEFAULT_MIN_BUFFER_MS,
            DefaultLoadControl.DEFAULT_MAX_BUFFER_MS,
            /* bufferForPlaybackMs= */ 1000,
            DefaultLoadControl.DEFAULT_BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS,
        )
        .build()

    private fun sourceOf(media: Map<*, *>): MediaSource {
        val headers = (media["headers"] as? Map<*, *>)
            ?.mapNotNull { (key, value) ->
                if (key is String && value is String) key to value else null
            }
            ?.toMap()
            .orEmpty()
        val http = DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true)
        if (headers.isNotEmpty()) {
            http.setDefaultRequestProperties(headers)
            headers.entries
                .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }
                ?.let { http.setUserAgent(it.value) }
        }
        // A server that refuses large ranges is read in small ones.
        val chunkSize = (media["chunkSize"] as? Number)?.toLong() ?: 0L
        val network: DataSource.Factory =
            if (chunkSize > 0) ChunkedHttpDataSource.Factory(http, chunkSize) else http
        val factory = DefaultMediaSourceFactory(DefaultDataSource.Factory(context, network))

        val item = MediaItem.Builder()
            .setUri(uriOf(media))
            // Stated when the address does not tell: a manifest handed over
            // as it is, in a `data:` URI.
            .setMimeType(media["mimeType"] as? String)
            .setMediaMetadata(metadata)
            .build()
        val video = factory.createMediaSource(item)
        val audioUrl = media["audioUrl"] as? String ?: return video
        // A video-only stream and its audio stream, played as one media.
        val audio = factory.createMediaSource(MediaItem.fromUri(audioUrl))
        return MergingMediaSource(video, audio)
    }

    private fun uriOf(media: Map<*, *>): Uri {
        val uri = media["uri"] as String
        return when (media["kind"]) {
            "asset" -> Uri.parse(
                "asset:///" + host.assetPath(uri, media["package"] as? String),
            )
            "file" -> if (uri.startsWith("/")) Uri.fromFile(File(uri)) else Uri.parse(uri)
            else -> Uri.parse(uri)
        }
    }

    private fun metadataOf(map: Map<*, *>?): MediaMetadata {
        if (map == null) return MediaMetadata.EMPTY
        return MediaMetadata.Builder()
            .setTitle(map["title"] as? String)
            .setArtist(map["artist"] as? String)
            .setAlbumTitle(map["album"] as? String)
            .setArtworkUri((map["artworkUrl"] as? String)?.let(Uri::parse))
            .build()
    }

    // ---------------------------------------------------------------------
    // State
    // ---------------------------------------------------------------------

    private fun changed() {
        emitState()
        host.onPlayerChanged(this)
    }

    fun emitState() {
        if (disposed) return
        val state = exo.playbackState
        val status = when {
            error != null -> "error"
            !hasMedia -> "idle"
            state == Player.STATE_ENDED -> "completed"
            !everReady -> "loading"
            else -> "ready"
        }
        val duration = exo.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: 0L
        host.emit(
            mapOf(
                "event" to "state",
                "id" to id,
                "token" to token,
                "status" to status,
                "playing" to wantsToPlay,
                "buffering" to (hasMedia && error == null && state == Player.STATE_BUFFERING),
                "positionMs" to if (hasMedia) max(0L, exo.currentPosition) else 0L,
                "durationMs" to duration,
                "bufferedMs" to if (hasMedia) max(0L, exo.bufferedPosition) else 0L,
                "speed" to exo.playbackParameters.speed.toDouble(),
                "volume" to exo.volume.toDouble(),
                "looping" to (exo.repeatMode == Player.REPEAT_MODE_ONE),
                "live" to (hasMedia && exo.isCurrentMediaItemLive),
                "width" to displayWidth,
                "height" to displayHeight,
                "rotation" to rotation,
                "errorCode" to error?.errorCodeName,
                "errorMessage" to error?.let { it.cause?.message ?: it.message },
                "pipActive" to pipActive,
                "pipAvailable" to host.isPictureInPictureAvailable(this),
            ),
        )
    }

    private fun shortSide(format: Format): Int = min(format.width, format.height)

    /**
     * Tells Dart what the stream offers: its resolutions, one for every
     * short side ("720p"), and its subtitle tracks, by group and place.
     */
    private fun emitTracks() {
        if (disposed) return
        val bySide = sortedMapOf<Int, Format>()
        val subtitles = mutableListOf<Map<String, Any?>>()
        var textGroup = 0
        for (group in exo.currentTracks.groups) {
            when (group.type) {
                C.TRACK_TYPE_VIDEO -> for (index in 0 until group.length) {
                    if (!group.isTrackSupported(index)) continue
                    val format = group.getTrackFormat(index)
                    val side = shortSide(format)
                    if (side <= 0) continue
                    if (maxSide > 0 && max(format.width, format.height) > maxSide) continue
                    val known = bySide[side]
                    if (known == null || format.bitrate > known.bitrate) bySide[side] = format
                }
                C.TRACK_TYPE_TEXT -> {
                    for (index in 0 until group.length) {
                        if (!group.isTrackSupported(index)) continue
                        val format = group.getTrackFormat(index)
                        val language = format.language
                            ?.takeIf { it != C.LANGUAGE_UNDETERMINED }
                        // Closed captions carried in the picture are told
                        // apart from subtitles in the same language.
                        val captions = format.sampleMimeType == MimeTypes.APPLICATION_CEA608 ||
                            format.sampleMimeType == MimeTypes.APPLICATION_CEA708
                        subtitles += mapOf(
                            "id" to "$textGroup:$index",
                            "language" to language,
                            "label" to if (captions) {
                                "${format.label ?: language ?: ""} CC".trim()
                            } else {
                                format.label
                            },
                        )
                    }
                    textGroup++
                }
            }
        }
        val qualities = bySide.map { (side, format) ->
            mapOf(
                "id" to side.toString(),
                "height" to side,
                "width" to max(format.width, format.height),
                "bitrate" to format.bitrate,
                "frameRate" to format.frameRate.toDouble(),
            )
        }
        val telling = listOf(qualities, quality, subtitles, subtitle)
        if (telling == toldTracks) return
        toldTracks = telling
        host.emit(
            mapOf(
                "event" to "tracks",
                "id" to id,
                "token" to token,
                "qualities" to qualities,
                "quality" to quality,
                "subtitles" to subtitles,
                "subtitle" to subtitle,
            ),
        )
    }

    private fun emitCues(text: String) {
        if (disposed) return
        host.emit(mapOf("event" to "cues", "id" to id, "token" to token, "text" to text))
    }

    /** Position updates while the media advances. */
    private fun tick() {
        handler.removeCallbacks(ticker)
        if (disposed || !exo.isPlaying) return
        emitState()
        handler.postDelayed(ticker, TICK_MS)
    }

    private fun setPicture(width: Int, height: Int, rotation: Int) {
        displayWidth = width
        displayHeight = height
        this.rotation = rotation
    }

    private fun updatePicture() {
        val size = exo.videoSize
        var width = size.width
        val height = size.height
        if (width <= 0 || height <= 0) {
            setPicture(0, 0, 0)
            return
        }
        // Anamorphic video: stored pixels are not square.
        val ratio = size.pixelWidthHeightRatio
        if (ratio > 0f && ratio != 1f) width = max(1, (width * ratio).roundToInt())

        // ExoPlayer reports the size as displayed. A texture that does not
        // rotate on its own holds the frames as stored, so Flutter rotates it.
        var turn = 0
        if (!producer.handlesCropAndRotation()) {
            val degrees = exo.videoFormat?.rotationDegrees ?: 0
            if (degrees == 90 || degrees == 180 || degrees == 270) turn = degrees
        }
        val sideways = turn == 90 || turn == 270
        producer.setSize(if (sideways) height else width, if (sideways) width else height)
        setPicture(width, height, turn)
    }

    // ---------------------------------------------------------------------
    // Player.Listener
    // ---------------------------------------------------------------------

    override fun onPlaybackStateChanged(playbackState: Int) {
        when (playbackState) {
            Player.STATE_READY -> everReady = true
            Player.STATE_ENDED -> {
                // Like AVPlayer: the end leaves the player paused.
                exo.playWhenReady = false
                host.emit(mapOf("event" to "completed", "id" to id))
            }
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        this.error = error
        host.emit(
            mapOf(
                "event" to "error",
                "id" to id,
                "token" to token,
                "code" to error.errorCodeName,
                "message" to (error.cause?.message ?: error.message ?: ""),
            ),
        )
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) = updatePicture()

    override fun onTracksChanged(tracks: Tracks) {
        // Audio-only media: no picture, so no picture-in-picture either.
        if (!tracks.isTypeSelected(C.TRACK_TYPE_VIDEO)) setPicture(0, 0, 0) else updatePicture()
        emitTracks()
    }

    /** What the chosen subtitle track says now; Dart draws it. */
    override fun onCues(cueGroup: CueGroup) {
        if (subtitle == null) return
        emitCues(
            cueGroup.cues
                .mapNotNull { it.text?.toString()?.trim() }
                .filter { it.isNotEmpty() }
                .joinToString("\n"),
        )
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (isPlaying) tick()
    }

    override fun onEvents(player: Player, events: Player.Events) {
        emitState()
        if (events.containsAny(
                Player.EVENT_PLAY_WHEN_READY_CHANGED,
                Player.EVENT_PLAYBACK_STATE_CHANGED,
                Player.EVENT_VIDEO_SIZE_CHANGED,
                Player.EVENT_TRACKS_CHANGED,
                Player.EVENT_PLAYER_ERROR,
            )
        ) {
            host.onPlayerChanged(this)
        }
    }

    // ---------------------------------------------------------------------
    // Surface
    // ---------------------------------------------------------------------

    override fun onSurfaceAvailable() {
        if (disposed) return
        exo.setVideoSurface(producer.surface)
        // A paused player draws nothing by itself onto the new surface.
        if (hasMedia && !exo.isPlaying && exo.playbackState == Player.STATE_READY) {
            exo.seekTo(exo.currentPosition)
        }
    }

    override fun onSurfaceCleanup() {
        if (!disposed) exo.setVideoSurface(null)
    }

    // ---------------------------------------------------------------------
    // Media session view of the player
    // ---------------------------------------------------------------------

    /**
     * Adds what Dart decides to the ExoPlayer: the "next" / "previous"
     * buttons, which only notify Dart, and the metadata shown by the system.
     */
    private inner class SessionPlayer : ForwardingPlayer(exo) {
        private val next = skipNext
        private val previous = skipPrevious
        private val shown = metadata

        override fun getAvailableCommands(): Player.Commands {
            val commands = super.getAvailableCommands().buildUpon()
            commands.addIf(Player.COMMAND_SEEK_TO_NEXT, next)
            commands.addIf(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM, next)
            commands.addIf(Player.COMMAND_SEEK_TO_PREVIOUS, previous)
            commands.addIf(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM, previous)
            if (!next) {
                commands.removeAll(
                    Player.COMMAND_SEEK_TO_NEXT,
                    Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                )
            }
            if (!previous) {
                commands.removeAll(
                    Player.COMMAND_SEEK_TO_PREVIOUS,
                    Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                )
            }
            return commands.build()
        }

        override fun isCommandAvailable(command: Int): Boolean =
            availableCommands.contains(command)

        override fun hasNextMediaItem(): Boolean = next

        override fun hasPreviousMediaItem(): Boolean = previous

        override fun seekToNext() = skip("skipToNext")

        override fun seekToNextMediaItem() = skip("skipToNext")

        override fun seekToPrevious() = skip("skipToPrevious")

        override fun seekToPreviousMediaItem() = skip("skipToPrevious")

        override fun getMediaMetadata(): MediaMetadata = shown

        // Same rules as the Dart `play()`: restart at the end, retry after a failure.
        override fun play() = this@PlayerInstance.play()

        private fun skip(event: String) {
            host.emit(mapOf("event" to event, "id" to id))
        }
    }

    private companion object {
        const val TICK_MS = 250L
    }
}
