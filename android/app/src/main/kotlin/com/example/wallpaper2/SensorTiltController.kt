package com.example.wallpaper2

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Log
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.pow
import kotlin.math.sign
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Dedicated-thread hardware sensor fusion controller for native Live Wallpaper.
 * Runs cleanly within Android 12+ sampling rate limits (16,000 us / ~62 Hz),
 * detects stalled HAL streams on OEM devices, promotes gyroscope/accelerometer
 * dynamically on stall, and auto-recovers without user intervention.
 */
class SensorTiltController(context: Context) : SensorEventListener {
    private val sensorManager =
        context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as SensorManager

    private val rotationSensor: Sensor? =
        sensorManager.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
            ?: sensorManager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
    private val gyroSensor: Sensor? =
        sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
    private val accelSensor: Sensor? =
        sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)

    private var sensorThread: HandlerThread? = null
    private var sensorHandler: Handler? = null

    @Volatile
    private var activeWanted = false

    @Volatile
    private var registered = false

    private val currR = FloatArray(9)
    private val baseR = FloatArray(9)

    @Volatile
    private var hasBaseline = false

    @Volatile
    private var projX = 0f

    @Volatile
    private var projY = 0f

    @Volatile
    private var gyroLeadX = 0f

    @Volatile
    private var gyroLeadY = 0f

    private var gyroIntegX = 0f
    private var gyroIntegY = 0f
    private var lastGyroTs = 0L
    private var lastRotTs = 0L
    private var lastRotElapsedMs = 0L
    private var lastAnySampleElapsedMs = 0L
    private var startTimestampMs = 0L
    private var lastRecoveryMs = 0L
    private var rotSampleCount = 0
    private var loggedFirstSample = false

    private var posX = 0f
    private var posY = 0f
    private var velX = 0f
    private var velY = 0f
    private var idlePhase = 0f

    @Volatile
    var sensitivity: Float = 1.0f

    @Synchronized
    fun start() {
        activeWanted = true
        if (registered) return
        val thread = HandlerThread("DepthSensorThread").apply { start() }
        val handler = Handler(thread.looper)
        sensorThread = thread
        sensorHandler = handler
        val nowMs = SystemClock.elapsedRealtime()
        startTimestampMs = nowMs
        lastAnySampleElapsedMs = nowMs
        lastRotElapsedMs = 0L
        rotSampleCount = 0
        loggedFirstSample = false
        hasBaseline = false
        lastGyroTs = 0L
        lastRotTs = 0L

        val rateUs = SENSOR_SAMPLING_PERIOD_US
        var anyRegistered = false
        anyRegistered = registerSafe(rotationSensor, rateUs, handler) || anyRegistered
        anyRegistered = registerSafe(gyroSensor, rateUs, handler) || anyRegistered
        anyRegistered = registerSafe(accelSensor, SENSOR_SAMPLING_PERIOD_US, handler) || anyRegistered
        registered = anyRegistered
        Log.i(
            TAG,
            "Native sensor start: registered=$registered rot=${rotationSensor?.name} gyro=${gyroSensor?.name} accel=${accelSensor?.name}"
        )
    }

    @Synchronized
    fun ensureHealthy() {
        if (!activeWanted) return
        if (rotationSensor == null && gyroSensor == null && accelSensor == null) return
        val nowMs = SystemClock.elapsedRealtime()
        val silentMs = nowMs - lastAnySampleElapsedMs
        val stalled = !registered || silentMs > 2800L
        if (stalled && (nowMs - lastRecoveryMs > 5000L)) {
            lastRecoveryMs = nowMs
            Log.w(TAG, "Native sensor recovery triggered (registered=$registered silentMs=$silentMs)")
            stopInternal(clearWanted = false)
            start()
        }
    }

    private fun registerSafe(sensor: Sensor?, rateUs: Int, handler: Handler): Boolean {
        if (sensor == null) return false
        return try {
            sensorManager.registerListener(this, sensor, rateUs, 0, handler)
        } catch (se: SecurityException) {
            Log.w(
                TAG,
                "Rate $rateUs blocked for ${sensor.name}, retrying at ${FALLBACK_SAMPLING_PERIOD_US}us: ${se.message}"
            )
            try {
                sensorManager.registerListener(this, sensor, FALLBACK_SAMPLING_PERIOD_US, 0, handler)
            } catch (e: Exception) {
                Log.e(TAG, "Failed registering ${sensor.name}: ${e.message}")
                false
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed registering ${sensor.name}: ${e.message}")
            false
        }
    }

    @Synchronized
    fun stop() {
        stopInternal(clearWanted = true)
    }

    private fun stopInternal(clearWanted: Boolean) {
        if (clearWanted) {
            activeWanted = false
        }
        if (!registered && sensorThread == null) return
        try {
            sensorManager.unregisterListener(this)
        } catch (_: Exception) {
        }
        registered = false
        hasBaseline = false
        lastGyroTs = 0L
        lastRotTs = 0L
        lastRotElapsedMs = 0L
        gyroLeadX = 0f
        gyroLeadY = 0f
        projX = 0f
        projY = 0f
        gyroIntegX = 0f
        gyroIntegY = 0f
        sensorThread?.quitSafely()
        sensorThread = null
        sensorHandler = null
        Log.i(TAG, "Native sensor stopped (wanted=$activeWanted)")
    }

    override fun onSensorChanged(event: SensorEvent) {
        val nowMs = SystemClock.elapsedRealtime()
        lastAnySampleElapsedMs = nowMs

        when (event.sensor.type) {
            Sensor.TYPE_GAME_ROTATION_VECTOR,
            Sensor.TYPE_ROTATION_VECTOR -> {
                if (event.values.size < 3) return
                val qNormSq =
                    event.values[0] * event.values[0] +
                        event.values[1] * event.values[1] +
                        event.values[2] * event.values[2]
                if (event.values.size >= 4 && qNormSq + event.values[3] * event.values[3] < 1e-4f) {
                    return
                }
                SensorManager.getRotationMatrixFromVector(currR, event.values)
                if (!currR.all { it.isFinite() }) return

                rotSampleCount++
                lastRotElapsedMs = nowMs
                if (!hasBaseline) {
                    System.arraycopy(currR, 0, baseR, 0, 9)
                    hasBaseline = true
                    lastRotTs = event.timestamp
                    if (!loggedFirstSample) {
                        loggedFirstSample = true
                        Log.i(TAG, "Native first rotation vector sample received")
                    }
                } else {
                    val dt = if (lastRotTs != 0L) ((event.timestamp - lastRotTs) * 1e-9f).coerceIn(0f, 0.1f) else 0.016f
                    lastRotTs = event.timestamp

                    val nx = currR[2]
                    val ny = currR[5]
                    val nz = currR[8]
                    val vx = baseR[0] * nx + baseR[3] * ny + baseR[6] * nz
                    val vy = baseR[1] * nx + baseR[4] * ny + baseR[7] * nz

                    if (vx.isFinite() && vy.isFinite()) {
                        projX = vx
                        projY = vy
                        adaptBaseline((0.045f * dt).coerceIn(0f, 0.02f))
                    }
                }
            }
            Sensor.TYPE_GYROSCOPE -> {
                val gx = event.values[0]
                val gy = event.values[1]
                if (!gx.isFinite() || !gy.isFinite()) return

                val targetLeadX = (gy * 0.040f).coerceIn(-0.20f, 0.20f)
                val targetLeadY = (-gx * 0.040f).coerceIn(-0.20f, 0.20f)
                gyroLeadX += (targetLeadX - gyroLeadX) * 0.48f
                gyroLeadY += (targetLeadY - gyroLeadY) * 0.48f

                val useGyroFallback = rotationSensor == null ||
                    (rotSampleCount == 0 && (nowMs - startTimestampMs) > 350L) ||
                    (lastRotElapsedMs != 0L && (nowMs - lastRotElapsedMs) > 1000L)
                if (useGyroFallback) {
                    if (lastGyroTs != 0L) {
                        val dt = (event.timestamp - lastGyroTs) * 1e-9f
                        if (dt in 0f..0.2f) {
                            gyroIntegX = ((gyroIntegX + gy * dt) * 0.995f).coerceIn(-0.55f, 0.55f)
                            gyroIntegY = ((gyroIntegY - gx * dt) * 0.995f).coerceIn(-0.55f, 0.55f)
                            projX = gyroIntegX
                            projY = gyroIntegY
                            hasBaseline = true
                            if (!loggedFirstSample) {
                                loggedFirstSample = true
                                Log.i(TAG, "Native gyroscope fallback tracking active")
                            }
                        }
                    }
                    lastGyroTs = event.timestamp
                }
            }
            Sensor.TYPE_ACCELEROMETER -> {
                val useAccelFallback = (rotationSensor == null && gyroSensor == null) ||
                    (!hasBaseline && (nowMs - startTimestampMs) > 650L) ||
                    (lastRotElapsedMs != 0L && (nowMs - lastRotElapsedMs) > 1200L && lastGyroTs == 0L)
                if (useAccelFallback) {
                    val ax = (event.values[0] / SensorManager.GRAVITY_EARTH).coerceIn(-1f, 1f)
                    val ay = (event.values[1] / SensorManager.GRAVITY_EARTH).coerceIn(-1f, 1f)
                    if (ax.isFinite() && ay.isFinite()) {
                        projX = -ax * 0.7f
                        projY = ay * 0.7f
                        hasBaseline = true
                        if (!loggedFirstSample) {
                            loggedFirstSample = true
                            Log.i(TAG, "Native accelerometer fallback tracking active")
                        }
                    }
                }
            }
        }
    }

    private fun adaptBaseline(alpha: Float) {
        if (alpha <= 0f) return
        for (i in 0 until 9) {
            baseR[i] += (currR[i] - baseR[i]) * alpha
        }
        var c0x = baseR[0]; var c0y = baseR[3]; var c0z = baseR[6]
        var c2x = baseR[2]; var c2y = baseR[5]; var c2z = baseR[8]
        val n2 = sqrt(c2x * c2x + c2y * c2y + c2z * c2z).coerceAtLeast(1e-5f)
        c2x /= n2; c2y /= n2; c2z /= n2

        var c1x = c2y * c0z - c2z * c0y
        var c1y = c2z * c0x - c2x * c0z
        var c1z = c2x * c0y - c2y * c0x
        val n1 = sqrt(c1x * c1x + c1y * c1y + c1z * c1z)
        if (!n1.isFinite() || n1 < 1e-4f) {
            System.arraycopy(currR, 0, baseR, 0, 9)
            return
        }
        c1x /= n1; c1y /= n1; c1z /= n1

        c0x = c1y * c2z - c1z * c2y
        c0y = c1z * c2x - c1x * c2z
        c0z = c1x * c2y - c1y * c2x

        baseR[0] = c0x; baseR[3] = c0y; baseR[6] = c0z
        baseR[1] = c1x; baseR[4] = c1y; baseR[7] = c1z
        baseR[2] = c2x; baseR[5] = c2y; baseR[8] = c2z
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    /** Advances responsive spring-damper physics and returns smoothed tilt in [-1, 1]. */
    fun step(dtSeconds: Float): Pair<Float, Float> {
        val dt = if (dtSeconds.isFinite()) dtSeconds.coerceIn(0.001f, 0.05f) else 0.016f
        val sensorActive = hasBaseline

        var targetX = 0f
        var targetY = 0f
        if (sensorActive) {
            val gain = 6.0f * sensitivity.coerceIn(0.2f, 2.5f)
            targetX = responsiveBoost((projX + gyroLeadX) * gain)
            targetY = responsiveBoost((projY + gyroLeadY) * gain)
        }

        idlePhase += dt * 0.75f
        val idleWeight = if (sensorActive) 0.03f else 0.22f
        targetX = softTanh(targetX + sin(idlePhase) * idleWeight)
        targetY = softTanh(targetY + cos(idlePhase * 0.71f) * idleWeight * 0.75f)

        val stiffness = 235f
        val damping = 27.5f
        val ax = (targetX - posX) * stiffness - velX * damping
        val ay = (targetY - posY) * stiffness - velY * damping
        velX += ax * dt
        velY += ay * dt
        posX = (posX + velX * dt).coerceIn(-1.05f, 1.05f)
        posY = (posY + velY * dt).coerceIn(-1.05f, 1.05f)
        if (!posX.isFinite() || !posY.isFinite()) {
            posX = 0f; posY = 0f; velX = 0f; velY = 0f
        }
        return posX to posY
    }

    private fun responsiveBoost(x: Float): Float {
        if (x == 0f) return 0f
        val mag = abs(x).coerceIn(0f, 3.0f)
        val curved = mag.toDouble().pow(0.76).toFloat()
        return softTanh(sign(x) * curved)
    }

    private fun softTanh(x: Float): Float {
        val clamped = x.coerceIn(-4f, 4f)
        val e2 = exp(2.0 * clamped).toFloat()
        return (e2 - 1f) / (e2 + 1f)
    }

    companion object {
        private const val TAG = "DEPTH_LIVE_WALLPAPER"
        private const val SENSOR_SAMPLING_PERIOD_US = 16_000
        private const val FALLBACK_SAMPLING_PERIOD_US = 20_000
    }
}
