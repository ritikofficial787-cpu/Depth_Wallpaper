package com.example.wallpaper2

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.util.Log
import org.json.JSONObject
import java.io.File

data class DepthWallpaperConfig(
    val id: String,
    val title: String,
    val bgAsset: String,
    val midAsset: String,
    val fgAsset: String,
    val depthAsset: String,
    val originalAsset: String,
    val liveVideoAsset: String = "",
    val fgMultiplier: Float,
    val midMultiplier: Float,
    val bgMultiplier: Float,
    val depthIntensity: Float,
    val depthScale: Float,
    val sensitivity: Float,
)

object DepthWallpaperPrefs {
    private const val TAG = "DEPTH_LIVE_WALLPAPER"
    const val PREFS_NAME = "depth_live_wallpaper_prefs"
    const val ACTION_CONFIG_UPDATED = "com.example.wallpaper2.WALLPAPER_CONFIG_UPDATED"
    private const val CONFIG_FILE_NAME = "depth_live_config.json"
    private const val ASSET_CACHE_DIR_NAME = "depth_assets_cache"

    private const val KEY_ID = "selected_id"
    private const val KEY_TITLE = "selected_title"
    private const val KEY_BG = "bg_asset"
    private const val KEY_MID = "mid_asset"
    private const val KEY_FG = "fg_asset"
    private const val KEY_DEPTH = "depth_asset"
    private const val KEY_ORIGINAL = "original_asset"
    private const val KEY_LIVE_VIDEO = "live_video_asset"
    private const val KEY_FG_MULT = "fg_multiplier"
    private const val KEY_MID_MULT = "mid_multiplier"
    private const val KEY_BG_MULT = "bg_multiplier"
    private const val KEY_DEPTH_INTENSITY = "depth_intensity"
    private const val KEY_DEPTH_SCALE = "depth_scale"
    private const val KEY_SENSITIVITY = "sensitivity"

    fun assetCacheDir(context: Context): File =
        File(context.applicationContext.filesDir, ASSET_CACHE_DIR_NAME).apply { mkdirs() }

    fun resolveLocalAssetFile(context: Context, assetRelativePath: String): File? {
        val norm = assetRelativePath.replace('\\', '/').trimStart('/')
        if (norm.isEmpty()) return null
        val direct = File(norm)
        if (direct.isAbsolute && direct.exists() && direct.length() > 0) {
            return direct
        }
        val cached = File(assetCacheDir(context), norm)
        if (cached.exists() && cached.length() > 0) {
            return cached
        }
        return null
    }

    fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun configFileTimestamp(context: Context): Long {
        return try {
            val f = configFile(context)
            if (f.exists()) f.lastModified() else 0L
        } catch (_: Exception) {
            0L
        }
    }

    private fun configFile(context: Context): File =
        File(context.applicationContext.filesDir, CONFIG_FILE_NAME)

    fun saveConfig(context: Context, config: DepthWallpaperConfig) {
        writeConfigFile(context, config)
        prefs(context).edit()
            .putString(KEY_ID, config.id)
            .putString(KEY_TITLE, config.title)
            .putString(KEY_BG, config.bgAsset)
            .putString(KEY_MID, config.midAsset)
            .putString(KEY_FG, config.fgAsset)
            .putString(KEY_DEPTH, config.depthAsset)
            .putString(KEY_ORIGINAL, config.originalAsset)
            .putString(KEY_LIVE_VIDEO, config.liveVideoAsset)
            .putFloat(KEY_FG_MULT, config.fgMultiplier)
            .putFloat(KEY_MID_MULT, config.midMultiplier)
            .putFloat(KEY_BG_MULT, config.bgMultiplier)
            .putFloat(KEY_DEPTH_INTENSITY, config.depthIntensity)
            .putFloat(KEY_DEPTH_SCALE, config.depthScale)
            .putFloat(KEY_SENSITIVITY, config.sensitivity)
            .commit()
        notifyWallpaperProcess(context)
    }

    fun updateLiveAdjustments(context: Context, depthScale: Float, sensitivity: Float) {
        val updated = loadConfig(context).copy(
            depthScale = depthScale,
            sensitivity = sensitivity,
        )
        writeConfigFile(context, updated)
        prefs(context).edit()
            .putFloat(KEY_DEPTH_SCALE, depthScale)
            .putFloat(KEY_SENSITIVITY, sensitivity)
            .commit()
        notifyWallpaperProcess(context)
    }

