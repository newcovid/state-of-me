package io.github.stateofme

import android.app.AppOpsManager
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.media.session.MediaSessionManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** Pure JVM-testable JSON <-> Map/List codec compatible with Flutter StandardMethodCodec. */
object JsonCodec {
    fun toMap(json: JSONObject): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        val keys = json.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            out[key] = convertFromJson(json.opt(key))
        }
        return out
    }

    fun toList(array: JSONArray): List<Any?> {
        val out = ArrayList<Any?>(array.length())
        for (i in 0 until array.length()) {
            out.add(convertFromJson(array.opt(i)))
        }
        return out
    }

    private fun convertFromJson(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> toMap(value)
        is JSONArray -> toList(value)
        is Boolean, is Int, is Long, is Double, is String -> value
        is Number -> value.toDouble()
        else -> value.toString()
    }

    fun toJsonObject(map: Map<*, *>): JSONObject {
        val obj = JSONObject()
        for ((k, v) in map) {
            if (k != null) {
                obj.put(k.toString(), convertToJson(v))
            }
        }
        return obj
    }

    fun toJsonArray(list: Iterable<*>): JSONArray {
        val arr = JSONArray()
        for (item in list) {
            arr.put(convertToJson(item))
        }
        return arr
    }

    private fun convertToJson(value: Any?): Any? = when (value) {
        null -> JSONObject.NULL
        is JSONObject, is JSONArray, is Boolean, is Int, is Long, is Double, is String -> value
        is Number -> value.toDouble()
        is Map<*, *> -> toJsonObject(value)
        is Iterable<*> -> toJsonArray(value)
        is Array<*> -> toJsonArray(value.asList())
        else -> value.toString()
    }
}

/** Pure JVM-testable collection candidate & parameter helpers. */
object CollectionFilterHelper {
    fun normalizeList(items: Iterable<*>): List<String> =
        items.filterNotNull().map { it.toString().trim() }.filter { it.isNotEmpty() }.distinct().sorted()

    fun resolveBlacklistCandidates(
        mode: String,
        explicitCandidates: Iterable<*>?,
        existingCandidates: List<String>,
        discoverCandidates: () -> List<String>
    ): List<String>? {
        if (explicitCandidates != null) return normalizeList(explicitCandidates)
        if (mode == "blacklist") {
            return (existingCandidates + discoverCandidates())
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .distinct()
                .sorted()
        }
        return null
    }

    fun resolveForceRefresh(args: Map<String, Any?>): Boolean =
        (args["force"] as? Boolean) ?: (args["force_refresh"] as? Boolean) ?: true
}

/**
 * Native Android collector & account bridge exposed to Flutter (via MainActivity MethodChannel/EventChannel)
 * without coupling :collector to io.flutter.* classes.
 */
class CollectorBridge(context: Context) {
    private val appContext: Context = context.applicationContext
    private val prefs: SharedPreferences = appContext.getSharedPreferences("som", Context.MODE_PRIVATE)
    private val uiPrefs: SharedPreferences = appContext.getSharedPreferences("som_ui", Context.MODE_PRIVATE)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scheduler: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor()

    @Volatile
    private var listener: ((Map<String, Any?>) -> Unit)? = null
    private var pauseTimer: ScheduledFuture<*>? = null
    private var previewPoller: ScheduledFuture<*>? = null

    @Volatile
    private var pausedUntilMs: Long = 0L

    @Volatile
    private var lastPreviewAt: Long = -1L

    private val prefListener = SharedPreferences.OnSharedPreferenceChangeListener { _, _ ->
        emitStateChanged()
    }
    private val uiPrefListener = SharedPreferences.OnSharedPreferenceChangeListener { _, _ ->
        emitStateChanged()
    }

    private fun str(key: String, default: String = ""): String = prefs.getString(key, default).orEmpty()

    private fun csv(key: String): List<String> =
        str(key).split(',').map { it.trim() }.filter { it.isNotBlank() }

    private fun isConnected(): Boolean =
        str("url").startsWith("https://") && str("token").length >= 24 && str("account").isNotBlank() && !prefs.getBoolean("connection_invalid", false)

