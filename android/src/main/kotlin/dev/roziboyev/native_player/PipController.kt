package dev.roziboyev.native_player

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.Rational
import android.view.View
import androidx.core.app.OnPictureInPictureModeChangedProvider
import androidx.core.app.PictureInPictureModeChangedInfo
import androidx.core.util.Consumer

/**
 * Picture-in-picture of the Flutter activity.
 *
 * On Android the window is the activity itself, so this only describes to
 * the system how to shrink it (shape, where the video is, whether to do it
 * when the user leaves) and watches when it happens.
 */
internal class PipController(private val listener: Listener) {

    interface Listener {
        /** [restored]: the user came back to the app, as opposed to closing the window. */
        fun onPictureInPictureChanged(active: Boolean, restored: Boolean)
    }

    /** How the activity should look and behave as a picture-in-picture window. */
    data class Spec(
        val width: Int = 0,
        val height: Int = 0,
        val sourceRect: Rect? = null,
        val autoEnter: Boolean = false,
    )

    var active = false
        private set

    private var activity: Activity? = null
    private var applied: Spec? = null

    /** The activity does not declare `android:supportsPictureInPicture`. */
    private var refused = false
    private var stopped = false
    private var warned = false

    private val handler = Handler(Looper.getMainLooper())
    private val check = Runnable { check() }
    private val layoutListener =
        View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> check() }
    private val modeListener = Consumer<PictureInPictureModeChangedInfo> { check() }

    val supported: Boolean
        get() {
            val activity = activity ?: return false
            return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !refused &&
                activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
        }

    fun attach(activity: Activity) {
        this.activity = activity
        applied = null
        refused = false
        stopped = false
        // Exact when the activity offers it (FlutterFragmentActivity); a
        // plain FlutterActivity is watched through its lifecycle and layout.
        (activity as? OnPictureInPictureModeChangedProvider)
            ?.addOnPictureInPictureModeChangedListener(modeListener)
        activity.window?.decorView?.addOnLayoutChangeListener(layoutListener)
        // Finds out early whether the activity declares picture-in-picture.
        apply(Spec())
        check()
    }

    fun detach() {
        handler.removeCallbacks(check)
        val activity = activity ?: return
        (activity as? OnPictureInPictureModeChangedProvider)
            ?.removeOnPictureInPictureModeChangedListener(modeListener)
        activity.window?.decorView?.removeOnLayoutChangeListener(layoutListener)
        this.activity = null
        applied = null
    }

    fun onActivityStarted() {
        stopped = false
        check()
    }

    fun onActivityResumed() = check()

    fun onActivityPaused() = check()

    fun onActivityStopped() {
        stopped = true
        check()
        // Closing the window stops the activity first and clears the mode
        // just after; a locked screen stops it and keeps the mode.
        handler.postDelayed(check, 300)
        handler.postDelayed(check, 1200)
    }

    /** Tells the system how picture-in-picture should look from now on. */
    fun apply(spec: Spec) {
        val activity = activity ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !supported) return
        if (spec == applied) return
        try {
            activity.setPictureInPictureParams(params(spec))
            applied = spec
        } catch (e: IllegalStateException) {
            refuse(e)
        } catch (e: RuntimeException) {
            Log.w(TAG, "Could not update the picture-in-picture parameters", e)
        }
    }

    /** Shrinks the activity into the window now. */
    fun enter(spec: Spec): Boolean {
        val activity = activity ?: return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !supported) return false
        if (active) return true
        return try {
            val entered = activity.enterPictureInPictureMode(params(spec))
            if (entered) applied = spec
            handler.post(check)
            entered
        } catch (e: IllegalStateException) {
            refuse(e)
            false
        } catch (e: RuntimeException) {
            Log.w(TAG, "Could not enter picture-in-picture", e)
            false
        }
    }

    /** Brings the activity back to full size. The system offers no direct way. */
    fun exit() {
        val activity = activity ?: return
        if (!active) return
        try {
            activity.startActivity(
                Intent(activity, activity.javaClass)
                    .addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            )
        } catch (e: RuntimeException) {
            Log.w(TAG, "Could not leave picture-in-picture", e)
        }
    }

    private fun check() {
        val activity = activity ?: return
        val now = activity.isInPictureInPictureMode
        if (now == active) return
        active = now
        // Left while the activity is still on screen: expanded, not closed.
        listener.onPictureInPictureChanged(now, restored = !now && !stopped)
    }

    private fun refuse(e: Exception) {
        refused = true
        Log.d(TAG, "The activity does not support picture-in-picture", e)
    }

    /** Called when a player asks for picture-in-picture: says why it will not work. */
    fun warnIfRefused() {
        if (!refused || warned) return
        warned = true
        Log.w(
            TAG,
            "Picture-in-picture is unavailable: add " +
                "android:supportsPictureInPicture=\"true\" to the activity in " +
                "AndroidManifest.xml.",
        )
    }

    private fun params(spec: Spec): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
        if (spec.width > 0 && spec.height > 0) {
            builder.setAspectRatio(aspectRatio(spec.width, spec.height))
        }
        builder.setSourceRectHint(spec.sourceRect)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(spec.autoEnter)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    /** The system accepts shapes between 1:2.39 and 2.39:1 only. */
    private fun aspectRatio(width: Int, height: Int): Rational {
        val ratio = width.toFloat() / height
        return when {
            ratio > MAX_RATIO -> Rational(239, 100)
            ratio < 1 / MAX_RATIO -> Rational(100, 239)
            else -> Rational(width, height)
        }
    }

    private companion object {
        const val TAG = "NativePlayer"
        const val MAX_RATIO = 2.39f
    }
}