    fun loadConfig(context: Context): DepthWallpaperConfig {
        readConfigFile(context)?.let { fileCfg ->
            return upgradeMultipliersIfNeeded(context, fileCfg)
        }

        val p = prefs(context)
        val savedId = p.getString(KEY_ID, null)
        if (!savedId.isNullOrEmpty()) {
            val prefCfg = DepthWallpaperConfig(
                id = savedId,
                title = p.getString(KEY_TITLE, "DEPTH") ?: "DEPTH",
                bgAsset = p.getString(KEY_BG, "") ?: "",
                midAsset = p.getString(KEY_MID, "") ?: "",
                fgAsset = p.getString(KEY_FG, "") ?: "",
                depthAsset = p.getString(KEY_DEPTH, "") ?: "",
                originalAsset = p.getString(KEY_ORIGINAL, "") ?: "",
                liveVideoAsset = p.getString(KEY_LIVE_VIDEO, "") ?: "",
                fgMultiplier = p.getFloat(KEY_FG_MULT, 3.5f),
                midMultiplier = p.getFloat(KEY_MID_MULT, 2.2f),
                bgMultiplier = p.getFloat(KEY_BG_MULT, 0.8f),
                depthIntensity = p.getFloat(KEY_DEPTH_INTENSITY, 0.96f),
                depthScale = p.getFloat(KEY_DEPTH_SCALE, 1.0f),
                sensitivity = p.getFloat(KEY_SENSITIVITY, 1.0f),
            )
            val upgraded = upgradeMultipliersIfNeeded(context, prefCfg)
            writeConfigFile(context, upgraded)
            return upgraded
        }
        return loadDefaultFromManifest(context)
    }

    private fun upgradeMultipliersIfNeeded(
        context: Context,
        cfg: DepthWallpaperConfig,
    ): DepthWallpaperConfig {
        if (cfg.fgMultiplier >= 3.15f) return cfg
        val manifestCfg = loadFromManifestById(context, cfg.id)
        val upgraded = if (manifestCfg != null) {
            cfg.copy(
                bgAsset = manifestCfg.bgAsset.ifEmpty { cfg.bgAsset },
                midAsset = manifestCfg.midAsset.ifEmpty { cfg.midAsset },
                fgAsset = manifestCfg.fgAsset.ifEmpty { cfg.fgAsset },
                depthAsset = manifestCfg.depthAsset.ifEmpty { cfg.depthAsset },
                originalAsset = manifestCfg.originalAsset.ifEmpty { cfg.originalAsset },
                liveVideoAsset = manifestCfg.liveVideoAsset.ifEmpty { cfg.liveVideoAsset },
                fgMultiplier = manifestCfg.fgMultiplier,
                midMultiplier = manifestCfg.midMultiplier,
                bgMultiplier = manifestCfg.bgMultiplier,
                depthIntensity = manifestCfg.depthIntensity,
            )
        } else {
            cfg.copy(fgMultiplier = 3.5f, midMultiplier = 2.2f, bgMultiplier = 0.8f, depthIntensity = 0.96f)
        }
        writeConfigFile(context, upgraded)
        return upgraded
    }

