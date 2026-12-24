package com.touchcontroller.mobile_client

import android.app.Activity
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.util.Log
import android.view.Surface
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.random.Random

/**
 * Procedural cockpit sound synthesis (ported from PhoneDeck SoundEngine) + hardware gravity/tilt
 * steering sensor exposed to Flutter over MethodChannel & EventChannel without extra plugins.
 */
class TruckHardwareBridge(private val activity: Activity) {

    companion object {
        const val METHOD_CHANNEL = "com.touchcontroller.mobile_client/truckpad"
        const val TILT_CHANNEL = "com.touchcontroller.mobile_client/tilt"
    }

    private val soundEngine = TruckSoundEngine()
    private var tiltSensor: TiltSensorListener? = null
    private var tiltSink: EventChannel.EventSink? = null

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "playClick" -> { soundEngine.playClick(); result.success(true) }
                "playRetarderClick" -> { soundEngine.playRetarderClick(); result.success(true) }
                "playGearShift" -> { soundEngine.playGearShift(); result.success(true) }
                "playAirBrake" -> { soundEngine.playAirBrake(); result.success(true) }
                "playTurnSignal" -> {
                    val tock = call.argument<Boolean>("tock") ?: false
                    soundEngine.playTurnSignal(tock)
                    result.success(true)
                }
                "playCbSquelch" -> { soundEngine.playCbSquelch(); result.success(true) }
                "startHorn" -> { soundEngine.startHorn(); result.success(true) }
                "stopHorn" -> { soundEngine.stopHorn(); result.success(true) }
                "startEngine" -> { soundEngine.startEngine(); result.success(true) }
                "stopEngine" -> { soundEngine.stopEngine(); result.success(true) }
                "updateEngineRpm" -> {
                    val rpm = (call.argument<Double>("rpm") ?: 650.0).toFloat()
                    soundEngine.updateEngineRpm(rpm)
                    result.success(true)
                }
                "setConfig" -> {
                    call.argument<Boolean>("enabled")?.let { soundEngine.enabled = it }
                    call.argument<Double>("volume")?.let { soundEngine.volume = it.toFloat() }
                    call.argument<Boolean>("muted")?.let { soundEngine.muted = it }
                    result.success(true)
                }
                "isTiltAvailable" -> {
                    val mgr = activity.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
                    val has = mgr?.getDefaultSensor(Sensor.TYPE_GRAVITY) != null ||
                        mgr?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) != null
                    result.success(has)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, TILT_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                tiltSink = events
                tiltSensor?.stop()
                tiltSensor = TiltSensorListener(activity) { deg ->
                    activity.runOnUiThread { tiltSink?.success(deg.toDouble()) }
                }.also { it.start() }
            }

            override fun onCancel(arguments: Any?) {
                tiltSensor?.stop()
                tiltSensor = null
                tiltSink = null
            }
        })
    }

    fun release() {
        tiltSensor?.stop()
        tiltSensor = null
        tiltSink = null
        soundEngine.release()
    }
}

private class TiltSensorListener(
    private val activity: Activity,
    private val onAngle: (Float) -> Unit
) : SensorEventListener {

    private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val sensor: Sensor? = sensors?.getDefaultSensor(Sensor.TYPE_GRAVITY)
        ?: sensors?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private var started = false
    private var smoothed = Float.NaN

    fun start(): Boolean {
        val mgr = sensors ?: return false
        val s = sensor ?: return false
        if (started) return true
        started = true
        smoothed = Float.NaN
        mgr.registerListener(this, s, SensorManager.SENSOR_DELAY_GAME)
        return true
    }

    fun stop() {
        if (!started) return
        started = false
        sensors?.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent) {
        val x = event.values[0]
        val y = event.values[1]
        val rotation = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            activity.display?.rotation ?: Surface.ROTATION_0
        } else {
            @Suppress("DEPRECATION")
            (activity.getSystemService(Context.WINDOW_SERVICE) as? WindowManager)?.defaultDisplay?.rotation
                ?: Surface.ROTATION_0
        }
        val (sx, sy) = when (rotation) {
            Surface.ROTATION_90 -> -y to x
            Surface.ROTATION_180 -> -x to -y
            Surface.ROTATION_270 -> y to -x
            else -> x to y
        }
        if (hypot(sx, sy) < 3f) return
        val raw = Math.toDegrees(atan2(-sx, sy).toDouble()).toFloat()
        val alpha = if (event.sensor.type == Sensor.TYPE_GRAVITY) 0.65f else 0.15f
        smoothed = if (smoothed.isNaN()) raw else smoothed + (raw - smoothed) * alpha
        onAngle(smoothed)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}

