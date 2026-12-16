package com.example.wallpaper2

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.service.wallpaper.WallpaperService
import android.util.Log
import android.view.SurfaceHolder

/**
 * Native Android Live Wallpaper service running in dedicated `:wallpaper` process,
 * managing independent hardware sensors, automatic sensor health recovery, cross-process
 * config hot-reload, multi-layer OpenGL ES 2.0 3D parallax rendering, and native
 * hardware-decoded MP4 video loop playback for live video wallpapers.
 */
class DepthLiveWallpaperService : WallpaperService() {

    override fun onCreate() {
        super.onCreate()
        Log.i(TAG, "DepthLiveWallpaperService onCreate")
    }

    override fun onCreateEngine(): Engine {
        Log.i(TAG, "DepthLiveWallpaperService onCreateEngine")
        return DepthEngine()
    }

    inner class DepthEngine : Engine() {
        private var renderThread: HandlerThread? = null
        private var renderHandler: Handler? = null
        private var renderer: ParallaxGlRenderer? = null
        private var tiltController: SensorTiltController? = null

        private var mediaPlayer: MediaPlayer? = null
        private var activeVideoPath: String? = null
        private var mediaPrepared = false
        private var latestHolder: SurfaceHolder? = null

        @Volatile
        private var surfaceReady = false

        @Volatile
        private var engineVisible = false

        @Volatile
        private var config: DepthWallpaperConfig = DepthWallpaperPrefs.loadConfig(applicationContext)

        @Volatile
        private var knownConfigTimestamp = 0L

        @Volatile
        private var homeOffsetX = 0f

        private var lastFrameMs = 0L
        private var lastWatchdogMs = 0L
        private var lastOffsetLogMs = 0L
        private var lastLoggedTiltX = Float.NaN
        private var lastLoggedTiltY = Float.NaN
        private var receiverRegistered = false

        private val configReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                reloadConfig("broadcast")
            }
        }

        private fun isVideoConfig(cfg: DepthWallpaperConfig): Boolean =
            cfg.liveVideoAsset.isNotEmpty() &&
                DepthWallpaperPrefs.resolveLocalAssetFile(applicationContext, cfg.liveVideoAsset) != null

        private fun reloadConfig(reason: String) {
            val updated = DepthWallpaperPrefs.loadConfig(applicationContext)
            config = updated
            knownConfigTimestamp = DepthWallpaperPrefs.configFileTimestamp(applicationContext)
            tiltController?.sensitivity = updated.sensitivity
            Log.i(
                TAG,
                "Native config loaded ($reason): id=${updated.id} video=${updated.liveVideoAsset} " +
                    "fg=${updated.fgMultiplier} mid=${updated.midMultiplier} bg=${updated.bgMultiplier} " +
                    "sens=${updated.sensitivity} scale=${updated.depthScale}"
            )
            reconcileActiveState("config_$reason")
        }

        private fun releaseVideoPlayer() {
            val mp = mediaPlayer
            mediaPlayer = null
            activeVideoPath = null
            mediaPrepared = false
            if (mp != null) {
                try {
                    if (mp.isPlaying) mp.stop()
                } catch (_: Exception) {
                }
                try {
                    mp.setSurface(null)
                } catch (_: Exception) {
                }
                try {
                    mp.reset()
                    mp.release()
                } catch (_: Exception) {
                }
                Log.i(TAG, "Native live video player released")
            }
        }

        private fun ensureVideoPlayback(cfg: DepthWallpaperConfig, visibleNow: Boolean) {
            val holder = latestHolder ?: return
            if (holder.surface?.isValid != true) return
            val videoFile = DepthWallpaperPrefs.resolveLocalAssetFile(
                applicationContext,
                cfg.liveVideoAsset,
            ) ?: return

            if (mediaPlayer != null && activeVideoPath == videoFile.absolutePath) {
                try {
                    mediaPlayer?.setSurface(holder.surface)
                    if (mediaPrepared) {
                        if (visibleNow && mediaPlayer?.isPlaying == false) {
                            mediaPlayer?.start()
                        } else if (!visibleNow && mediaPlayer?.isPlaying == true) {
                            mediaPlayer?.pause()
                        }
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Video resume error, reinitializing: ${e.message}")
                    releaseVideoPlayer()
                }
                if (mediaPlayer != null) return
            }

            releaseVideoPlayer()
            renderer?.releaseEgl()

            try {
                val mp = MediaPlayer().apply {
                    setDataSource(videoFile.absolutePath)
                    setSurface(holder.surface)
                    isLooping = true
                    setVolume(0f, 0f)
                    setVideoScalingMode(MediaPlayer.VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING)
                    setOnPreparedListener { readyMp ->
                        mediaPrepared = true
                        if ((engineVisible || isVisible) && latestHolder?.surface?.isValid == true) {
                            try {
                                readyMp.start()
                            } catch (_: Exception) {
                            }
                        }
                        Log.i(TAG, "Native live video prepared: ${videoFile.name}")
                    }
                    setOnErrorListener { _, what, extra ->
                        Log.w(TAG, "Native MediaPlayer error what=$what extra=$extra")
                        releaseVideoPlayer()
                        true
                    }
                    prepareAsync()
                }
                mediaPlayer = mp
                activeVideoPath = videoFile.absolutePath
            } catch (e: Exception) {
                Log.e(TAG, "Failed starting native live video: ${e.message}")
                releaseVideoPlayer()
            }
        }

        private fun reconcileActiveState(reason: String) {
            val visibleNow = engineVisible || isVisible
            val activeCfg = config
            val videoMode = isVideoConfig(activeCfg)

            renderHandler?.removeCallbacks(renderRunnable)
            if (videoMode) {
                tiltController?.stop()
                renderHandler?.post {
                    if (surfaceReady && latestHolder?.surface?.isValid == true) {
                        ensureVideoPlayback(activeCfg, visibleNow)
                    } else if (!visibleNow) {
                        try {
                            if (mediaPlayer?.isPlaying == true) {
                                mediaPlayer?.pause()
                            }
                        } catch (_: Exception) {
                        }
                    }
                }
            } else {
                renderHandler?.post {
                    releaseVideoPlayer()
                    val holder = latestHolder
                    if (surfaceReady && holder != null && holder.surface?.isValid == true) {
                        if (visibleNow) {
                            tiltController?.sensitivity = activeCfg.sensitivity
                            tiltController?.start()
                            renderHandler?.removeCallbacks(renderRunnable)
                            renderHandler?.post(renderRunnable)
                        } else {
                            tiltController?.stop()
                            renderer?.drawFrame(activeCfg, 0f, 0f)
                        }
                    } else if (!visibleNow) {
                        tiltController?.stop()
                    }
                }
            }
            Log.i(
                TAG,
                "Engine state reconciled ($reason): videoMode=$videoMode isPreview=$isPreview surfaceReady=$surfaceReady visible=$visibleNow"
            )
        }

        private val renderRunnable = object : Runnable {
            override fun run() {
                renderHandler?.removeCallbacks(this)
                if (!surfaceReady || !(engineVisible || isVisible)) return
                val activeConfig = config
                if (isVideoConfig(activeConfig)) return

                val now = SystemClock.uptimeMillis()
                val dt = if (lastFrameMs == 0L) 0.016f else ((now - lastFrameMs) / 1000f)
                lastFrameMs = now

                if (now - lastWatchdogMs >= 2000L) {
                    lastWatchdogMs = now
                    val diskTs = DepthWallpaperPrefs.configFileTimestamp(applicationContext)
                    if (diskTs != 0L && diskTs != knownConfigTimestamp) {
                        reloadConfig("disk_sync")
                        return
                    }
                    tiltController?.ensureHealthy()
                }

                val controller = tiltController
                controller?.sensitivity = activeConfig.sensitivity
                val (tx, ty) = controller?.step(dt) ?: (0f to 0f)

                val offsetChanged = !lastLoggedTiltX.isFinite() ||
                    kotlin.math.abs(tx - lastLoggedTiltX) >= 0.015f ||
                    kotlin.math.abs(ty - lastLoggedTiltY) >= 0.015f
                if (offsetChanged && now - lastOffsetLogMs >= 500L) {
                    lastOffsetLogMs = now
                    lastLoggedTiltX = tx
                    lastLoggedTiltY = ty
                    Log.i(
                        TAG,
                        "Live sensor offsets changed: tx=$tx ty=$ty homeX=$homeOffsetX (isPreview=$isPreview)"
                    )
                }

                val combinedX = (tx + homeOffsetX).coerceIn(-1.05f, 1.05f)
                renderer?.drawFrame(activeConfig, combinedX, ty)

                val frameElapsed = SystemClock.uptimeMillis() - now
                val delayMs = (16L - frameElapsed).coerceAtLeast(1L)
                if (surfaceReady && (engineVisible || isVisible)) {
                    renderHandler?.postDelayed(this, delayMs)
                }
            }
        }

        override fun onCreate(surfaceHolder: SurfaceHolder) {
            super.onCreate(surfaceHolder)
            Log.i(TAG, "DepthEngine onCreate (isPreview=$isPreview)")
            latestHolder = surfaceHolder
            tiltController = SensorTiltController(applicationContext)
            renderer = ParallaxGlRenderer(applicationContext)
            renderThread = HandlerThread("DepthWallpaperGL").apply { start() }
            renderHandler = Handler(renderThread!!.looper)
            config = DepthWallpaperPrefs.loadConfig(applicationContext)
            knownConfigTimestamp = DepthWallpaperPrefs.configFileTimestamp(applicationContext)

            val filter = IntentFilter(DepthWallpaperPrefs.ACTION_CONFIG_UPDATED)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                applicationContext.registerReceiver(configReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                applicationContext.registerReceiver(configReceiver, filter)
            }
            receiverRegistered = true
        }

        override fun onSurfaceCreated(holder: SurfaceHolder) {
            super.onSurfaceCreated(holder)
            latestHolder = holder
            config = DepthWallpaperPrefs.loadConfig(applicationContext)
            knownConfigTimestamp = DepthWallpaperPrefs.configFileTimestamp(applicationContext)
            val visibleNow = isVisible || engineVisible
            Log.i(TAG, "onSurfaceCreated (isPreview=$isPreview visible=$visibleNow id=${config.id})")
            renderHandler?.post {
                val cfg = config
                if (isVideoConfig(cfg)) {
                    surfaceReady = holder.surface?.isValid == true
                    if (surfaceReady) {
                        ensureVideoPlayback(cfg, visibleNow)
                    }
                } else {
                    releaseVideoPlayer()
                    val ok = renderer?.initEgl(holder) == true
                    surfaceReady = ok
                    if (ok) {
                        renderer?.drawFrame(cfg, 0f, 0f)
                        if (visibleNow) {
                            lastFrameMs = 0L
                            tiltController?.sensitivity = cfg.sensitivity
                            tiltController?.start()
                            renderHandler?.removeCallbacks(renderRunnable)
                            renderHandler?.post(renderRunnable)
                        }
                    }
                }
            }
        }

        override fun onSurfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            super.onSurfaceChanged(holder, format, width, height)
            latestHolder = holder
            Log.i(TAG, "onSurfaceChanged ${width}x${height} (isPreview=$isPreview visible=${engineVisible || isVisible})")
            renderHandler?.post {
                val cfg = config
                if (isVideoConfig(cfg)) {
                    surfaceReady = holder.surface?.isValid == true
                    if (surfaceReady) {
                        ensureVideoPlayback(cfg, engineVisible || isVisible)
                    }
                } else {
                    releaseVideoPlayer()
                    renderer?.onSurfaceChanged(width, height)
                    if (!surfaceReady && holder.surface?.isValid == true) {
                        surfaceReady = renderer?.initEgl(holder) == true
                    }
                    if (surfaceReady) {
                        if (engineVisible || isVisible) {
                            tiltController?.start()
                            renderHandler?.removeCallbacks(renderRunnable)
                            renderHandler?.post(renderRunnable)
                        } else {
                            renderer?.drawFrame(cfg, 0f, 0f)
                        }
                    }
                }
            }
        }

        override fun onSurfaceRedrawNeeded(holder: SurfaceHolder) {
            super.onSurfaceRedrawNeeded(holder)
            latestHolder = holder
            config = DepthWallpaperPrefs.loadConfig(applicationContext)
            knownConfigTimestamp = DepthWallpaperPrefs.configFileTimestamp(applicationContext)
            renderHandler?.post {
                val cfg = config
                if (isVideoConfig(cfg)) {
                    surfaceReady = holder.surface?.isValid == true
                    if (surfaceReady) {
                        ensureVideoPlayback(cfg, engineVisible || isVisible)
                    }
                } else {
                    releaseVideoPlayer()
                    if (!surfaceReady && holder.surface?.isValid == true) {
                        surfaceReady = renderer?.initEgl(holder) == true
                    }
                    if (surfaceReady) {
                        if (engineVisible || isVisible) {
                            lastFrameMs = 0L
                            tiltController?.start()
                            renderHandler?.removeCallbacks(renderRunnable)
                            renderHandler?.post(renderRunnable)
                        } else {
                            renderer?.drawFrame(cfg, 0f, 0f)
                        }
                    }
                }
            }
        }

        override fun onVisibilityChanged(visible: Boolean) {
            super.onVisibilityChanged(visible)
            engineVisible = visible
            if (visible) {
                config = DepthWallpaperPrefs.loadConfig(applicationContext)
                knownConfigTimestamp = DepthWallpaperPrefs.configFileTimestamp(applicationContext)
                lastFrameMs = 0L
                lastWatchdogMs = 0L
            }
            reconcileActiveState("visibility_$visible")
        }

        override fun onOffsetsChanged(
            xOffset: Float,
            yOffset: Float,
            xOffsetStep: Float,
            yOffsetStep: Float,
            xPixelOffset: Int,
            yPixelOffset: Int,
        ) {
            super.onOffsetsChanged(xOffset, yOffset, xOffsetStep, yOffsetStep, xPixelOffset, yPixelOffset)
            homeOffsetX = if (xOffsetStep > 0f && xOffsetStep < 1f) {
                ((xOffset - 0.5f) * 0.22f).coerceIn(-0.22f, 0.22f)
            } else {
                0f
            }
        }

        override fun onSurfaceDestroyed(holder: SurfaceHolder) {
            super.onSurfaceDestroyed(holder)
            Log.i(TAG, "onSurfaceDestroyed (isPreview=$isPreview)")
            surfaceReady = false
            tiltController?.stop()
            renderHandler?.removeCallbacks(renderRunnable)
            renderHandler?.post {
                releaseVideoPlayer()
                renderer?.releaseEgl()
            }
        }

        override fun onDestroy() {
            Log.i(TAG, "DepthEngine onDestroy (isPreview=$isPreview)")
            if (receiverRegistered) {
                try {
                    applicationContext.unregisterReceiver(configReceiver)
                } catch (_: Exception) {
                }
                receiverRegistered = false
            }
            engineVisible = false
            surfaceReady = false
            tiltController?.stop()
            renderHandler?.removeCallbacks(renderRunnable)
            renderHandler?.post {
                releaseVideoPlayer()
                renderer?.releaseEgl()
                renderThread?.quitSafely()
            }
            super.onDestroy()
        }
    }

    companion object {
        private const val TAG = "DEPTH_LIVE_WALLPAPER"
    }
}