    private fun writeConfigFile(context: Context, config: DepthWallpaperConfig) {
        try {
            val json = JSONObject().apply {
                put(KEY_ID, config.id)
                put(KEY_TITLE, config.title)
                put(KEY_BG, config.bgAsset)
                put(KEY_MID, config.midAsset)
                put(KEY_FG, config.fgAsset)
                put(KEY_DEPTH, config.depthAsset)
                put(KEY_ORIGINAL, config.originalAsset)
                put(KEY_LIVE_VIDEO, config.liveVideoAsset)
                put(KEY_FG_MULT, config.fgMultiplier.toDouble())
                put(KEY_MID_MULT, config.midMultiplier.toDouble())
                put(KEY_BG_MULT, config.bgMultiplier.toDouble())
                put(KEY_DEPTH_INTENSITY, config.depthIntensity.toDouble())
                put(KEY_DEPTH_SCALE, config.depthScale.toDouble())
                put(KEY_SENSITIVITY, config.sensitivity.toDouble())
            }
            val target = configFile(context)
            val tmp = File(target.parentFile, "$CONFIG_FILE_NAME.tmp")
            tmp.writeText(json.toString())
            if (!tmp.renameTo(target)) {
                target.writeText(json.toString())
                tmp.delete()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed writing config file: ${e.message}")
        }
    }

    private fun readConfigFile(context: Context): DepthWallpaperConfig? {
        return try {
            val file = configFile(context)
            if (!file.exists()) return null
            val obj = JSONObject(file.readText())
            val id = obj.optString(KEY_ID, "")
            if (id.isEmpty()) return null
            DepthWallpaperConfig(
                id = id,
                title = obj.optString(KEY_TITLE, "DEPTH"),
                bgAsset = obj.optString(KEY_BG, ""),
                midAsset = obj.optString(KEY_MID, ""),
                fgAsset = obj.optString(KEY_FG, ""),
                depthAsset = obj.optString(KEY_DEPTH, ""),
                originalAsset = obj.optString(KEY_ORIGINAL, ""),
                liveVideoAsset = obj.optString(KEY_LIVE_VIDEO, ""),
                fgMultiplier = obj.optDouble(KEY_FG_MULT, 3.5).toFloat(),
                midMultiplier = obj.optDouble(KEY_MID_MULT, 2.2).toFloat(),
                bgMultiplier = obj.optDouble(KEY_BG_MULT, 0.8).toFloat(),
                depthIntensity = obj.optDouble(KEY_DEPTH_INTENSITY, 0.96).toFloat(),
                depthScale = obj.optDouble(KEY_DEPTH_SCALE, 1.0).toFloat(),
                sensitivity = obj.optDouble(KEY_SENSITIVITY, 1.0).toFloat(),
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun notifyWallpaperProcess(context: Context) {
        try {
            val intent = Intent(ACTION_CONFIG_UPDATED).apply {
                setPackage(context.packageName)
            }
            context.applicationContext.sendBroadcast(intent)
        } catch (_: Exception) {
            // Safe no-op
        }
    }

    private fun openManifestJsonText(context: Context): String? {
        val cachedManifest = resolveLocalAssetFile(context, "assets/manifest.json")
        if (cachedManifest != null) {
            return cachedManifest.readText()
        }
        return try {
            context.assets.open("flutter_assets/assets/manifest.json").bufferedReader().use { it.readText() }
        } catch (_: Exception) {
            null
        }
    }

    private fun loadFromManifestById(context: Context, targetId: String): DepthWallpaperConfig? {
        return try {
            val raw = openManifestJsonText(context) ?: return null
            val root = JSONObject(raw)
            val arr = root.optJSONArray("wallpapers") ?: return null
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                if (obj.optString("id") == targetId) {
                    return parseManifestEntry(obj)
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun loadDefaultFromManifest(context: Context): DepthWallpaperConfig {
        try {
            val raw = openManifestJsonText(context)
            if (raw != null) {
                val root = JSONObject(raw)
                val arr = root.optJSONArray("wallpapers")
                if (arr != null && arr.length() > 0) {
                    var chosen = arr.getJSONObject(0)
                    for (i in 0 until arr.length()) {
                        val obj = arr.getJSONObject(i)
                        if (obj.optString("id") == "samurai-mt-fuji") {
                            chosen = obj
                            break
                        }
                    }
                    val cfg = parseManifestEntry(chosen)
                    writeConfigFile(context, cfg)
                    return cfg
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed loading default manifest entry: ${e.message}")
        }
        return DepthWallpaperConfig(
            id = "default",
            title = "DEPTH",
            bgAsset = "",
            midAsset = "",
            fgAsset = "",
            depthAsset = "",
            originalAsset = "",
            liveVideoAsset = "",
            fgMultiplier = 3.5f,
            midMultiplier = 2.2f,
            bgMultiplier = 0.8f,
            depthIntensity = 0.96f,
            depthScale = 1.0f,
            sensitivity = 1.0f,
        )
    }

    private fun parseManifestEntry(chosen: JSONObject): DepthWallpaperConfig {
        val layers = chosen.optJSONObject("layers") ?: JSONObject()
        val profile = chosen.optJSONObject("depth_profile") ?: JSONObject()
        return DepthWallpaperConfig(
            id = chosen.optString("id", "samurai-mt-fuji"),
            title = chosen.optString("title", "DEPTH Wallpaper"),
            bgAsset = layers.optString("background", ""),
            midAsset = layers.optString("midground", ""),
            fgAsset = layers.optString("foreground", ""),
            depthAsset = chosen.optString("depth_map", ""),
            originalAsset = chosen.optString("original_asset", ""),
            liveVideoAsset = chosen.optString("live_video", ""),
            fgMultiplier = profile.optDouble("fg_multiplier", 3.5).toFloat(),
            midMultiplier = profile.optDouble("mid_multiplier", 2.2).toFloat(),
            bgMultiplier = profile.optDouble("bg_multiplier", 0.8).toFloat(),
            depthIntensity = profile.optDouble("depth_intensity", 0.96).toFloat(),
            depthScale = 1.0f,
            sensitivity = 1.0f,
        )
    }
}
