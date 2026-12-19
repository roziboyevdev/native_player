package dev.roziboyev.native_player

import android.app.Activity
import android.app.Application
import android.content.Context
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.flutter.view.TextureRegistry

/** Entry point of the plugin: routes the Dart commands to the players. */
class NativePlayerPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    PluginRegistry.UserLeaveHintListener,
    Application.ActivityLifecycleCallbacks {

    private lateinit var context: Context
    private var turns: DeviceTurnWatcher? = null
    private var focus: AudioFocus? = null
    private lateinit var textures: TextureRegistry
    private lateinit var assets: FlutterPlugin.FlutterAssets
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var sink: EventChannel.EventSink? = null

    private val players = LinkedHashMap<Int, PlayerInstance>()
    private var nextId = 1
    private var playOrder = 0L

    private val pip = PipController(
        object : PipController.Listener {
            override fun onPictureInPictureChanged(active: Boolean, restored: Boolean) =
                pictureInPictureChanged(active, restored)
        },
    )
    private val host = object : PlayerInstance.Host {
        override fun emit(event: Map<String, Any?>) = this@NativePlayerPlugin.emit(event)

        override fun onPlayerChanged(player: PlayerInstance) = playerChanged(player)

        override fun assetPath(name: String, packageName: String?): String =
            if (packageName == null) {
                assets.getAssetFilePathByName(name)
            } else {
                assets.getAssetFilePathByName(name, packageName)
            }

        override fun isPictureInPictureAvailable(player: PlayerInstance): Boolean =
            pictureInPictureAvailable(player)
    }
    private var binding: ActivityPluginBinding? = null
    private var activity: Activity? = null

    /** The activity is on screen, as a full window or a picture-in-picture one. */
    private var visible = false

    /** The player that is in the picture-in-picture window. */
    private var pipOwner: PlayerInstance? = null

    // ---------------------------------------------------------------------
    // Engine and activity
    // ---------------------------------------------------------------------

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        turns = DeviceTurnWatcher(binding.applicationContext)
        focus = AudioFocus(
            context,
            object : AudioFocus.Listener {
                override fun pauseForFocusLoss(): List<PlayerInstance> =
                    players.values.filter { it.wantsSound }.onEach { it.pause() }

                override fun resumeAfterFocusLoss(players: List<PlayerInstance>) =
                    players.forEach { it.play() }
            },
        )
        textures = binding.textureRegistry
        assets = binding.flutterAssets
        methods = MethodChannel(binding.binaryMessenger, "native_player").also {
            it.setMethodCallHandler(this)
        }
        events = EventChannel(binding.binaryMessenger, "native_player/events").also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods?.setMethodCallHandler(null)
        events?.setStreamHandler(null)
        methods = null
        events = null
        sink = null
        disposeAll()
        turns?.cancel()
        turns = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) = attach(binding)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        attach(binding)

    override fun onDetachedFromActivityForConfigChanges() = detach()

    override fun onDetachedFromActivity() = detach()

    private fun attach(binding: ActivityPluginBinding) {
        this.binding = binding
        activity = binding.activity
        visible = true
        binding.addOnUserLeaveHintListener(this)
        binding.activity.application.registerActivityLifecycleCallbacks(this)
        pip.attach(binding.activity)
        sync()
    }

    private fun detach() {
        binding?.removeOnUserLeaveHintListener(this)
        activity?.application?.unregisterActivityLifecycleCallbacks(this)
        pip.detach()
        binding = null
        activity = null
        visible = false
        sync()
    }

    // ---------------------------------------------------------------------
    // Events to Dart
    // ---------------------------------------------------------------------

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        this.sink = sink
        players.values.forEach { it.emitState() }
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun emit(event: Map<String, Any?>) {
        sink?.success(event)
    }

    // ---------------------------------------------------------------------
    // Commands from Dart
    // ---------------------------------------------------------------------

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "init" -> {
                    disposeAll()
                    turns?.cancel()
                    result.success(null)
                }
                "waitDeviceTurn" -> {
                    val watcher = turns
                    if (watcher == null) {
                        result.success(true)
                    } else {
                        watcher.wait(call.argument<Boolean>("lying") ?: false, result)
                    }
                }
                "isPictureInPictureSupported" -> result.success(pip.supported)
                "create" -> result.success(create(call))
                else -> {
                    val player = players[call.argument<Int>("id")]
                    if (player == null) {
                        // Disposed meanwhile: nothing left to do.
                        result.success(null)
                    } else {
                        result.success(handle(player, call))
                    }
                }
            }
        } catch (e: NotImplementedError) {
            result.notImplemented()
        } catch (e: Exception) {
            result.error("native_player", e.message, null)
        }
    }

    private fun create(call: MethodCall): Map<String, Any> {
        val player = PlayerInstance(
            id = nextId++,
            context = context,
            textures = textures,
            host = host,
            systemControls = call.argument<Boolean>("systemControls") != false,
        )
        player.backgroundPlayback = call.argument<Boolean>("backgroundPlayback") == true
        player.pictureInPicture = call.argument<Boolean>("pictureInPicture") == true
        player.autoEnterPictureInPicture =
            call.argument<Boolean>("autoEnterPictureInPicture") != false
        if (player.pictureInPicture) pip.warnIfRefused()
        players[player.id] = player
        return mapOf("id" to player.id, "textureId" to player.textureId)
    }

    private fun handle(player: PlayerInstance, call: MethodCall): Any? {
        when (call.method) {
            "open" -> player.open(
                token = call.argument<Int>("token") ?: 0,
                media = call.argument<Map<*, *>>("media")
                    ?: throw IllegalArgumentException("media is required"),
                startMs = call.argument<Number>("startMs")?.toLong() ?: 0L,
                autoPlay = call.argument<Boolean>("autoPlay") != false,
            )
            "stop" -> {
                focus?.forget(player)
                player.stop(call.argument<Int>("token") ?: 0)
            }
            "play" -> player.play()
            "pause" -> {
                focus?.forget(player)
                player.pause()
            }
            "seek" -> player.seek(call.argument<Number>("positionMs")?.toLong() ?: 0L)
            "setSpeed" -> player.setSpeed(call.argument<Number>("speed")?.toFloat() ?: 1f)
            "setVolume" -> player.setVolume(call.argument<Number>("volume")?.toFloat() ?: 1f)
            "setLooping" -> player.setLooping(call.argument<Boolean>("looping") == true)
            "setQuality" -> player.setQuality(call.argument<String>("quality"))
            "setSubtitle" -> player.setSubtitle(call.argument<String>("subtitle"))
            "setMetadata" -> player.setMetadata(call.argument<Map<*, *>>("metadata"))
            "setSkipControls" -> player.setSkipControls(
                next = call.argument<Boolean>("next") == true,
                previous = call.argument<Boolean>("previous") == true,
            )
            "setBackgroundPlayback" -> {
                player.backgroundPlayback = call.argument<Boolean>("enabled") == true
                // Switched off while the app is hidden: the sound stops now.
                if (!player.backgroundPlayback && !visible) player.pause()
                sync()
            }
            "setPictureInPicture" -> {
                player.pictureInPicture = call.argument<Boolean>("enabled") == true
                player.autoEnterPictureInPicture = call.argument<Boolean>("autoEnter") != false
                if (player.pictureInPicture) {
                    pip.warnIfRefused()
                } else if (pipOwner === player) {
                    pip.exit()
                }
                sync()
                player.emitState()
            }
            "enterPictureInPicture" -> {
                if (!pictureInPictureAvailable(player)) return false
                pipOwner = player
                return pip.enter(spec(player, autoEnter = false))
            }
            "exitPictureInPicture" -> if (pipOwner === player) pip.exit()
            "setViewRect" -> {
                player.viewRect = call.argument<List<Int>>("rect")?.let(::windowRect)
                sync()
                player.emitState()
            }
            "setFit" -> Unit // The Flutter widget fits the texture.
            "dispose" -> {
                focus?.forget(player)
                players.remove(player.id)
                if (pipOwner === player) pipOwner = null
                player.dispose()
                sync()
            }
            else -> throw NotImplementedError()
        }
        return null
    }

    private fun disposeAll() {
        players.values.forEach {
            focus?.forget(it)
            it.dispose()
        }
        players.clear()
        pipOwner = null
        if (::context.isInitialized) sync()
    }

    // ---------------------------------------------------------------------
    // Players
    // ---------------------------------------------------------------------

    private fun playerChanged(player: PlayerInstance) {
        // The player that started playing last is the one the system controls.
        val playing = player.wantsToPlay
        if ((playing && !player.wasPlaying) || (player.hasMedia && player.activeOrder == 0L)) {
            player.activeOrder = ++playOrder
        }
        player.wasPlaying = playing
        sync()
    }

    private fun pictureInPictureAvailable(player: PlayerInstance): Boolean =
        pip.supported && player.pictureInPicture && player.hasPicture && player.viewRect != null

    // ---------------------------------------------------------------------
    // Picture-in-picture
    // ---------------------------------------------------------------------

    /** The player the window would show if the user left the app now. */
    private fun pipCandidate(): PlayerInstance? {
        val eligible = players.values.filter(::pictureInPictureAvailable)
        return eligible.filter { it.wantsToPlay }.maxByOrNull { it.activeOrder }
            ?: eligible.maxByOrNull { it.activeOrder }
    }

    private fun spec(player: PlayerInstance, autoEnter: Boolean) = PipController.Spec(
        width = player.displayWidth,
        height = player.displayHeight,
        sourceRect = player.viewRect,
        autoEnter = autoEnter,
    )

    /** Brings the picture-in-picture description and the media session up to date. */
    private fun sync() {
        val candidate = pipOwner?.takeIf { pip.active } ?: pipCandidate()
        if (candidate == null) {
            pip.apply(PipController.Spec())
        } else {
            pip.apply(
                spec(
                    candidate,
                    autoEnter = candidate.autoEnterPictureInPicture && candidate.wantsToPlay,
                ),
            )
        }
        PlaybackHub.update(context, players.values, visible)

        val sounding = players.values.filter { it.wantsSound }
        if (focus?.update(sounding.isNotEmpty()) == false) {
            // A call is going on: nothing may sound now.
            sounding.forEach { it.pause() }
        }
    }

    /** Android 8 – 11 have no automatic entry: Home is reported here instead. */
    override fun onUserLeaveHint() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return
        val candidate = pipCandidate() ?: return
        if (!candidate.autoEnterPictureInPicture || !candidate.wantsToPlay) return
        pipOwner = candidate
        pip.enter(spec(candidate, autoEnter = false))
    }

    private fun pictureInPictureChanged(active: Boolean, restored: Boolean) {
        if (active) {
            val owner = pipOwner ?: pipCandidate()
            pipOwner = owner
            owner?.pipActive = true
            owner?.let {
                emit(mapOf("event" to "pictureInPicture", "id" to it.id, "change" to "entered"))
            }
        } else {
            val owner = pipOwner
            pipOwner = null
            owner?.pipActive = false
            // Closed with ✕: the user is done watching.
            if (!restored) owner?.pause()
            owner?.let {
                emit(
                    mapOf(
                        "event" to "pictureInPicture",
                        "id" to it.id,
                        "change" to if (restored) "restored" else "dismissed",
                    ),
                )
            }
        }
        sync()
        players.values.forEach { it.emitState() }
    }

    /** Dart sends the rectangle inside the Flutter view; the system wants it in the window. */
    private fun windowRect(rect: List<Int>): Rect? {
        if (rect.size != 4) return null
        val origin = IntArray(2)
        activity?.findViewById<android.view.View>(android.R.id.content)?.getLocationInWindow(origin)
        return Rect(
            rect[0] + origin[0],
            rect[1] + origin[1],
            rect[2] + origin[0],
            rect[3] + origin[1],
        )
    }

    // ---------------------------------------------------------------------
    // Activity lifecycle
    // ---------------------------------------------------------------------

    override fun onActivityStarted(activity: Activity) {
        if (activity !== this.activity) return
        visible = true
        pip.onActivityStarted()
        sync()
    }

    override fun onActivityResumed(activity: Activity) {
        if (activity === this.activity) pip.onActivityResumed()
    }

    override fun onActivityPaused(activity: Activity) {
        if (activity === this.activity) pip.onActivityPaused()
    }

    override fun onActivityStopped(activity: Activity) {
        if (activity !== this.activity) return
        visible = false
        // Off screen: only players with background playback keep sounding.
        players.values.filter { !it.backgroundPlayback }.forEach { it.pause() }
        pip.onActivityStopped()
        sync()
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit

    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit

    override fun onActivityDestroyed(activity: Activity) = Unit
}