private class TruckSoundEngine {
    companion object {
        private const val TAG = "TruckSoundEngine"
        private const val SAMPLE_RATE = 22050
        private const val LOOP_SAMPLES = SAMPLE_RATE / 2
    }

    var enabled = true
        set(value) {
            field = value
            if (!value) {
                stopHorn()
                stopEngine()
            }
        }

    var volume = 0.8f
        set(value) {
            field = value.coerceIn(0f, 1f)
            applyVolume()
        }

    var muted = false
        set(value) {
            field = value
            applyVolume()
        }

    private val click = oneShot(synthClick(1000.0, 0.025))
    private val gearShift = oneShot(synthGearShift())
    private val clickLow = oneShot(synthClick(600.0, 0.03))
    private val airBrake = oneShot(synthAirBrake())
    private val tick = oneShot(synthClick(2200.0, 0.012))
    private val tock = oneShot(synthClick(1600.0, 0.012))
    private val squelch = oneShot(synthNoiseBurst(0.16))
    private val starter = oneShot(synthStarter())
    private val horn = loop(synthHorn())
    private val engine = loop(synthEngine())

    private val allTracks = listOfNotNull(click, clickLow, gearShift, airBrake, tick, tock, squelch, starter, horn, engine)
    private var engineOn = false

    init {
        applyVolume()
    }

    fun playClick() = play(click)
    fun playRetarderClick() = play(clickLow)
    fun playGearShift() = play(gearShift)
    fun playAirBrake() = play(airBrake)
    fun playTurnSignal(isTock: Boolean) = play(if (isTock) tock else tick)
    fun playCbSquelch() = play(squelch)

    fun startHorn() {
        if (!enabled) return
        restartLoop(horn)
    }

    fun stopHorn() {
        horn?.let { runCatching { it.pause() } }
    }

    fun startEngine() {
        if (!enabled) return
        engineOn = true
        play(starter)
        engine?.let { runCatching { it.playbackRate = SAMPLE_RATE } }
        restartLoop(engine)
    }

    fun stopEngine() {
        engineOn = false
        engine?.let { runCatching { it.pause() } }
    }

    fun updateEngineRpm(rpm: Float) {
        if (!engineOn) return
        val ratio = (rpm / 650f).coerceIn(1f, 2f)
        engine?.let { runCatching { it.playbackRate = (SAMPLE_RATE * ratio).toInt() } }
    }

    fun release() {
        allTracks.forEach { runCatching { it.release() } }
    }

    private fun play(track: AudioTrack?) {
        if (!enabled || track == null) return
        runCatching {
            track.stop()
            track.reloadStaticData()
            track.play()
        }
    }

    private fun restartLoop(track: AudioTrack?) {
        if (track == null) return
        runCatching {
            track.pause()
            track.playbackHeadPosition = 0
            track.setLoopPoints(0, LOOP_SAMPLES, -1)
            track.play()
        }.onFailure { Log.w(TAG, "Unable to restart loop", it) }
    }

