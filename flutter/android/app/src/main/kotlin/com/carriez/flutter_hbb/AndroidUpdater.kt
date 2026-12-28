package com.carriez.flutter_hbb

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.system.Os
import androidx.core.content.FileProvider
import com.github.luben.zstd.ZstdDecompressCtx
import com.github.luben.zstd.ZstdDictDecompress
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.net.URL
import java.nio.channels.FileChannel.MapMode
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.HttpsURLConnection
import kotlin.concurrent.thread

private const val INSTALL_PERMISSION = 7191
private const val MAX_BYTES = 160L * 1024 * 1024

private fun File.sha256(): String {
    val hash = MessageDigest.getInstance("SHA-256")
    inputStream().buffered().use { stream ->
        val buffer = ByteArray(65536)
        while (true) {
            val n = stream.read(buffer)
            if (n < 0) break
            hash.update(buffer, 0, n)
        }
    }
    return hash.digest().joinToString("") { "%02x".format(it) }
}

// Map the APKs and reference the dictionary in place to avoid two APK-sized
// allocations on the managed heap. The verified output size bounds decoding.
internal fun restoreApk(base: File, patch: File, output: File, size: Long) {
    require(size in 1..MAX_BYTES && base.length() in 1..MAX_BYTES)
    fun map(file: File) = file.inputStream().use {
        it.channel.map(MapMode.READ_ONLY, 0, file.length())
    }
    val bytes = map(patch)
    RandomAccessFile(output, "rw").use { file ->
        file.setLength(size)
        // Reserve disk blocks before JNI writes through the mapping. An out-of-space
        // fault on a sparse mapping would terminate the app instead of throwing.
        Os.posix_fallocate(file.fd, 0, size)
        val out = file.channel.map(MapMode.READ_WRITE, 0, size)
        ZstdDictDecompress(map(base), true).use { dict ->
            ZstdDecompressCtx().use { ctx ->
                ctx.loadDict(dict)
                check(ctx.decompress(out, bytes).toLong() == size)
            }
        }
        out.force()
    }
}

class AndroidUpdater(private val activity: Activity) {
    private val directory = File(activity.cacheDir, "updates")
    private val apk = File(directory, "newdesk.apk")
    private lateinit var channel: MethodChannel
    private var permissionResult: MethodChannel.Result? = null

    companion object {
        private val busy = AtomicBoolean()
    }

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "newdesk/update")
        channel.setMethodCallHandler { call, result ->
            if (call.method != "update") {
                result.notImplemented()
            } else if (!busy.compareAndSet(false, true)) {
                result.error("busy", "更新正在进行中", null)
            } else {
                thread(name = "NewDesk-update") {
                    try {
                        prepare(JSONObject(call.arguments as String))
                        activity.runOnUiThread { install(result, true) }
                    } catch (e: Exception) {
                        activity.runOnUiThread {
                            busy.set(false)
                            result.error("download", "下载或校验失败，请检查网络和存储空间后重试", null)
                        }
                    }
                }
            }
        }
    }

    private fun progress(text: String) {
        activity.runOnUiThread { channel.invokeMethod("status", text) }
    }

    private fun download(info: JSONObject, file: File, label: String) {
        val url = URL(info.getString("url"))
        require(url.protocol == "https" && url.host == "desk.niuwancheng.cn" &&
            url.port in listOf(-1, 443) && url.path.startsWith("/dl/"))
        val size = info.getLong("size")
        require(size in 1..MAX_BYTES)
        val connection = url.openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 15000
            connection.readTimeout = 30000
            connection.setRequestProperty("Accept-Encoding", "identity")
            progress(label)
            check(connection.responseCode == 200)
            connection.inputStream.use { input ->
                file.outputStream().buffered().use { output ->
                    val buffer = ByteArray(65536)
                    var total = 0L
                    var last = -1L
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        total += n
                        check(total <= size)
                        output.write(buffer, 0, n)
                        val percent = total * 100 / size
                        if (percent != last) progress("$label $percent%")
                        last = percent
                    }
                    check(total == size)
                }
            }
            check(file.sha256() == info.getString("sha256"))
        } finally {
            connection.disconnect()
        }
    }

    @Suppress("DEPRECATION")
    private fun prepare(info: JSONObject) {
        val pm = activity.packageManager
        val current = pm.getPackageInfo(activity.packageName, PackageManager.GET_SIGNATURES)
        val build = info.getInt("build")
        require(build in 1..999 && current.versionCode < 2000 + build)
        val size = info.getLong("size")
        require(size in 1..MAX_BYTES)
        directory.mkdirs()
        val hash = info.getString("sha256")
        fun verify(file: File): Boolean {
            if (file.length() != size || file.sha256() != hash) return false
            val candidate = pm.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNATURES)
                ?: return false
            val signer = current.signatures?.singleOrNull() ?: return false
            return candidate.packageName == current.packageName &&
                candidate.versionCode == 2000 + build && candidate.signatures?.singleOrNull() == signer
        }
        if (verify(apk)) return
        apk.delete()
        val temp = File(directory, "pending.apk")
        val diff = File(directory, "pending.zst")
        val patch = info.optJSONObject("patch")
        val base = File(activity.applicationInfo.sourceDir)
        try {
            temp.delete()
            diff.delete()
            var restored = false
            if (patch != null && patch.optLong("size") in 1 until size) {
                try {
                    progress("正在核对当前版本")
                    if (base.sha256() == patch.getString("base_sha256")) {
                        download(patch, diff, "正在下载补丁")
                        progress("正在合成并校验安装包")
                        restoreApk(base, diff, temp, size)
                        restored = verify(temp)
                    }
                } catch (_: Exception) {
                    // Retry with the signed full APK for a missing or invalid patch.
                } catch (_: LinkageError) {
                    // Native decoder unavailable on this device.
                }
            }
            if (!restored) {
                diff.delete()
                temp.delete()
                download(info, temp, "正在下载完整安装包")
                check(verify(temp))
            }
            check(temp.renameTo(apk))
        } finally {
            temp.delete()
            diff.delete()
        }
    }

    @Suppress("DEPRECATION")
    private fun install(result: MethodChannel.Result, ask: Boolean) {
        try {
            check(!activity.isDestroyed && !activity.isFinishing && apk.isFile)
            if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
                if (!ask) {
                    result.error("permission", "请允许 NewDesk 安装更新后重试", null)
                    return
                }
                progress("请允许 NewDesk 安装更新")
                activity.startActivityForResult(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + activity.packageName)), INSTALL_PERMISSION)
                permissionResult = result
                return
            }
            val uri = FileProvider.getUriForFile(activity, activity.packageName + ".updates", apk)
            activity.startActivity(Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
            result.success(null)
        } catch (_: Exception) {
            result.error("install", "无法打开系统安装器，请重试", null)
        } finally {
            if (permissionResult == null) busy.set(false)
        }
    }

    fun detach() {
        if (::channel.isInitialized) channel.setMethodCallHandler(null)
        if (permissionResult != null) {
            permissionResult = null
            busy.set(false)
        }
    }

    fun onResult(code: Int): Boolean {
        if (code != INSTALL_PERMISSION) return false
        val result = permissionResult ?: return true
        permissionResult = null
        install(result, false)
        return true
    }
}
