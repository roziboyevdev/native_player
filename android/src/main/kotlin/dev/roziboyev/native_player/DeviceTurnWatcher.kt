package dev.roziboyev.native_player

import android.content.Context
import android.hardware.SensorManager
import android.view.OrientationEventListener
import io.flutter.plugin.common.MethodChannel

/**
 * Tells when the device itself, not the app's screen, is held a given way.
 *
 * After full screen the app is held upright while the phone may still lie on
 * its side in the hand; the app lets every orientation back only once the
 * phone is turned upright too, or it would turn straight back to the side.
 */
internal class DeviceTurnWatcher(context: Context) {
    private class Waiter(val lying: Boolean, val result: MethodChannel.Result)

    private val waiters = mutableListOf<Waiter>()

    private val listener = object : OrientationEventListener(
        context,
        SensorManager.SENSOR_DELAY_NORMAL,
    ) {
        override fun onOrientationChanged(degrees: Int) = turned(degrees)
    }

    /**
     * Answers `true` once the device lies on its side ([lying]) or stands
     * upright (otherwise). Lying flat on a table counts as both.
     */
    fun wait(lying: Boolean, result: MethodChannel.Result) {
        if (!listener.canDetectOrientation()) {
            // No sensor to ask: nothing to wait for.
            result.success(true)
            return
        }
        waiters += Waiter(lying, result)
        // The listener tells the angle soon after it is on, and then on every
        // turn.
        listener.enable()
    }

    /** Lets go of every waiter (hot restart, engine gone). */
    fun cancel() {
        val pending = waiters.toList()
        waiters.clear()
        listener.disable()
        pending.forEach { it.result.success(false) }
    }

    private fun turned(degrees: Int) {
        if (waiters.isEmpty()) return
        val done = waiters.filter { matches(degrees, it.lying) }
        if (done.isEmpty()) return
        waiters.removeAll(done)
        if (waiters.isEmpty()) listener.disable()
        done.forEach { it.result.success(true) }
    }

    private fun matches(degrees: Int, lying: Boolean): Boolean {
        // Flat on a table: any way is fine.
        if (degrees == OrientationEventListener.ORIENTATION_UNKNOWN) return true
        val side = degrees in 50..130 || degrees in 230..310
        val upright = degrees <= 40 || degrees >= 320 || degrees in 140..220
        return if (lying) side else upright
    }
}