    fun setListener(callback: ((Map<String, Any?>) -> Unit)?) {
        val previous = listener
        listener = callback
        if (callback != null && previous == null) {
            prefs.registerOnSharedPreferenceChangeListener(prefListener)
            uiPrefs.registerOnSharedPreferenceChangeListener(uiPrefListener)
            previewPoller = scheduler.scheduleWithFixedDelay({
                val current = Collector.getUiPreview()
                if (current.at != lastPreviewAt) {
                    lastPreviewAt = current.at
                    emitStateChanged()
                }
            }, 2, 2, TimeUnit.SECONDS)
        } else if (callback == null && previous != null) {
            prefs.unregisterOnSharedPreferenceChangeListener(prefListener)
            uiPrefs.unregisterOnSharedPreferenceChangeListener(uiPrefListener)
            previewPoller?.cancel(false)
            previewPoller = null
        }
    }

    private fun emitStateChanged() {
        val cb = listener ?: return
        val snapshot = getState()
        mainHandler.post { cb(snapshot) }
    }

    fun getPermissions(): Map<String, Boolean> {
        val usageGranted = try {
            appContext.getSystemService(AppOpsManager::class.java)
                .checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), appContext.packageName) == AppOpsManager.MODE_ALLOWED
        } catch (_: Exception) {
            false
        }
        val musicGranted = try {
            val component = ComponentName(appContext, MediaAccess::class.java)
            if (Build.VERSION.SDK_INT >= 27) {
                appContext.getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component)
            } else {
                Settings.Secure.getString(appContext.contentResolver, "enabled_notification_listeners")
                    .orEmpty()
                    .split(':')
                    .any { ComponentName.unflattenFromString(it) == component }
            }
        } catch (_: Exception) {
            false
        }
        val notificationsGranted = Build.VERSION.SDK_INT < 33 ||
            appContext.checkSelfPermission("android.permission.POST_NOTIFICATIONS") == PackageManager.PERMISSION_GRANTED
        val batteryExempt = try {
            appContext.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(appContext.packageName)
        } catch (_: Exception) {
            false
        }
        return mapOf(
            "usage_access" to usageGranted,
            "notification_access" to musicGranted,
            "post_notifications" to notificationsGranted,
            "music_directory_access" to MusicLibrary.hasReadPermission(appContext),
            "battery_optimization_exempt" to batteryExempt
        )
    }

    fun openPermissionSettings(kind: String): Boolean {
        val intent = when (kind) {
            "usage_access" -> Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, Uri.parse("package:${appContext.packageName}"))
            "notification_access" -> Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            "app_notifications" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, appContext.packageName)
            "battery_optimization" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${appContext.packageName}"))
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            appContext.startActivity(intent)
            true
        } catch (_: Exception) {
            try {
                val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${appContext.packageName}"))
                fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                appContext.startActivity(fallback)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun lyricLabel(): String {
        val tree = str("tree")
        if (tree.isNotEmpty() && !MusicLibrary.hasReadPermission(appContext)) return "文件夹授权已失效，请重新选择"
        if (tree.isEmpty()) return "选择文件夹后自动匹配歌词"
        return when (str("lyricStatus")) {
            "synced" -> "已匹配同步歌词"
            "plain" -> "这首歌的歌词没有时间轴"
            "ambiguous" -> "存在重复歌曲，暂时无法确定歌词"
            "permission_required" -> "请重新选择音乐文件夹授权"
            "unmatched" -> "当前歌曲不在已选文件夹中"
            else -> "播放歌曲后显示匹配结果"
        }
    }

    fun getState(): Map<String, Any?> {
        val enabled = prefs.getBoolean("enabled", false)
        val connectionInvalid = prefs.getBoolean("connection_invalid", false)
        val raw = Collector.getUiPreview()
        val nowElapsed = SystemClock.elapsedRealtime()
        val fresh = enabled && !connectionInvalid && raw.json.isNotEmpty() && (nowElapsed - raw.at) in 0..45000
        val previewMap = if (fresh) {
            try {
                JsonCodec.toMap(JSONObject(raw.json))
            } catch (_: Exception) {
                null
            }
        } else {
            null
        }
        val session = NativeAccountStore.load(appContext)
        return mapOf(
            "enabled" to enabled,
            "connected" to isConnected(),
            "connection_invalid" to connectionInvalid,
            "status" to str("status", "连接账号并选择采集内容后即可开始"),
            "account" to str("account"),
            "endpoint" to str("url"),
            "device_id" to str("device_id"),
            "native_account" to (session?.name ?: ""),
            "native_endpoint" to (session?.server ?: ""),
            "has_account_session" to (session != null),
            "account_session_expires_at" to (session?.let { it.expiresAt / 1000L } ?: 0L),
            "paused_until" to (pausedUntilMs / 1000L),
            "library_status" to str("libraryStatus", "选择音乐所在文件夹，自动读取内嵌歌词；音乐文件不会上传。"),
            "lyric_status" to str("lyricStatus"),
            "lyric_label" to lyricLabel(),
            "tree" to str("tree"),
            "has_music_permission" to MusicLibrary.hasReadPermission(appContext),
            "usage_sync_status" to str("usage_sync_status", "默认仅保存在本机。开启统计同步并开始同步后，每 15 分钟择机更新。"),
            "permissions" to getPermissions(),
            "preview_fresh" to fresh,
            "preview_at" to raw.at,
            "preview" to previewMap,
            "collection" to getCollectionSnapshot(),
            "settings" to getSettings()
        )
    }

    private fun getCollectionSnapshot(): Map<String, Any?> = mapOf(
        "apps_mode" to str("apps_mode", "whitelist"),
        "apps" to csv("apps"),
        "apps_blocked" to csv("apps_blocked"),
        "apps_candidates" to csv("apps_candidates"),
        "app_details" to prefs.getBoolean("app_details", false),
        "players_mode" to str("players_mode", "whitelist"),
        "players" to csv("players"),
        "players_blocked" to csv("players_blocked"),
        "players_candidates" to csv("players_candidates"),
        "device_state" to prefs.getBoolean("device_state", false),
        "network" to prefs.getBoolean("network", false),
        "audio" to prefs.getBoolean("audio", false),
        "resources" to prefs.getBoolean("resources", false),
        "collector_health" to prefs.getBoolean("collector_health", false),
        "usage_history" to prefs.getBoolean("usage_history", false),
        "usage_local" to prefs.getBoolean("usage_local", false),
        "tree" to str("tree")
    )

    fun startSync(): Map<String, Any?> {
        check(isConnected()) { "请先在设置中连接账号" }
        cancelPauseTimer()
        prefs.edit().putBoolean("enabled", true).commit()
        appContext.startForegroundService(Intent(appContext, Collector::class.java))
        UsageJob.schedule(appContext)
        val state = getState()
        emitStateChanged()
        return state
    }

    fun pauseSync(): Map<String, Any?> {
        cancelPauseTimer()
        val wasEnabled = prefs.getBoolean("enabled", false)
        prefs.edit().putBoolean("enabled", false).commit()
        if (wasEnabled) {
            try {
                appContext.startForegroundService(Intent(appContext, Collector::class.java).setAction("stop"))
            } catch (_: Exception) {
                appContext.stopService(Intent(appContext, Collector::class.java))
            }
        } else {
            appContext.stopService(Intent(appContext, Collector::class.java))
        }
        val state = getState()
        emitStateChanged()
        return state
    }

    fun pauseTemporarily(minutes: Int = 15): Map<String, Any?> {
        val clamped = minutes.coerceIn(1, 1440)
        pauseSync()
        pausedUntilMs = System.currentTimeMillis() + clamped * 60_000L
        prefs.edit().putString("status", "已暂停同步，将在 $clamped 分钟后恢复").commit()
        pauseTimer = scheduler.schedule({
            pausedUntilMs = 0L
            try {
                if (isConnected()) startSync()
            } catch (_: Exception) {
            }
        }, clamped.toLong(), TimeUnit.MINUTES)
        val state = getState()
        emitStateChanged()
        return state
    }

    private fun cancelPauseTimer() {
        pausedUntilMs = 0L
        pauseTimer?.cancel(false)
        pauseTimer = null
    }

    private fun discoverCandidatePackages(kind: String): Set<String> {
        val pm = appContext.packageManager
        val packages = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
            .map { it.activityInfo.packageName }
            .toMutableSet()
        try {
            appContext.getSystemService(MediaSessionManager::class.java)
                .getActiveSessions(ComponentName(appContext, MediaAccess::class.java))
                .forEach { packages.add(it.packageName) }
        } catch (_: SecurityException) {
        }
        packages.addAll(csv(kind))
        packages.addAll(csv(kind + "_blocked"))
        packages.addAll(csv(kind + "_candidates"))
        packages.remove(appContext.packageName)
        return packages
    }

    fun setCollection(options: Map<String, Any?>): Map<String, Any?> {
        val editor = prefs.edit()
        val effectiveAppsMode = (options["apps_mode"] as? String) ?: str("apps_mode", "whitelist")
        (options["apps_mode"] as? String)?.let {
            require(it in setOf("off", "whitelist", "blacklist")) { "Invalid apps_mode" }
            editor.putString("apps_mode", it)
        }
        (options["apps"] as? Iterable<*>)?.let { items ->
            editor.putString("apps", CollectionFilterHelper.normalizeList(items).joinToString(","))
        }
        (options["apps_blocked"] as? Iterable<*>)?.let { items ->
            editor.putString("apps_blocked", CollectionFilterHelper.normalizeList(items).joinToString(","))
        }
        CollectionFilterHelper.resolveBlacklistCandidates(
            mode = effectiveAppsMode,
            explicitCandidates = options["apps_candidates"] as? Iterable<*>,
            existingCandidates = csv("apps_candidates"),
            discoverCandidates = { discoverCandidatePackages("apps").toList() }
        )?.let { resolved ->
            editor.putString("apps_candidates", resolved.joinToString(","))
        }

        val effectivePlayersMode = (options["players_mode"] as? String) ?: str("players_mode", "whitelist")
        (options["players_mode"] as? String)?.let {
            require(it in setOf("off", "whitelist", "blacklist")) { "Invalid players_mode" }
            editor.putString("players_mode", it)
        }
        (options["players"] as? Iterable<*>)?.let { items ->
            editor.putString("players", CollectionFilterHelper.normalizeList(items).joinToString(","))
        }
        (options["players_blocked"] as? Iterable<*>)?.let { items ->
            editor.putString("players_blocked", CollectionFilterHelper.normalizeList(items).joinToString(","))
        }
        CollectionFilterHelper.resolveBlacklistCandidates(
            mode = effectivePlayersMode,
            explicitCandidates = options["players_candidates"] as? Iterable<*>,
            existingCandidates = csv("players_candidates"),
            discoverCandidates = { discoverCandidatePackages("players").toList() }
        )?.let { resolved ->
            editor.putString("players_candidates", resolved.joinToString(","))
        }
        for (boolKey in listOf("app_details", "device_state", "network", "audio", "resources", "collector_health", "usage_history", "usage_local")) {
            (options[boolKey] as? Boolean)?.let { editor.putBoolean(boolKey, it) }
        }
        editor.commit()
        if (prefs.getBoolean("usage_history", false) || prefs.getBoolean("usage_local", false)) {
            UsageJob.schedule(appContext)
        }
        val state = getState()
        emitStateChanged()
        return state
    }

    suspend fun listApps(includeIcons: Boolean = true, kind: String = "apps"): List<Map<String, Any?>> = withContext(Dispatchers.IO) {
        val pm = appContext.packageManager
        val white = csv(kind).toSet()
        val black = csv(kind + "_blocked").toSet()
        val packages = discoverCandidatePackages(kind)
        prefs.edit().putString(kind + "_candidates", packages.sorted().joinToString(",")).commit()

        packages.map { pkg ->
            var label = pkg
            var iconBase64: String? = null
            try {
                val info = pm.getApplicationInfo(pkg, 0)
                label = pm.getApplicationLabel(info).toString()
                if (includeIcons) {
                    val drawable = pm.getApplicationIcon(info)
                    val bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
                    val canvas = Canvas(bitmap)
                    drawable.setBounds(0, 0, canvas.width, canvas.height)
                    drawable.draw(canvas)
                    val baos = ByteArrayOutputStream()
                    bitmap.compress(Bitmap.CompressFormat.PNG, 90, baos)
                    bitmap.recycle()
                    iconBase64 = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
                }
            } catch (_: Exception) {
            }
            mapOf(
                "id" to pkg,
                "package" to pkg,
                "label" to label,
                "selected" to (pkg in white),
                "blocked" to (pkg in black),
                "icon_base64" to iconBase64
            )
        }.sortedWith(compareBy<Map<String, Any?>> { item ->
            val pkg = item["package"] as String
            (pkg !in white && pkg !in black)
        }.thenBy { (it["label"] as String).lowercase() })
    }

    suspend fun getUsageHistory(forceRefresh: Boolean = true): Map<String, Any?> = withContext(Dispatchers.IO) {
        check(UsageHistory.granted(appContext)) { "需要使用情况访问权限" }
        prefs.edit().putBoolean("usage_local", true).apply()
        UsageJob.schedule(appContext)
        val result = UsageHistory.refresh(appContext, forceRefresh)
        UsageHistory.retry()
        UsageHistory.sync(appContext, !prefs.getBoolean("enabled", false))
        JsonCodec.toMap(result)
    }

    fun clearUsageHistory(): Map<String, Any?> {
        UsageHistory.clear(appContext)
        UsageJob.schedule(appContext)
        val state = getState()
        emitStateChanged()
        return state
    }

    fun handleMusicDirectoryPicked(uriString: String?): Map<String, Any?> {
        if (uriString.isNullOrBlank()) return getState()
        val uri = Uri.parse(uriString)
        appContext.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        prefs.edit().putString("tree", uri.toString()).commit()
        MusicLibrary.scan(appContext, uri)
        val state = getState()
        emitStateChanged()
        return state
    }

    fun refreshMusicLibrary(): Map<String, Any?> {
        val tree = str("tree")
        require(tree.isNotBlank()) { "尚未选择音乐目录" }
        MusicLibrary.scan(appContext, Uri.parse(tree))
        val state = getState()
        emitStateChanged()
        return state
    }

    fun clearMusicLibrary(): Map<String, Any?> {
        MusicLibrary.clear(appContext)
        val state = getState()
        emitStateChanged()
        return state
    }

    suspend fun accountInfo(endpoint: String? = null): Map<String, Any?> {
        val raw = endpoint?.takeIf { it.isNotBlank() } ?: str("url").ifBlank {
            NativeAccountStore.load(appContext)?.server ?: throw IllegalArgumentException("请输入 HTTPS 服务地址")
        }
        val base = NativeAccountApi.normalizeServer(raw)
        val result = NativeAccountApi.request(base, "/v1/accounts/info")
        require(result.optJSONArray("scopes") != null) { "此服务尚未支持原生账号管理，请维护者升级服务后再试" }
        return mapOf("endpoint" to base, "info" to JsonCodec.toMap(result))
    }

    suspend fun accountLogin(endpoint: String, name: String, password: String): Map<String, Any?> =
        accountAuth(endpoint, name, password, register = false)

    suspend fun accountRegister(endpoint: String, name: String, password: String): Map<String, Any?> =
        accountAuth(endpoint, name, password, register = true)

    private suspend fun accountAuth(endpoint: String, name: String, password: String, register: Boolean): Map<String, Any?> {
        val base = NativeAccountApi.normalizeServer(endpoint)
        val cleanName = name.trim()
        require(cleanName.matches(Regex("[A-Za-z0-9_-]{3,32}"))) { "账号名需为 3–32 位字母、数字、下划线或短横线" }
        require(password.length in 10..128) { "密码需为 10–128 个字符" }

        val info = NativeAccountApi.request(base, "/v1/accounts/info")
        if (register) require(info.optBoolean("registration")) { "此服务暂未开放注册" }

        val body = JSONObject().put("name", cleanName).put("password", password).put("client", "native")
        val mode = if (register) "register" else "login"
        val result = NativeAccountApi.request(base, "/v1/accounts/$mode", body)
        val token = result.getString("access_token")
        require(token.length >= 24)
        val current = NativeSession(base, result.getString("name"), token, System.currentTimeMillis() + result.getLong("expires_in") * 1000)
        val recoveryCode = result.optString("recovery")
        if (recoveryCode.isNotBlank()) {
            NativeAccountStore.saveRecovery(appContext, NativeRecovery(base, current.name, recoveryCode))
        }
        NativeAccountStore.save(appContext, current)
        if (!register) {
            try {
                enrollSession(current)
            } catch (_: Exception) {
            }
        }
        val me = NativeAccountApi.request(current.server, "/v1/accounts/me", session = current)
        val state = getState()
        emitStateChanged()
        return mapOf(
            "recovery" to recoveryCode,
            "info" to JsonCodec.toMap(info),
            "me" to JsonCodec.toMap(me),
            "state" to state
        )
    }

    suspend fun accountRecover(endpoint: String, name: String, password: String, recoveryCode: String): Map<String, Any?> {
        val base = NativeAccountApi.normalizeServer(endpoint)
        val cleanName = name.trim()
        require(cleanName.matches(Regex("[A-Za-z0-9_-]{3,32}"))) { "账号名需为 3–32 位字母、数字、下划线或短横线" }
        require(password.length in 10..128) { "密码需为 10–128 个字符" }
        val body = JSONObject().put("name", cleanName).put("password", password).put("client", "native").put("recovery", recoveryCode.trim())
        val result = NativeAccountApi.request(base, "/v1/accounts/recover", body)
        NativeAccountStore.clearSession(appContext)
        if (isConnected()) {
            prefs.edit().putBoolean("enabled", false).putBoolean("connection_invalid", true).commit()
            appContext.stopService(Intent(appContext, Collector::class.java))
        }
        val nextRecovery = NativeRecovery(base, cleanName.lowercase(), result.getString("recovery"))
        NativeAccountStore.saveRecovery(appContext, nextRecovery)
        val state = getState()
        emitStateChanged()
        return mapOf(
            "recovery" to nextRecovery.code,
            "state" to state
        )
    }

    suspend fun accountMe(): Map<String, Any?> {
        val session = NativeAccountStore.load(appContext) ?: throw AccountRequestException(401, "账号登录已过期，请重新登录；本机采集连接不受影响")
        val me = try {
            NativeAccountApi.request(session.server, "/v1/accounts/me", session = session)
        } catch (err: AccountRequestException) {
            if (err.status == 401) {
                NativeAccountStore.clearSession(appContext)
                emitStateChanged()
            }
            throw err
        }
        require(me.getString("name") == session.name) { "账号发生变化，请重新登录" }
        val info = NativeAccountApi.request(session.server, "/v1/accounts/info")
        return mapOf(
            "me" to JsonCodec.toMap(me),
            "info" to JsonCodec.toMap(info),
            "state" to getState()
        )
    }

    suspend fun accountEnroll(forceNewEnrollment: Boolean = false): Map<String, Any?> {
        val session = NativeAccountStore.load(appContext) ?: throw AccountRequestException(401, "账号登录已过期，请重新登录")
        if (forceNewEnrollment) {
            NativeAccountStore.clearEnrollment(appContext, session.server, session.name)
        }
        val result = enrollSession(session)
        val state = getState()
        emitStateChanged()
        return mapOf(
            "device" to result.optString("device"),
            "account" to result.optString("account"),
            "state" to state
        )
    }

    private suspend fun enrollSession(current: NativeSession): JSONObject {
        val oldServer = str("url")
        val oldName = str("account")
        val oldToken = str("token")
        require(oldToken.isEmpty() || (oldServer == current.server && oldName == current.name)) { "本机仍连接着其他服务或账号，请先断开本机" }
        val result = NativeAccountApi.request(
            current.server,
            "/v1/accounts/devices/enroll",
            JSONObject()
                .put("label", Build.MODEL.take(60))
                .put("platform", "android")
                .put("existing_token", if (prefs.getBoolean("connection_invalid", false)) "" else oldToken)
                .put("enrollment_id", NativeAccountStore.enrollmentId(appContext, current.server, current.name)),
            current
        )
        require(result.getString("account") == current.name && result.getString("token").length >= 24)
        val editor = prefs.edit()
            .putString("url", current.server)
            .putString("account", current.name)
            .putString("token", result.getString("token"))
            .putString("device_id", result.getString("device"))
            .remove("connection_invalid")
        if (oldToken.isEmpty()) editor.putBoolean("enabled", false)
        check(editor.commit())
        NativeAccountStore.clearEnrollment(appContext, current.server, current.name)
        return result
    }

    suspend fun accountLogout(): Map<String, Any?> {
        val session = NativeAccountStore.load(appContext)
        var revoked = false
        if (session != null) {
            try {
                NativeAccountApi.request(session.server, "/v1/accounts/logout", JSONObject(), session)
                revoked = true
            } catch (_: Exception) {
            }
        }
        NativeAccountStore.clearSession(appContext)
        val state = getState()
        emitStateChanged()
        return mapOf("ok" to true, "revoked" to revoked, "state" to state)
    }

    suspend fun accountDisconnect(): Map<String, Any?> {
        cancelPauseTimer()
        val oldUrl = str("url")
        val oldToken = str("token")
        val oldServer = str("url")
        val oldAccount = str("account")
        var serverRevoked = false
        if (oldUrl.startsWith("https://") && oldToken.isNotEmpty()) {
            try {
                NativeAccountApi.request(oldUrl, "/v1/device/disconnect", JSONObject(), deviceToken = oldToken)
                serverRevoked = true
            } catch (_: Exception) {
            }
        }
        if (oldServer.isNotEmpty() && oldAccount.isNotEmpty()) {
            NativeAccountStore.clearEnrollment(appContext, oldServer, oldAccount)
        }
        prefs.edit().putBoolean("enabled", false).commit()
        appContext.stopService(Intent(appContext, Collector::class.java))
        UsageHistory.clear(appContext)
        appContext.getSystemService(android.app.job.JobScheduler::class.java).cancel(1401)
        MusicLibrary.clear(appContext)
        prefs.edit().clear().commit()
        val state = getState()
        emitStateChanged()
        return mapOf("ok" to true, "server_revoked" to serverRevoked, "state" to state)
    }

    suspend fun accountRequest(endpoint: String?, path: String, body: Map<String, Any?>?, authenticated: Boolean): Map<String, Any?> {
        val session = if (authenticated) {
            NativeAccountStore.load(appContext) ?: throw AccountRequestException(401, "账号登录已过期，请重新登录")
        } else {
            null
        }
        val target = endpoint?.takeIf { it.isNotBlank() }
            ?: session?.server
            ?: str("url").takeIf { it.isNotBlank() }
            ?: throw IllegalArgumentException("请输入 HTTPS 服务地址")
        val jsonBody = body?.let { JsonCodec.toJsonObject(it) }
        val result = try {
            NativeAccountApi.request(target, path, jsonBody, session)
        } catch (err: AccountRequestException) {
            if (err.status == 401 && session != null) {
                NativeAccountStore.clearSession(appContext)
                emitStateChanged()
            }
            throw err
        }
        return JsonCodec.toMap(result)
    }

    fun getRecovery(): Map<String, Any?>? = NativeAccountStore.recovery(appContext)?.let {
        mapOf("server" to it.server, "name" to it.name, "code" to it.code)
    }

    fun clearRecovery() {
        NativeAccountStore.clearRecovery(appContext)
    }

    fun getSettings(): Map<String, Any?> {
        val session = NativeAccountStore.load(appContext)
        val additionalRaw = uiPrefs.getString("additional_settings", "{}").orEmpty()
        val additional = try {
            JsonCodec.toMap(JSONObject(additionalRaw.ifBlank { "{}" }))
        } catch (_: Exception) {
            emptyMap<String, Any?>()
        }
        return mapOf(
            "endpoint" to str("url"),
            "connected" to isConnected(),
            "connection_invalid" to prefs.getBoolean("connection_invalid", false),
            "account" to str("account"),
            "device_id" to str("device_id"),
            "native_endpoint" to (session?.server ?: ""),
            "native_account" to (session?.name ?: ""),
            "has_account_session" to (session != null),
            "account_session_expires_at" to (session?.let { it.expiresAt / 1000L } ?: 0L),
            "enabled" to prefs.getBoolean("enabled", false),
            "collection" to getCollectionSnapshot(),
            "additional_settings" to additional
        )
    }

    fun saveSettings(args: Map<String, Any?>): Map<String, Any?> {
        val editor = prefs.edit()
        (args["endpoint"] as? String)?.let { raw ->
            val trimmed = raw.trim()
            editor.putString("url", if (trimmed.isEmpty()) "" else NativeAccountApi.normalizeServer(trimmed))
        }
        editor.commit()

        (args["additional_settings"] as? Map<*, *>)?.let { incoming ->
            val currentRaw = uiPrefs.getString("additional_settings", "{}").orEmpty()
            val merged = try {
                JSONObject(currentRaw.ifBlank { "{}" })
            } catch (_: Exception) {
                JSONObject()
            }
            for ((k, v) in incoming) {
                if (k == null) continue
                if (v == null) merged.remove(k.toString())
                else merged.put(k.toString(), JsonCodec.toJsonObject(mapOf("v" to v)).opt("v"))
            }
            uiPrefs.edit().putString("additional_settings", merged.toString()).commit()
        }
        emitStateChanged()
        return getSettings()
    }

    fun getUpdateAuth(): Map<String, Any?> {
        val session = NativeAccountStore.load(appContext)
        val endpoint = str("url").ifBlank { session?.server.orEmpty() }
        val token = when {
            session != null && session.token.length >= 24 && (endpoint.isEmpty() || session.server == endpoint) -> session.token
            !prefs.getBoolean("connection_invalid", false) && str("token").length >= 24 -> str("token")
            else -> ""
        }
        val cacheDir = File(appContext.cacheDir, "updates").apply { mkdirs() }
        return mapOf(
            "endpoint" to endpoint,
            "token" to token,
            "platform" to "android",
            "arch" to (Build.SUPPORTED_ABIS.firstOrNull() ?: ""),
            "abis" to Build.SUPPORTED_ABIS.toList(),
            "cache_dir" to cacheDir.absolutePath
        )
    }

    suspend fun dispatch(method: String, arguments: Map<String, Any?>? = null): Any? {
        val args = arguments ?: emptyMap()
        return when (method) {
            "engine.init", "engine.get_state" -> getState()
            "engine.set_collection" -> setCollection(args)
            "engine.start_sync" -> startSync()
            "engine.pause_sync" -> pauseSync()
            "engine.pause_temporarily" -> pauseTemporarily((args["minutes"] as? Number)?.toInt() ?: 15)
            "engine.refresh_apps" -> mapOf("apps" to listApps((args["include_icons"] as? Boolean) ?: true, "apps"))
            "engine.refresh_players" -> mapOf("players" to listApps((args["include_icons"] as? Boolean) ?: true, "players"))
            "engine.refresh_lyrics", "music.refresh" -> refreshMusicLibrary()
            "permissions.get" -> getPermissions()
            "permissions.open" -> mapOf("opened" to openPermissionSettings(args["kind"] as? String ?: "app_details"))
            "usage.get_history" -> getUsageHistory(CollectionFilterHelper.resolveForceRefresh(args))
            "usage.clear_history" -> clearUsageHistory()
            "music.set_directory" -> handleMusicDirectoryPicked(args["uri"] as? String)
            "music.clear" -> clearMusicLibrary()
            "account.info" -> accountInfo(args["endpoint"] as? String)
            "account.login" -> accountLogin(
                args["endpoint"] as? String ?: str("url"),
                args["name"] as? String ?: "",
                args["password"] as? String ?: ""
            )
            "account.register" -> accountRegister(
                args["endpoint"] as? String ?: str("url"),
                args["name"] as? String ?: "",
                args["password"] as? String ?: ""
            )
            "account.recover" -> accountRecover(
                args["endpoint"] as? String ?: str("url"),
                args["name"] as? String ?: "",
                args["password"] as? String ?: "",
                args["recovery"] as? String ?: ""
            )
            "account.logout" -> accountLogout()
            "account.me" -> accountMe()
            "account.enroll" -> accountEnroll((args["force_new"] as? Boolean) ?: false)
            "account.disconnect" -> accountDisconnect()
            "account.request" -> accountRequest(
                args["endpoint"] as? String,
                args["path"] as? String ?: throw IllegalArgumentException("Missing path"),
                @Suppress("UNCHECKED_CAST") (args["body"] as? Map<String, Any?>),
                (args["authenticated"] as? Boolean) ?: true
            )
            "account.get_recovery" -> getRecovery()
            "account.clear_recovery" -> {
                clearRecovery()
                mapOf("ok" to true)
            }
            "settings.get" -> getSettings()
            "settings.save" -> saveSettings(args)
            "updates.auth" -> getUpdateAuth()
            else -> throw IllegalArgumentException("Unknown method: $method")
        }
    }

    fun dispose() {
        setListener(null)
        cancelPauseTimer()
        scheduler.shutdownNow()
    }
}