    private fun applyVolume() {
        val v = if (muted) 0f else volume
        allTracks.forEach {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                runCatching { it.setVolume(v) }
            }
        }
    }

    private fun oneShot(samples: ShortArray) = createTrack(samples, loop = false)
    private fun loop(samples: ShortArray) = createTrack(samples, loop = true)

    private fun createTrack(samples: ShortArray, loop: Boolean): AudioTrack? = try {
        AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(SAMPLE_RATE)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(samples.size * 2)
            .build()
            .apply {
                write(samples, 0, samples.size)
                if (loop) setLoopPoints(0, samples.size, -1)
            }
    } catch (e: Exception) {
        Log.w(TAG, "Unable to create audio track", e)
        null
    }

    private fun toPcm(buffer: DoubleArray): ShortArray {
        val peak = buffer.maxOf { abs(it) }.coerceAtLeast(1e-6)
        val gain = 0.9 / peak
        return ShortArray(buffer.size) { (buffer[it] * gain * Short.MAX_VALUE).toInt().toShort() }
    }

    private fun synthClick(freq: Double, seconds: Double): ShortArray {
        val n = (SAMPLE_RATE * seconds).toInt()
        return toPcm(DoubleArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            sin(2 * PI * freq * t) * exp(-t * 180)
        })
    }

    private fun synthGearShift(): ShortArray {
        val n = (SAMPLE_RATE * 0.16).toInt()
        val rnd = Random(7)
        return toPcm(DoubleArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val first = if (t < 0.05) (sin(2 * PI * 140 * t) + rnd.nextDouble(-0.6, 0.6)) * exp(-t * 60) else 0.0
            val t2 = t - 0.07
            val second = if (t2 > 0) (sin(2 * PI * 95 * t2) + rnd.nextDouble(-0.8, 0.8)) * exp(-t2 * 45) else 0.0
            first * 0.7 + second
        })
    }

    private fun synthAirBrake(): ShortArray {
        val n = (SAMPLE_RATE * 0.55).toInt()
        val rnd = Random(3)
        var lp = 0.0
        return toPcm(DoubleArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val noise = rnd.nextDouble(-1.0, 1.0)
            lp += (noise - lp) * 0.55
            val attack = (t / 0.015).coerceAtMost(1.0)
            (noise - lp * 0.6) * attack * exp(-t * 6)
        })
    }

    private fun synthNoiseBurst(seconds: Double): ShortArray {
        val n = (SAMPLE_RATE * seconds).toInt()
        val rnd = Random(11)
        return toPcm(DoubleArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            rnd.nextDouble(-1.0, 1.0) * exp(-t * 14)
        })
    }

    private fun synthStarter(): ShortArray {
        val n = (SAMPLE_RATE * 0.8).toInt()
        val rnd = Random(5)
        return toPcm(DoubleArray(n) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val crank = 0.5 + 0.5 * sin(2 * PI * 9 * t)
            val body = sin(2 * PI * 55 * t) + 0.5 * sin(2 * PI * 110 * t) + rnd.nextDouble(-0.4, 0.4)
            body * crank * (1 - t / 0.8)
        })
    }

    private fun synthHorn(): ShortArray {
        val buffer = DoubleArray(LOOP_SAMPLES) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            var v = 0.0
            for (h in 1..4) {
                v += sin(2 * PI * 310 * h * t) / h
                v += sin(2 * PI * 370 * h * t) / h
            }
            v
        }
        return toPcm(buffer)
    }

    private fun synthEngine(): ShortArray {
        val buffer = DoubleArray(LOOP_SAMPLES) { i ->
            val t = i.toDouble() / SAMPLE_RATE
            val firing = 0.6 + 0.4 * sin(2 * PI * 32 * t)
            (sin(2 * PI * 32 * t) + 0.6 * sin(2 * PI * 64 * t) + 0.3 * sin(2 * PI * 96 * t) +
                0.15 * sin(2 * PI * 192 * t)) * firing
        }
        return toPcm(buffer)
    }
}
