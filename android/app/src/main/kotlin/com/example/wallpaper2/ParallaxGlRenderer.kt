package com.example.wallpaper2

import android.app.ActivityManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.GLES20
import android.opengl.GLUtils
import android.util.Log
import android.view.SurfaceHolder
import android.os.SystemClock
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import kotlin.math.abs

/**
 * Hardware-accelerated OpenGL ES 2.0 multi-layer 3D depth parallax renderer
 * for Android WallpaperService.Engine, with automatic EGL context/surface recovery.
 */
class ParallaxGlRenderer(private val context: Context) {

    private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
    private var eglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var eglConfig: EGLConfig? = null
    private var activeHolder: SurfaceHolder? = null

    private var program = 0
    private var surfaceWidth = 1080
    private var surfaceHeight = 1920
    private var imageWidth = 1080f
    private var imageHeight = 1920f

    private var bgTex = 0
    private var midTex = 0
    private var fgTex = 0
    private var depthTex = 0
    private var hasMid = false
    private var hasFg = false
    private var hasDepth = false

    private var loadedWallpaperId: String? = null
    private var loadedSignature: String? = null
    private var loggedFirstFrame = false
    private var lastOffsetLogMs = 0L
    private var lastLoggedLayerOffsets = FloatArray(6) { Float.NaN }

    private var aPosLoc = -1
    private var aUvLoc = -1
    private var uScreenSizeLoc = -1
    private var uImageSizeLoc = -1
    private var uTiltLoc = -1
    private var uBgShiftLoc = -1
    private var uMidShiftLoc = -1
    private var uFgShiftLoc = -1
    private var uWarpBgLoc = -1
    private var uWarpMidLoc = -1
    private var uWarpFgLoc = -1
    private var uBgScaleLoc = -1
    private var uMidScaleLoc = -1
    private var uFgScaleLoc = -1
    private var uHasMidLoc = -1
    private var uHasFgLoc = -1
    private var uHasDepthLoc = -1
    private var uBgTexLoc = -1
    private var uMidTexLoc = -1
    private var uFgTexLoc = -1
    private var uDepthTexLoc = -1

    private val quadBuffer: FloatBuffer = ByteBuffer
        .allocateDirect(QUAD_VERTICES.size * 4)
        .order(ByteOrder.nativeOrder())
        .asFloatBuffer()
        .apply {
            put(QUAD_VERTICES)
            position(0)
        }

