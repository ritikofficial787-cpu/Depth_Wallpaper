package com.example.wallpaper2

import android.app.WallpaperManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executors
import kotlin.math.sqrt

class MainActivity : FlutterActivity() {

    private val wallpaperChannelName = "com.example.wallpaper2/wallpaper"
    private val sensorChannelName = "com.example.wallpaper2/sensors"

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private lateinit var tiltStreamHandler: NativeTiltStreamHandler
    private lateinit var textureRegistry: TextureRegistry
    private val videoPlayers = mutableMapOf<Long, Triple<TextureRegistry.SurfaceTextureEntry, Surface, MediaPlayer>>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        textureRegistry = flutterEngine.renderer
        tiltStreamHandler = NativeTiltStreamHandler(this, mainHandler)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, wallpaperChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAssetCacheDir" -> result.success(DepthWallpaperPrefs.assetCacheDir(this).absolutePath)
                    "isNetworkConnected" -> result.success(isInternetAvailable())
                    "createVideoPlayer" -> handleCreateVideoPlayer(call, result)
                    "disposeVideoPlayer" -> handleDisposeVideoPlayer(call, result)
                    "applyLiveWallpaper" -> handleApplyLiveWallpaper(call, result)
                    "applyStaticWallpaper" -> handleApplyStaticWallpaper(call, result)
                    "updateLiveSettings" -> handleUpdateLiveSettings(call, result)
                    "resetSensorPosition" -> {
                        tiltStreamHandler.resetBaseline()
                        result.success(null)
                    }
                    "getSensorAvailability" -> {
                        result.success(tiltStreamHandler.getAvailabilityMap())
                    }
                    "forceRecoverSensors" -> {
                        tiltStreamHandler.forceRecover()
                        result.success(true)
                    }
                    "isLiveWallpaperActive" -> result.success(isDepthLiveWallpaperActive())
                    "loadAppSettings" -> handleLoadAppSettings(result)
                    "saveAppSettings" -> handleSaveAppSettings(call, result)
                    "loadWallpaperOverrides" -> handleLoadWallpaperOverrides(call, result)
                    "saveWallpaperOverrides" -> handleSaveWallpaperOverrides(call, result)
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, sensorChannelName)
            .setStreamHandler(tiltStreamHandler)
    }

    private fun isInternetAvailable(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val net = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(net) ?: return false
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            } else {
                @Suppress("DEPRECATION")
                cm.activeNetworkInfo?.isConnected == true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun handleCreateVideoPlayer(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val path = (args["path"] as? String) ?: ""
        if (path.isEmpty()) {
            result.error("INVALID_PATH", "Missing MP4 path", null)
            return
        }
        try {
            val entry = textureRegistry.createSurfaceTexture()
            val st = entry.surfaceTexture()
            val surface = Surface(st)
            var replied = false
            val mp = MediaPlayer().apply {
                setDataSource(path)
                setSurface(surface)
                isLooping = true
                setVolume(0f, 0f)
                setOnPreparedListener { readyMp ->
                    try {
                        if (readyMp.videoWidth > 0 && readyMp.videoHeight > 0) {
                            st.setDefaultBufferSize(readyMp.videoWidth, readyMp.videoHeight)
                        }
                    } catch (_: Exception) {
                    }
                    if (!replied) {
                        replied = true
                        readyMp.start()
                        result.success(
                            mapOf(
                                "textureId" to entry.id(),
                                "width" to readyMp.videoWidth,
                                "height" to readyMp.videoHeight,
                            )
                        )
                    }
                }
                setOnErrorListener { failedMp, what, extra ->
                    if (!replied) {
                        replied = true
                        videoPlayers.remove(entry.id())
                        releaseVideoEntry(entry, surface, failedMp)
                        result.error("VIDEO_ERROR", "MediaPlayer error $what/$extra", null)
                    }
                    true
                }
                prepareAsync()
            }
            videoPlayers[entry.id()] = Triple(entry, surface, mp)
        } catch (e: Exception) {
            result.error("VIDEO_INIT_FAILED", e.message, null)
        }
    }

    private fun releaseVideoEntry(
        entry: TextureRegistry.SurfaceTextureEntry,
        surface: Surface,
        mp: MediaPlayer,
    ) {
        try {
            if (mp.isPlaying) mp.stop()
        } catch (_: Exception) {
        }
        try {
            mp.setSurface(null)
            mp.reset()
            mp.release()
        } catch (_: Exception) {
        }
        try {
            surface.release()
            entry.release()
        } catch (_: Exception) {
        }
    }

    private fun handleDisposeVideoPlayer(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val tid = (args["textureId"] as? Number)?.toLong()
        if (tid != null) {
            videoPlayers.remove(tid)?.let { (entry, surface, mp) ->
                releaseVideoEntry(entry, surface, mp)
            }
        }
        result.success(null)
    }

    override fun onResume() {
        super.onResume()
        if (::tiltStreamHandler.isInitialized) {
            tiltStreamHandler.onHostResume()
        }
    }

    override fun onPause() {
        if (::tiltStreamHandler.isInitialized) {
            tiltStreamHandler.onHostPause()
        }
        super.onPause()
    }

    private fun handleApplyLiveWallpaper(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val cfg = DepthWallpaperConfig(
            id = (args["id"] as? String) ?: "samurai-mt-fuji",
            title = (args["title"] as? String) ?: "DEPTH",
            bgAsset = (args["bgAsset"] as? String) ?: "",
            midAsset = (args["midAsset"] as? String) ?: "",
            fgAsset = (args["fgAsset"] as? String) ?: "",
            depthAsset = (args["depthAsset"] as? String) ?: "",
            originalAsset = (args["originalAsset"] as? String) ?: "",
            liveVideoAsset = (args["liveVideoAsset"] as? String) ?: "",
            fgMultiplier = (args["fgMultiplier"] as? Number)?.toFloat() ?: 3.5f,
            midMultiplier = (args["midMultiplier"] as? Number)?.toFloat() ?: 2.2f,
            bgMultiplier = (args["bgMultiplier"] as? Number)?.toFloat() ?: 0.8f,
            depthIntensity = (args["depthIntensity"] as? Number)?.toFloat() ?: 0.96f,
            depthScale = (args["depthScale"] as? Number)?.toFloat() ?: 1.0f,
            sensitivity = (args["sensitivity"] as? Number)?.toFloat() ?: 1.0f,
        )
        DepthWallpaperPrefs.saveConfig(this, cfg)
        Log.i(
            "DEPTH_LIVE_WALLPAPER",
            "Saved selected wallpaper config: id=${cfg.id} bg=${cfg.bgAsset} mid=${cfg.midAsset} fg=${cfg.fgAsset} depth=${cfg.depthAsset}"
        )

        val serviceComponent = ComponentName(this, DepthLiveWallpaperService::class.java)

        val directPreviewIntent = Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER).apply {
            putExtra(WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT, serviceComponent)
        }
        if (launchLiveWallpaperIntent(directPreviewIntent, "direct_preview")) {
            result.success(
                mapOf(
                    "supported" to true,
                    "message" to "Tap Set Wallpaper in the Android preview to activate 3D Live Wallpaper."
                )
            )
            return
        }

        // OEMs may provide only the general live-wallpaper chooser, requiring a manual DEPTH selection.
        if (launchLiveWallpaperIntent(
                Intent(WallpaperManager.ACTION_LIVE_WALLPAPER_CHOOSER),
                "live_wallpaper_chooser",
            )
        ) {
            result.success(
                mapOf(
                    "supported" to true,
                    "message" to "Choose DEPTH 3D Parallax in the Android live-wallpaper picker, then tap Set Wallpaper."
                )
            )
            return
        }

        result.success(
            mapOf(
                "supported" to false,
                "message" to "Android could not open a compatible live-wallpaper picker on this device. No wallpaper was installed. You can still choose Static Wallpaper separately."
            )
        )
    }

    private fun launchLiveWallpaperIntent(intent: Intent, route: String): Boolean {
        val resolvedActivity = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.resolveActivity(
                intent,
                PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
        }

        if (resolvedActivity != null) {
            val activityInfo = resolvedActivity.activityInfo
            try {
                startActivity(
                    Intent(intent).setComponent(
                        ComponentName(activityInfo.packageName, activityInfo.name),
                    ),
                )
                Log.i(
                    "DEPTH_LIVE_WALLPAPER",
                    "Opened $route via ${activityInfo.packageName}/${activityInfo.name}",
                )
                return true
            } catch (e: ActivityNotFoundException) {
                Log.w("DEPTH_LIVE_WALLPAPER", "Resolved $route activity disappeared: ${e.message}")
            } catch (e: SecurityException) {
                Log.w("DEPTH_LIVE_WALLPAPER", "Access denied opening resolved $route: ${e.message}")
            }
        } else {
            Log.i("DEPTH_LIVE_WALLPAPER", "No default activity resolves $route")
        }

        return try {
            startActivity(intent)
            Log.i("DEPTH_LIVE_WALLPAPER", "Opened $route with implicit resolution")
            true
        } catch (e: ActivityNotFoundException) {
            Log.i("DEPTH_LIVE_WALLPAPER", "No activity handles $route: ${e.message}")
            false
        } catch (e: SecurityException) {
            Log.w("DEPTH_LIVE_WALLPAPER", "Access denied opening $route: ${e.message}")
            false
        }
    }

    private fun handleApplyStaticWallpaper(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val enhancedAsset = (args["enhancedAsset"] as? String) ?: ""
        val originalAsset = (args["originalAsset"] as? String) ?: ""
        val chosenAsset = enhancedAsset.ifEmpty { originalAsset }
        val target = (args["target"] as? String) ?: "both"
        if (chosenAsset.isEmpty()) {
            result.success(mapOf("success" to false, "message" to "Missing wallpaper asset path."))
            return
        }

        ioExecutor.execute {
            try {
                val wm = WallpaperManager.getInstance(applicationContext)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !wm.isWallpaperSupported) {
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "success" to false,
                                "message" to "Setting wallpapers is disabled on this device."
                            )
                        )
                    }
                    return@execute
                }

                val displayMetrics = resources.displayMetrics
                val maxTargetDim = maxOf(displayMetrics.widthPixels, displayMetrics.heightPixels, 2160)
                val cachedFile = DepthWallpaperPrefs.resolveLocalAssetFile(applicationContext, chosenAsset)
                val fullPath = "flutter_assets/$chosenAsset"

                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                if (cachedFile != null) {
                    BitmapFactory.decodeFile(cachedFile.absolutePath, bounds)
                } else {
                    assets.open(fullPath).use { BitmapFactory.decodeStream(it, null, bounds) }
                }

                var sample = 1
                while ((bounds.outWidth / sample) > maxTargetDim * 1.4f ||
                    (bounds.outHeight / sample) > maxTargetDim * 1.4f
                ) {
                    sample *= 2
                }

                val opts = BitmapFactory.Options().apply {
                    inSampleSize = sample
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                }
                val bitmap = (if (cachedFile != null) {
                    BitmapFactory.decodeFile(cachedFile.absolutePath, opts)
                } else {
                    assets.open(fullPath).use { BitmapFactory.decodeStream(it, null, opts) }
                }) ?: throw IllegalStateException("Failed to decode $chosenAsset")

                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        val flags = when (target) {
                            "home" -> WallpaperManager.FLAG_SYSTEM
                            "lock" -> WallpaperManager.FLAG_LOCK
                            else -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
                        }
                        wm.setBitmap(bitmap, null, true, flags)
                    } else {
                        wm.setBitmap(bitmap)
                    }
                } finally {
                    bitmap.recycle()
                }

                val label = when (target) {
                    "home" -> "Home Screen"
                    "lock" -> "Lock Screen"
                    else -> "Home & Lock Screen"
                }
                mainHandler.post {
                    result.success(
                        mapOf(
                            "success" to true,
                            "message" to "Static wallpaper installed on $label."
                        )
                    )
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.success(
                        mapOf(
                            "success" to false,
                            "message" to (e.message ?: "Failed to install static wallpaper.")
                        )
                    )
                }
            }
        }
    }

    private fun handleUpdateLiveSettings(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val depthScale = (args["depthScale"] as? Number)?.toFloat() ?: 1.0f
        val sensitivity = (args["sensitivity"] as? Number)?.toFloat() ?: 1.0f
        DepthWallpaperPrefs.updateLiveAdjustments(this, depthScale, sensitivity)
        result.success(null)
    }

    private fun handleLoadAppSettings(result: MethodChannel.Result) {
        val prefs = DepthWallpaperPrefs.prefs(this)
        result.success(
            mapOf(
                "defaultDepthScale" to prefs.getFloat("app_default_depth_scale", 1.0f).toDouble(),
                "defaultSensitivity" to prefs.getFloat("app_default_sensitivity", 1.0f).toDouble(),
                "enableIdleMotion" to prefs.getBoolean("app_enable_idle_motion", true),
                "enableContinuousWarp" to prefs.getBoolean("app_enable_continuous_warp", true),
                "activeWallpaperId" to prefs.getString("selected_id", null),
                "dailyWallpaperId" to prefs.getString("daily_wallpaper_id", null),
                "dailySelectionDate" to prefs.getString("daily_selection_date", null),
                "recentDailyWallpaperIds" to
                    (prefs.getString("daily_recent_ids", "") ?: "")
                        .split('\n')
                        .filter { it.isNotEmpty() },
                "favoriteWallpaperIds" to
                    (prefs.getString("favorite_wallpaper_ids", "") ?: "")
                        .split('\n')
                        .filter { it.isNotEmpty() },
            )
        )
    }

    private fun handleSaveAppSettings(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val editor = DepthWallpaperPrefs.prefs(this).edit()
            .putFloat("app_default_depth_scale", (args["defaultDepthScale"] as? Number)?.toFloat() ?: 1.0f)
            .putFloat("app_default_sensitivity", (args["defaultSensitivity"] as? Number)?.toFloat() ?: 1.0f)
            .putBoolean("app_enable_idle_motion", (args["enableIdleMotion"] as? Boolean) ?: true)
            .putBoolean("app_enable_continuous_warp", (args["enableContinuousWarp"] as? Boolean) ?: true)
            .putString("daily_wallpaper_id", args["dailyWallpaperId"] as? String)
            .putString("daily_selection_date", args["dailySelectionDate"] as? String)
            .putString(
                "daily_recent_ids",
                ((args["recentDailyWallpaperIds"] as? List<*>)
                    ?.filterIsInstance<String>() ?: emptyList()).joinToString("\n"),
            )
            .putString(
                "favorite_wallpaper_ids",
                ((args["favoriteWallpaperIds"] as? List<*>)
                    ?.filterIsInstance<String>() ?: emptyList()).joinToString("\n"),
            )
        val activeId = args["activeWallpaperId"] as? String
        if (!activeId.isNullOrEmpty()) {
            editor.putString("selected_id", activeId)
        }
        editor.apply()
        result.success(null)
    }

    private fun handleLoadWallpaperOverrides(call: MethodCall, result: MethodChannel.Result) {
        val id = (call.arguments as? Map<*, *>)?.get("id") as? String ?: ""
        val prefs = DepthWallpaperPrefs.prefs(this)
        val depthKey = "wp_depth_$id"
        val sensKey = "wp_sens_$id"
        result.success(
            mapOf(
                "depthScale" to if (prefs.contains(depthKey)) prefs.getFloat(depthKey, 1.0f).toDouble() else null,
                "sensitivity" to if (prefs.contains(sensKey)) prefs.getFloat(sensKey, 1.0f).toDouble() else null,
            )
        )
    }

    private fun handleSaveWallpaperOverrides(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val id = (args["id"] as? String) ?: ""
        if (id.isNotEmpty()) {
            DepthWallpaperPrefs.prefs(this).edit()
                .putFloat("wp_depth_$id", (args["depthScale"] as? Number)?.toFloat() ?: 1.0f)
                .putFloat("wp_sens_$id", (args["sensitivity"] as? Number)?.toFloat() ?: 1.0f)
                .apply()
        }
        result.success(null)
    }

    private fun isDepthLiveWallpaperActive(): Boolean {
        return try {
            val info = WallpaperManager.getInstance(this).wallpaperInfo
            info != null &&
                info.packageName == packageName &&
                info.serviceName == DepthLiveWallpaperService::class.java.name
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        videoPlayers.values.forEach { (entry, surface, mp) ->
            releaseVideoEntry(entry, surface, mp)
        }
        videoPlayers.clear()
        if (::tiltStreamHandler.isInitialized) {
            tiltStreamHandler.shutdown()
        }
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}

private class NativeTiltStreamHandler(
    context: Context,
    private val mainHandler: Handler,
) : EventChannel.StreamHandler, SensorEventListener {

    private val sensorManager =
        context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val rotSensor =
        sensorManager.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
            ?: sensorManager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
    private val gyroSensor = sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
    private val accelSensor = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)

    @Volatile
    private var sink: EventChannel.EventSink? = null
    private var sensorThread: HandlerThread? = null
    private var sensorHandler: Handler? = null
    private var registered = false
    private var hostPaused = false

    private val currR = FloatArray(9)
    private val baseR = FloatArray(9)

    @Volatile
    private var hasBaseline = false
    private var projX = 0f
    private var projY = 0f
    private var gyroLeadX = 0f
    private var gyroLeadY = 0f
    private var gyroIntegX = 0f
    private var gyroIntegY = 0f
    private var lastGyroTs = 0L
    private var lastRotTs = 0L
    private var lastRotElapsedMs = 0L
    private var startElapsedMs = 0L
    private var rotSampleCount = 0
    private var loggedFirstSample = false

    @Volatile
    private var lastDispatchMs = 0L

    fun getAvailabilityMap(): Map<String, Any> = mapOf(
        "hasRotation" to (rotSensor != null),
        "hasGyro" to (gyroSensor != null),
        "hasAccel" to (accelSensor != null),
        "registered" to registered,
    )

    fun resetBaseline() {
        if (hasBaseline && currR.all { it.isFinite() }) {
            System.arraycopy(currR, 0, baseR, 0, 9)
        }
        projX = 0f
        projY = 0f
        gyroIntegX = 0f
        gyroIntegY = 0f
        gyroLeadX = 0f
        gyroLeadY = 0f
        Log.i(TAG, "Preview sensor baseline reset")
    }

    fun onHostPause() {
        hostPaused = true
        unregisterListeners()
        Log.i(TAG, "Preview host paused -> listeners unregistered")
    }

    fun onHostResume() {
        hostPaused = false
        if (sink != null) {
            Log.i(TAG, "Preview host resumed -> restarting listeners")
            registerListeners()
        }
    }

    fun forceRecover() {
        hostPaused = false
        if (sink != null) {
            Log.w(TAG, "Preview forceRecover triggered -> re-registering sensors")
            unregisterListeners()
            registerListeners()
        }
    }

    fun shutdown() {
        unregisterListeners()
        sink = null
    }

    private fun registerSafe(sensor: Sensor?, rateUs: Int, handler: Handler): Boolean {
        if (sensor == null) return false
        return try {
            sensorManager.registerListener(this, sensor, rateUs, 0, handler)
        } catch (_: SecurityException) {
            try {
                sensorManager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME, 0, handler)
            } catch (_: Exception) {
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun registerListeners() {
        if (registered || hostPaused) return
        val thread = HandlerThread("DepthPreviewSensorThread").apply { start() }
        val handler = Handler(thread.looper)
        sensorThread = thread
        sensorHandler = handler

        hasBaseline = false
        lastGyroTs = 0L
        lastRotTs = 0L
        lastRotElapsedMs = 0L
        startElapsedMs = SystemClock.elapsedRealtime()
        rotSampleCount = 0
        loggedFirstSample = false
        lastDispatchMs = 0L

        val samplingUs = 16_000
        var anyOk = false
        anyOk = registerSafe(rotSensor, samplingUs, handler) || anyOk
        anyOk = registerSafe(gyroSensor, samplingUs, handler) || anyOk
        anyOk = registerSafe(accelSensor, SensorManager.SENSOR_DELAY_GAME, handler) || anyOk
        registered = anyOk
        Log.i(
            TAG,
            "Preview sensor register: ok=$registered rot=${rotSensor?.name} gyro=${gyroSensor?.name} accel=${accelSensor?.name}"
        )
    }

    private fun unregisterListeners() {
        try {
            sensorManager.unregisterListener(this)
        } catch (_: Exception) {
        }
        registered = false
        sensorThread?.quitSafely()
        sensorThread = null
        sensorHandler = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        hostPaused = false
        unregisterListeners()
        registerListeners()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        unregisterListeners()
        Log.i(TAG, "Preview EventChannel onCancel -> listeners disposed")
    }

    private fun dispatchToFlutter(x: Float, y: Float) {
        val target = sink ?: return
        if (!x.isFinite() || !y.isFinite()) return
        val nowMs = SystemClock.elapsedRealtime()
        if (nowMs - lastDispatchMs < 11L) return
        lastDispatchMs = nowMs
        val payload = listOf(x.toDouble(), y.toDouble())
        mainHandler.post {
            if (sink === target) {
                try {
                    target.success(payload)
                } catch (_: Exception) {
                }
            }
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (sink == null) return
        val nowMs = SystemClock.elapsedRealtime()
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
                        Log.i(TAG, "Preview first rotation sample received")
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
                dispatchToFlutter(projX + gyroLeadX, projY + gyroLeadY)
            }
            Sensor.TYPE_GYROSCOPE -> {
                val gx = event.values[0]
                val gy = event.values[1]
                if (!gx.isFinite() || !gy.isFinite()) return

                val tLeadX = (gy * 0.036f).coerceIn(-0.18f, 0.18f)
                val tLeadY = (-gx * 0.036f).coerceIn(-0.18f, 0.18f)
                gyroLeadX += (tLeadX - gyroLeadX) * 0.45f
                gyroLeadY += (tLeadY - gyroLeadY) * 0.45f

                val rotStalled = rotSensor == null ||
                    (rotSampleCount == 0 && nowMs - startElapsedMs > 400L) ||
                    (lastRotElapsedMs != 0L && nowMs - lastRotElapsedMs > 1000L)
                if (rotStalled) {
                    if (lastGyroTs != 0L) {
                        val dt = (event.timestamp - lastGyroTs) * 1e-9f
                        if (dt in 0f..0.2f) {
                            gyroIntegX = ((gyroIntegX + gy * dt) * 0.996f).coerceIn(-0.55f, 0.55f)
                            gyroIntegY = ((gyroIntegY - gx * dt) * 0.996f).coerceIn(-0.55f, 0.55f)
                            projX = gyroIntegX
                            projY = gyroIntegY
                            hasBaseline = true
                            if (!loggedFirstSample) {
                                loggedFirstSample = true
                                Log.i(TAG, "Preview gyroscope fallback tracking active")
                            }
                        }
                    }
                    lastGyroTs = event.timestamp
                }
                dispatchToFlutter(projX + gyroLeadX, projY + gyroLeadY)
            }
            Sensor.TYPE_ACCELEROMETER -> {
                val needAccel = (rotationSensor == null && gyroSensor == null) ||
                    (!hasBaseline && nowMs - startElapsedMs > 700L) ||
                    (lastRotElapsedMs != 0L && nowMs - lastRotElapsedMs > 1200L && lastGyroTs == 0L)
                if (needAccel) {
                    val ax = (event.values[0] / SensorManager.GRAVITY_EARTH).coerceIn(-1f, 1f)
                    val ay = (event.values[1] / SensorManager.GRAVITY_EARTH).coerceIn(-1f, 1f)
                    if (ax.isFinite() && ay.isFinite()) {
                        projX = -ax * 0.7f
                        projY = ay * 0.7f
                        hasBaseline = true
                        if (!loggedFirstSample) {
                            loggedFirstSample = true
                            Log.i(TAG, "Preview accelerometer fallback tracking active")
                        }
                        dispatchToFlutter(projX, projY)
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

    private val rotationSensor: Sensor? get() = rotSensor

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    companion object {
        private const val TAG = "DEPTH_PARALLAX"
    }
}
