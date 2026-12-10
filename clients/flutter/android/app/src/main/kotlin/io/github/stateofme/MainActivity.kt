package io.github.stateofme

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "io.github.stateofme/collector"
        private const val EVENT_CHANNEL = "io.github.stateofme/collector_events"
        private const val REQUEST_DOCUMENT_TREE = 1402
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var bridge: CollectorBridge
    private var eventSink: EventChannel.EventSink? = null
    private var pendingDirectoryResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        bridge = CollectorBridge(this)
        val prefs = getSharedPreferences("som", MODE_PRIVATE)
        if (prefs.getString("account", "").isNullOrBlank()) {
            prefs.edit().remove("token").putBoolean("enabled", false).apply()
        }
        val url = prefs.getString("url", "").orEmpty()
        val token = prefs.getString("token", "").orEmpty()
        val account = prefs.getString("account", "").orEmpty()
        if (prefs.getBoolean("enabled", false) && url.startsWith("https://") && token.length >= 24 && account.isNotBlank()) {
            startForegroundService(Intent(this, Collector::class.java))
        }
        UsageJob.schedule(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!::bridge.isInitialized) {
            bridge = CollectorBridge(this)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<String, Any?>
            if (call.method == "music.set_directory" && (args?.get("uri") as? String).isNullOrBlank()) {
                if (pendingDirectoryResult != null) {
                    result.error("picker_busy", "目录选择器已打开", null)
                    return@setMethodCallHandler
                }
                pendingDirectoryResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }
                @Suppress("DEPRECATION")
                startActivityForResult(intent, REQUEST_DOCUMENT_TREE)
                return@setMethodCallHandler
            }

            if (call.method == "updates.install_apk") {
                try {
                    val path = (args?.get("path") as? String)?.trim().orEmpty()
                    val updatesRoot = File(cacheDir, "updates").canonicalFile
                    val apkFile = File(path).canonicalFile
                    if (!apkFile.isFile || !apkFile.name.endsWith(".apk", ignoreCase = true) || apkFile.parentFile != updatesRoot) {
                        result.error("invalid_apk", "无效的安装包路径", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        val permIntent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(permIntent)
                        result.success(mapOf("launched" to false, "needs_permission" to true))
                        return@setMethodCallHandler
                    }
                    val contentUri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apkFile)
                    val installIntent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(contentUri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(installIntent)
                    result.success(mapOf("launched" to true, "needs_permission" to false))
                } catch (err: Exception) {
                    result.error("install_apk_failed", err.message ?: "无法唤起系统安装器", null)
                }
                return@setMethodCallHandler
            }

            scope.launch {
                try {
                    val response = bridge.dispatch(call.method, args)
                    result.success(response)
                } catch (err: AccountRequestException) {
                    result.error("http_${err.status}", err.message, mapOf("status" to err.status))
                } catch (err: IllegalArgumentException) {
                    result.error("invalid_argument", err.message, null)
                } catch (err: IllegalStateException) {
                    result.error("invalid_state", err.message, null)
                } catch (err: Exception) {
                    result.error("bridge_error", err.message ?: "操作未完成", null)
                }
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    bridge.setListener { event ->
                        eventSink?.success(event)
                    }
                    events?.success(bridge.getState())
                }

                override fun onCancel(arguments: Any?) {
                    bridge.setListener(null)
                    eventSink = null
                }
            }
        )
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_DOCUMENT_TREE) {
            val pending = pendingDirectoryResult
            pendingDirectoryResult = null
            if (pending == null) return
            try {
                val uri = if (resultCode == Activity.RESULT_OK) data?.data?.toString() else null
                pending.success(bridge.handleMusicDirectoryPicked(uri))
            } catch (err: Exception) {
                pending.error("music_picker_failed", err.message ?: "无法读取所选文件夹，请重新选择", null)
            }
        }
    }

    override fun onDestroy() {
        pendingDirectoryResult = null
        if (::bridge.isInitialized) {
            bridge.dispose()
        }
        scope.cancel()
        super.onDestroy()
    }
}