    fun initEgl(holder: SurfaceHolder): Boolean {
        activeHolder = holder
        releaseEgl()

        val surface = holder.surface
        if (surface == null || !surface.isValid) {
            Log.w(TAG, "initEgl aborted: invalid Surface")
            return false
        }

        eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        if (eglDisplay == EGL14.EGL_NO_DISPLAY) return false

        val version = IntArray(2)
        if (!EGL14.eglInitialize(eglDisplay, version, 0, version, 1)) return false

        val configAttribs = intArrayOf(
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_NONE
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val numConfigs = IntArray(1)
        if (!EGL14.eglChooseConfig(eglDisplay, configAttribs, 0, configs, 0, 1, numConfigs, 0) ||
            numConfigs[0] <= 0
        ) {
            Log.e(TAG, "eglChooseConfig failed")
            return false
        }
        eglConfig = configs[0]

        val contextAttribs = intArrayOf(
            EGL14.EGL_CONTEXT_CLIENT_VERSION, 2,
            EGL14.EGL_NONE
        )
        eglContext = EGL14.eglCreateContext(eglDisplay, eglConfig, EGL14.EGL_NO_CONTEXT, contextAttribs, 0)
        if (eglContext == EGL14.EGL_NO_CONTEXT) {
            Log.e(TAG, "eglCreateContext failed: 0x${Integer.toHexString(EGL14.eglGetError())}")
            return false
        }

        val surfaceAttribs = intArrayOf(EGL14.EGL_NONE)
        eglSurface = EGL14.eglCreateWindowSurface(eglDisplay, eglConfig, surface, surfaceAttribs, 0)
        if (eglSurface == EGL14.EGL_NO_SURFACE) {
            Log.e(TAG, "eglCreateWindowSurface failed: 0x${Integer.toHexString(EGL14.eglGetError())}")
            return false
        }

        if (!EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
            Log.e(TAG, "eglMakeCurrent failed: 0x${Integer.toHexString(EGL14.eglGetError())}")
            return false
        }

        setupProgram()
        val rect = holder.surfaceFrame
        if (rect.width() > 0 && rect.height() > 0) {
            surfaceWidth = rect.width()
            surfaceHeight = rect.height()
            GLES20.glViewport(0, 0, surfaceWidth, surfaceHeight)
        }
        loggedFirstFrame = false
        Log.i(TAG, "EGL initialized cleanly (${surfaceWidth}x${surfaceHeight}), program=$program")
        return program != 0
    }

    fun onSurfaceChanged(width: Int, height: Int) {
        surfaceWidth = width.coerceAtLeast(1)
        surfaceHeight = height.coerceAtLeast(1)
        if (eglDisplay != EGL14.EGL_NO_DISPLAY && eglSurface != EGL14.EGL_NO_SURFACE) {
            if (EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
                GLES20.glViewport(0, 0, surfaceWidth, surfaceHeight)
            }
        }
    }

    fun ensureTextures(config: DepthWallpaperConfig) {
        val primaryPath = config.bgAsset.ifEmpty { config.originalAsset }
        val signature = "${config.id}|$primaryPath|${config.midAsset}|${config.fgAsset}|${config.depthAsset}"
        if (loadedWallpaperId == config.id && loadedSignature == signature && bgTex != 0) return
        deleteTextures()

        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        val isLowRam = am?.isLowRamDevice == true
        val maxLayerDim = if (isLowRam) 1440 else 2688

        val bgRes = loadAssetTexture(primaryPath, maxLayerDim, premultiplied = false)
        if (bgRes != null) {
            bgTex = bgRes.first
            imageWidth = bgRes.second.toFloat()
            imageHeight = bgRes.third.toFloat()
        } else if (config.originalAsset.isNotEmpty() && config.originalAsset != primaryPath) {
            val origRes = loadAssetTexture(config.originalAsset, maxLayerDim, premultiplied = false)
            if (origRes != null) {
                bgTex = origRes.first
                imageWidth = origRes.second.toFloat()
                imageHeight = origRes.third.toFloat()
            }
        }

        midTex = loadAssetTexture(config.midAsset, maxLayerDim, premultiplied = false)?.first ?: 0
        hasMid = midTex != 0

        fgTex = loadAssetTexture(config.fgAsset, maxLayerDim, premultiplied = false)?.first ?: 0
        hasFg = fgTex != 0

        depthTex = loadAssetTexture(config.depthAsset, 1024, premultiplied = false)?.first ?: 0
        hasDepth = depthTex != 0

        loadedWallpaperId = config.id
        loadedSignature = "${config.id}|$primaryPath|${config.midAsset}|${config.fgAsset}|${config.depthAsset}"
        Log.i(TAG, "Loaded textures for '${config.id}': bg=$bgTex (${imageWidth.toInt()}x${imageHeight.toInt()}) mid=$midTex fg=$fgTex depth=$depthTex")
    }

    fun drawFrame(config: DepthWallpaperConfig, tiltX: Float, tiltY: Float) {
        if (eglDisplay == EGL14.EGL_NO_DISPLAY || eglSurface == EGL14.EGL_NO_SURFACE || program == 0) {
            val holder = activeHolder
            if (holder != null && holder.surface?.isValid == true) {
                initEgl(holder)
            }
            if (eglDisplay == EGL14.EGL_NO_DISPLAY || eglSurface == EGL14.EGL_NO_SURFACE || program == 0) {
                return
            }
        }

        if (!EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
            val err = EGL14.eglGetError()
            Log.w(TAG, "eglMakeCurrent failed (0x${Integer.toHexString(err)}), recovering EGL")
            activeHolder?.let { initEgl(it) }
            return
        }

        ensureTextures(config)

        GLES20.glViewport(0, 0, surfaceWidth, surfaceHeight)
        GLES20.glClearColor(0.02f, 0.025f, 0.04f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        if (bgTex == 0) {
            EGL14.eglSwapBuffers(eglDisplay, eglSurface)
            return
        }

        val clampedScale = config.depthScale.coerceIn(0f, 2.0f)
        val dm = context.resources.displayMetrics
        val effectiveW = if (dm.widthPixels > 0 && surfaceWidth > dm.widthPixels * 1.15f) {
            dm.widthPixels.toFloat()
        } else {
            surfaceWidth.toFloat()
        }
        val screenAspect = (effectiveW / surfaceHeight.coerceAtLeast(1).toFloat()).coerceIn(0.35f, 1.8f)
        val yAspectScale = (screenAspect * 1.25f).coerceIn(0.46f, 1.0f)

        val baseUnit = 0.025f * config.depthIntensity * clampedScale
        val bgShiftX = (baseUnit * config.bgMultiplier).coerceIn(0f, 0.040f)
        val midShiftX = (baseUnit * config.midMultiplier).coerceIn(0f, 0.082f)
        val fgShiftX = (baseUnit * config.fgMultiplier).coerceIn(0f, 0.125f)

        val bgShiftY = bgShiftX * yAspectScale
        val midShiftY = midShiftX * yAspectScale
        val fgShiftY = fgShiftX * yAspectScale

        val layerOffsets = floatArrayOf(
            tiltX * bgShiftX, tiltY * bgShiftY,
            tiltX * midShiftX, tiltY * midShiftY,
            tiltX * fgShiftX, tiltY * fgShiftY,
        )
        val nowMs = SystemClock.uptimeMillis()
        val offsetsChanged = layerOffsets.indices.any { index ->
            !lastLoggedLayerOffsets[index].isFinite() ||
                abs(layerOffsets[index] - lastLoggedLayerOffsets[index]) >= 0.003f
        }
        if (offsetsChanged && nowMs - lastOffsetLogMs >= 500L) {
            lastOffsetLogMs = nowMs
            lastLoggedLayerOffsets = layerOffsets
            Log.i(
                TAG,
                "Rendering depth offsets: bg=(${layerOffsets[0]},${layerOffsets[1]}) " +
                    "mid=(${layerOffsets[2]},${layerOffsets[3]}) fg=(${layerOffsets[4]},${layerOffsets[5]})"
            )
        }

        val warpBgX = if (hasDepth) (0.025f * config.depthIntensity * clampedScale).coerceIn(0f, 0.042f) else 0f
        val warpMidX = if (hasDepth) (0.014f * config.depthIntensity * clampedScale).coerceIn(0f, 0.026f) else 0f
        val warpFgX = if (hasDepth) (0.008f * config.depthIntensity * clampedScale).coerceIn(0f, 0.014f) else 0f
        val warpBgY = warpBgX * yAspectScale
        val warpMidY = warpMidX * yAspectScale
        val warpFgY = warpFgX * yAspectScale

        val bgOverscan = safeScale(maxOf(bgShiftX + warpBgX, bgShiftY + warpBgY))
        val midOverscan = safeScale(maxOf(midShiftX + warpMidX, midShiftY + warpMidY))
        val fgOverscan = safeScale(maxOf(fgShiftX + warpFgX, fgShiftY + warpFgY) + 0.014f)

        GLES20.glUseProgram(program)

        quadBuffer.position(0)
        GLES20.glEnableVertexAttribArray(aPosLoc)
        GLES20.glVertexAttribPointer(aPosLoc, 2, GLES20.GL_FLOAT, false, 16, quadBuffer)

        quadBuffer.position(2)
        GLES20.glEnableVertexAttribArray(aUvLoc)
        GLES20.glVertexAttribPointer(aUvLoc, 2, GLES20.GL_FLOAT, false, 16, quadBuffer)

        GLES20.glUniform2f(uScreenSizeLoc, effectiveW, surfaceHeight.toFloat())
        GLES20.glUniform2f(uImageSizeLoc, imageWidth, imageHeight)
        GLES20.glUniform2f(uTiltLoc, tiltX, tiltY)

        GLES20.glUniform2f(uBgShiftLoc, bgShiftX, bgShiftY)
        GLES20.glUniform2f(uMidShiftLoc, midShiftX, midShiftY)
        GLES20.glUniform2f(uFgShiftLoc, fgShiftX, fgShiftY)
        GLES20.glUniform2f(uWarpBgLoc, warpBgX, warpBgY)
        GLES20.glUniform2f(uWarpMidLoc, warpMidX, warpMidY)
        GLES20.glUniform2f(uWarpFgLoc, warpFgX, warpFgY)

        GLES20.glUniform1f(uBgScaleLoc, bgOverscan)
        GLES20.glUniform1f(uMidScaleLoc, midOverscan)
        GLES20.glUniform1f(uFgScaleLoc, fgOverscan)

        GLES20.glUniform1f(uHasMidLoc, if (hasMid) 1f else 0f)
        GLES20.glUniform1f(uHasFgLoc, if (hasFg) 1f else 0f)
        GLES20.glUniform1f(uHasDepthLoc, if (hasDepth) 1f else 0f)

        bindTex(GLES20.GL_TEXTURE0, bgTex, uBgTexLoc, 0)
        bindTex(GLES20.GL_TEXTURE1, if (hasMid) midTex else bgTex, uMidTexLoc, 1)
        bindTex(GLES20.GL_TEXTURE2, if (hasFg) fgTex else bgTex, uFgTexLoc, 2)
        bindTex(GLES20.GL_TEXTURE3, if (hasDepth) depthTex else bgTex, uDepthTexLoc, 3)

        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

        GLES20.glDisableVertexAttribArray(aPosLoc)
        GLES20.glDisableVertexAttribArray(aUvLoc)

        if (!EGL14.eglSwapBuffers(eglDisplay, eglSurface)) {
            val err = EGL14.eglGetError()
            Log.w(TAG, "eglSwapBuffers failed (0x${Integer.toHexString(err)}), recovering EGL")
            activeHolder?.let { initEgl(it) }
            return
        }
        if (!loggedFirstFrame) {
            loggedFirstFrame = true
            Log.i(TAG, "First live parallax frame drawn (${surfaceWidth}x${surfaceHeight})")
        }
    }

    private fun safeScale(maxShift: Float): Float {
        val clamped = abs(maxShift).coerceIn(0f, 0.24f)
        return (1f / (1f - 2.08f * clamped)) + 0.015f
    }

    private fun bindTex(unit: Int, texId: Int, uniformLoc: Int, index: Int) {
        GLES20.glActiveTexture(unit)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texId)
        GLES20.glUniform1i(uniformLoc, index)
    }

    private fun loadAssetTexture(
        assetRelativePath: String,
        maxDim: Int,
        premultiplied: Boolean,
    ): Triple<Int, Int, Int>? {
        if (assetRelativePath.isEmpty()) return null
        val cachedFile = DepthWallpaperPrefs.resolveLocalAssetFile(context, assetRelativePath)
        val fullAssetPath = "flutter_assets/$assetRelativePath"
        return try {
            val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            if (cachedFile != null) {
                BitmapFactory.decodeFile(cachedFile.absolutePath, boundsOpts)
            } else {
                context.assets.open(fullAssetPath).use { BitmapFactory.decodeStream(it, null, boundsOpts) }
            }
            val origW = boundsOpts.outWidth
            val origH = boundsOpts.outHeight
            if (origW <= 0 || origH <= 0) return null

            var sampleSize = 1
            while ((origW / sampleSize) > maxDim || (origH / sampleSize) > maxDim) {
                sampleSize *= 2
            }

            val decodeOpts = BitmapFactory.Options().apply {
                inSampleSize = sampleSize
                inPreferredConfig = Bitmap.Config.ARGB_8888
                inPremultiplied = premultiplied
            }
            val bitmap = if (cachedFile != null) {
                BitmapFactory.decodeFile(cachedFile.absolutePath, decodeOpts)
            } else {
                context.assets.open(fullAssetPath).use {
                    BitmapFactory.decodeStream(it, null, decodeOpts)
                }
            } ?: return null

            val texIds = IntArray(1)
            GLES20.glGenTextures(1, texIds, 0)
            val texId = texIds[0]
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texId)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, bitmap, 0)

            val w = bitmap.width
            val h = bitmap.height
            bitmap.recycle()
            Triple(texId, w, h)
        } catch (e: Exception) {
            Log.w(TAG, "Failed loading texture $fullAssetPath: ${e.message}")
            null
        }
    }

    private fun setupProgram() {
        val vs = compileShader(GLES20.GL_VERTEX_SHADER, VERTEX_SHADER)
        val fs = compileShader(GLES20.GL_FRAGMENT_SHADER, FRAGMENT_SHADER)
        if (vs == 0 || fs == 0) return

        val prog = GLES20.glCreateProgram()
        GLES20.glAttachShader(prog, vs)
        GLES20.glAttachShader(prog, fs)
        GLES20.glLinkProgram(prog)
        GLES20.glDeleteShader(vs)
        GLES20.glDeleteShader(fs)

        val linkStatus = IntArray(1)
        GLES20.glGetProgramiv(prog, GLES20.GL_LINK_STATUS, linkStatus, 0)
        if (linkStatus[0] == 0) {
            Log.e(TAG, "Shader link failed: ${GLES20.glGetProgramInfoLog(prog)}")
            GLES20.glDeleteProgram(prog)
            return
        }
        program = prog
        aPosLoc = GLES20.glGetAttribLocation(program, "aPos")
        aUvLoc = GLES20.glGetAttribLocation(program, "aUv")
        uScreenSizeLoc = GLES20.glGetUniformLocation(program, "uScreenSize")
        uImageSizeLoc = GLES20.glGetUniformLocation(program, "uImageSize")
        uTiltLoc = GLES20.glGetUniformLocation(program, "uTilt")
        uBgShiftLoc = GLES20.glGetUniformLocation(program, "uBgShift")
        uMidShiftLoc = GLES20.glGetUniformLocation(program, "uMidShift")
        uFgShiftLoc = GLES20.glGetUniformLocation(program, "uFgShift")
        uWarpBgLoc = GLES20.glGetUniformLocation(program, "uWarpBg")
        uWarpMidLoc = GLES20.glGetUniformLocation(program, "uWarpMid")
        uWarpFgLoc = GLES20.glGetUniformLocation(program, "uWarpFg")
        uBgScaleLoc = GLES20.glGetUniformLocation(program, "uBgScale")
        uMidScaleLoc = GLES20.glGetUniformLocation(program, "uMidScale")
        uFgScaleLoc = GLES20.glGetUniformLocation(program, "uFgScale")
        uHasMidLoc = GLES20.glGetUniformLocation(program, "uHasMid")
        uHasFgLoc = GLES20.glGetUniformLocation(program, "uHasFg")
        uHasDepthLoc = GLES20.glGetUniformLocation(program, "uHasDepth")
        uBgTexLoc = GLES20.glGetUniformLocation(program, "uBgTex")
        uMidTexLoc = GLES20.glGetUniformLocation(program, "uMidTex")
        uFgTexLoc = GLES20.glGetUniformLocation(program, "uFgTex")
        uDepthTexLoc = GLES20.glGetUniformLocation(program, "uDepthTex")
    }

    private fun compileShader(type: Int, src: String): Int {
        val shader = GLES20.glCreateShader(type)
        GLES20.glShaderSource(shader, src)
        GLES20.glCompileShader(shader)
        val compiled = IntArray(1)
        GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, compiled, 0)
        if (compiled[0] == 0) {
            Log.e(TAG, "Shader compile failed: ${GLES20.glGetShaderInfoLog(shader)}")
            GLES20.glDeleteShader(shader)
            return 0
        }
        return shader
    }

    private fun deleteTextures() {
        val ids = intArrayOf(bgTex, midTex, fgTex, depthTex).filter { it != 0 }.toIntArray()
        if (ids.isNotEmpty() && eglContext != EGL14.EGL_NO_CONTEXT) {
            GLES20.glDeleteTextures(ids.size, ids, 0)
        }
        bgTex = 0
        midTex = 0
        fgTex = 0
        depthTex = 0
        hasMid = false
        hasFg = false
        hasDepth = false
        loadedWallpaperId = null
        loadedSignature = null
    }

    fun releaseEgl() {
        if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
            if (eglSurface != EGL14.EGL_NO_SURFACE && eglContext != EGL14.EGL_NO_CONTEXT) {
                EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
                deleteTextures()
                if (program != 0) {
                    GLES20.glDeleteProgram(program)
                    program = 0
                }
            }
            EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            if (eglSurface != EGL14.EGL_NO_SURFACE) {
                EGL14.eglDestroySurface(eglDisplay, eglSurface)
                eglSurface = EGL14.EGL_NO_SURFACE
            }
            if (eglContext != EGL14.EGL_NO_CONTEXT) {
                EGL14.eglDestroyContext(eglDisplay, eglContext)
                eglContext = EGL14.EGL_NO_CONTEXT
            }
            EGL14.eglTerminate(eglDisplay)
            eglDisplay = EGL14.EGL_NO_DISPLAY
        }
    }

    companion object {
        private const val TAG = "DEPTH_LIVE_WALLPAPER"

        private val QUAD_VERTICES = floatArrayOf(
            -1f, -1f, 0f, 1f,
             1f, -1f, 1f, 1f,
            -1f,  1f, 0f, 0f,
             1f,  1f, 1f, 0f,
        )

        private const val VERTEX_SHADER = """
            attribute vec2 aPos;
            attribute vec2 aUv;
            varying vec2 vUv;
            void main() {
                vUv = aUv;
                gl_Position = vec4(aPos, 0.0, 1.0);
            }
        """

        private const val FRAGMENT_SHADER = """
            #ifdef GL_FRAGMENT_PRECISION_HIGH
            precision highp float;
            #else
            precision mediump float;
            #endif
            varying vec2 vUv;

            uniform vec2 uScreenSize;
            uniform vec2 uImageSize;
            uniform vec2 uTilt;

            uniform vec2 uBgShift;
            uniform vec2 uMidShift;
            uniform vec2 uFgShift;
            uniform vec2 uWarpBg;
            uniform vec2 uWarpMid;
            uniform vec2 uWarpFg;

            uniform float uBgScale;
            uniform float uMidScale;
            uniform float uFgScale;

            uniform float uHasMid;
            uniform float uHasFg;
            uniform float uHasDepth;

            uniform sampler2D uBgTex;
            uniform sampler2D uMidTex;
            uniform sampler2D uFgTex;
            uniform sampler2D uDepthTex;

            vec2 coverUv(vec2 uv, float scale) {
                float screenAspect = uScreenSize.x / max(uScreenSize.y, 1.0);
                float imgAspect = uImageSize.x / max(uImageSize.y, 1.0);
                vec2 coverScale = vec2(1.0);
                if (screenAspect > imgAspect) {
                    coverScale.y = imgAspect / screenAspect;
                } else {
                    coverScale.x = screenAspect / imgAspect;
                }
                return (uv - 0.5) * coverScale / max(scale, 1.0) + 0.5;
            }

            void main() {
                vec2 bgBase = clamp(coverUv(vUv, uBgScale) - uTilt * uBgShift, 0.001, 0.999);
                vec2 bgUv = bgBase;
                if (uHasDepth > 0.5) {
                    float dBg = texture2D(uDepthTex, bgBase).r;
                    bgUv = clamp(bgBase - uTilt * ((dBg - 0.35) * uWarpBg), 0.001, 0.999);
                }
                vec3 color = texture2D(uBgTex, bgUv).rgb;

                if (uHasMid > 0.5) {
                    vec2 midBase = clamp(coverUv(vUv, uMidScale) - uTilt * uMidShift, 0.001, 0.999);
                    vec2 midUv = midBase;
                    if (uHasDepth > 0.5) {
                        float dMid = texture2D(uDepthTex, midBase).r;
                        midUv = clamp(midBase - uTilt * ((dMid - 0.35) * uWarpMid), 0.001, 0.999);
                    }
                    vec4 midSample = texture2D(uMidTex, midUv);
                    color = mix(color, midSample.rgb, midSample.a);
                }

                if (uHasFg > 0.5) {
                    vec2 fgBase = clamp(coverUv(vUv, uFgScale) - uTilt * uFgShift, 0.001, 0.999);
                    vec2 fgUv = fgBase;
                    if (uHasDepth > 0.5) {
                        float dFg = texture2D(uDepthTex, fgBase).r;
                        fgUv = clamp(fgBase - uTilt * ((dFg - 0.55) * uWarpFg), 0.001, 0.999);
                    }
                    vec4 fgSample = texture2D(uFgTex, fgUv);
                    color = mix(color, fgSample.rgb, fgSample.a);
                }

                gl_FragColor = vec4(color, 1.0);
            }
        """
    }
}
