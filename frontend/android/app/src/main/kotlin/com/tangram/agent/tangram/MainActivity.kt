package com.tangram.agent.tangram
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "tangram/update"
        private const val MIME_APK = "application/vnd.android.package-archive"
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DeviceFileAccessPlugin(this).register(flutterEngine)
        SunRunNativePlugin(this).register(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "tga/model_download"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startKeepAlive" -> {
                    val intent = Intent(this, ModelDownloadKeepAliveService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }
                "stopKeepAlive" -> {
                    stopService(Intent(this, ModelDownloadKeepAliveService::class.java))
                    result.success(true)
                }
                "updateProgress" -> {
                    val jobId = call.argument<String>("job_id")
                    val name = call.argument<String>("model_name")
                    val percent = (call.argument<Number>("percent")?.toInt())
                        ?: -1
                    val downloaded = (call.argument<Number>("downloaded")?.toLong())
                        ?: 0L
                    val total = (call.argument<Number>("total")?.toLong()) ?: 0L
                    val done = (call.argument<Boolean>("done")) ?: false
                    ModelDownloadKeepAliveService.updateJobProgress(
                        jobId, name, percent, downloaded, total, done
                    )
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> installApk(call, result)
                else -> result.notImplemented()
            }
        }
    }
    private fun installApk(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("filePath")
        if (path.isNullOrBlank()) {
            result.success(mapOf("ok" to false, "error" to "filePath 参数缺失"))
            return
        }
        val file = File(path)
        if (!file.exists() || file.length() == 0L) {
            result.success(mapOf("ok" to false, "error" to "APK 文件不存在或为空：$path"))
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            return try {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                result.success(
                    mapOf("ok" to false, "pendingPermission" to true)
                )
            } catch (e: Exception) {
                result.success(
                    mapOf("ok" to false, "error" to "无法打开系统授权页：${e.message}")
                )
            }
        }
        try {
            val archive = packageManager.getPackageArchiveInfo(file.absolutePath, 0)
            if (archive == null) {
                result.success(mapOf("ok" to false, "error" to "APK 解析失败：文件可能损坏或被截断"))
                return
            }
            if (archive.packageName != packageName) {
                result.success(
                    mapOf(
                        "ok" to false,
                        "error" to "安装包包名不匹配：${archive.packageName} != $packageName"
                    )
                )
                return
            }
            val mime = call.argument<String>("fileType") ?: MIME_APK
            val uri = FileProvider.getUriForFile(
                this, "$packageName.update.fileprovider", file
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_ACTIVITY_NEW_TASK
                )
            }
            startActivity(intent)
            result.success(mapOf("ok" to true))
        } catch (e: Exception) {
            result.success(
                mapOf("ok" to false, "error" to "调起系统安装器失败：${e.message}")
            )
        }
    }
}
