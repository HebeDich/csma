package com.customservice.custom_service_app

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

/**
 * 在线升级原生桥：APK 打开、签名指纹预检、未知来源安装权限检查、导出到系统 Download。
 *
 * 为什么安装前先用 PackageManager.getPackageArchiveInfo 读签名指纹：
 *   如果新旧 APK 签名证书不同，直接拉起系统安装器只会弹一句「与现有应用签名冲突」，
 *   用户看不懂只能卸载重装（丢登录态）。预检后 App 可以提前给出明确的中文提示与下一步指引。
 */
object AppUpdater {
    private val updateLock = Any()

    private fun sha256Hex(bytes: ByteArray): String {
        val md = MessageDigest.getInstance("SHA-256")
        return md.digest(bytes).joinToString("") { "%02X".format(it) }
    }

    @Suppress("DEPRECATION")
    private fun signerSha256OfPackageInfo(info: PackageInfo?): String {
        if (info == null) return ""
        val derList: List<ByteArray> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val history = info.signingInfo?.signingCertificateHistory
                ?: info.signingInfo?.apkContentsSigners
                ?: return ""
            history.map { sig -> sig.toByteArray() }
        } else {
            info.signatures?.map { sig -> sig.toByteArray() } ?: return ""
        }
        if (derList.isEmpty()) return ""
        // 统一取证书 DER 字节计算 SHA-256 指纹，排序拼接保证多签场景稳定
        return derList.map { sha256Hex(it) }.sorted().joinToString(",")
    }

    fun handleMethodCall(context: Context, method: String, args: Map<String, Any>?): Any? {
        return when (method) {
            "getInstalledInfo" -> {
                val pm = context.packageManager
                val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong()))
                } else {
                    @Suppress("DEPRECATION")
                    pm.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                }
                val vc = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else {
                    @Suppress("DEPRECATION") info.versionCode.toLong()
                }
                mapOf(
                    "package_name" to context.packageName,
                    "version_name" to (info.versionName ?: ""),
                    "version_code" to vc,
                    "cert_sha256" to signerSha256OfPackageInfo(info)
                )
            }
            "canRequestPackageInstalls" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.packageManager.canRequestPackageInstalls()
                } else {
                    true
                }
            }
            "openInstallPermissionSettings" -> openInstallPermissionSettings(context)
            "openUninstallDialog" -> openUninstallDialog(context)
            "inspectApk" -> {
                val path = args?.get("path") as? String ?: return mapOf("error" to "missing path")
                val f = File(path)
                if (!f.exists() || f.length() <= 0) {
                    return mapOf("error" to "APK 文件不存在或为空")
                }
                inspectApk(context, f)
            }
            "installApk" -> {
                val path = args?.get("path") as? String ?: return mapOf("error" to "missing path")
                val f = File(path)
                if (!f.exists()) return mapOf("error" to "安装包不存在，请重新下载")
                installApk(context, f)
            }
            "exportApkToDownloads" -> {
                val path = args?.get("path") as? String ?: return mapOf("error" to "missing path")
                val name = (args?.get("fileName") as? String)?.ifBlank { "custom-service-update.apk" } ?: "custom-service-update.apk"
                exportToDownloads(context, File(path), name)
            }
            else -> null
        }
    }

    @Suppress("DEPRECATION")
    fun inspectApk(context: Context, file: File): Map<String, Any> {
        val pm = context.packageManager
        val archive: PackageInfo? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageArchiveInfo(file.absolutePath, PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageArchiveInfo(file.absolutePath, PackageManager.GET_SIGNING_CERTIFICATES)
        } ?: return mapOf("error" to "文件不是有效的 Android 安装包（APK 解析失败）")

        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) archive.longVersionCode else archive.versionCode.toLong()
        val current = getInstalledInfoMap(context)
        val currentCode = (current["version_code"] as? Long) ?: 0L
        val currentCert = (current["cert_sha256"] as? String) ?: ""
        val apkCert = signerSha256OfPackageInfo(archive)
        val isSamePackage = archive.packageName == context.packageName
        val sameSignature = currentCert.isNotEmpty() && currentCert == apkCert

        return mapOf(
            "package_name" to (archive.packageName ?: ""),
            "version_name" to (archive.versionName ?: ""),
            "version_code" to versionCode,
            "is_same_package" to isSamePackage,
            "signature_matches" to sameSignature,
            "cert_sha256" to apkCert,
            "current_version_code" to currentCode,
            "is_upgrade" to (versionCode > currentCode),
            "size_bytes" to file.length()
        )
    }

    @Suppress("UNCHECKED_CAST")
    private fun getInstalledInfoMap(context: Context): Map<String, Any> {
        return (handleMethodCall(context, "getInstalledInfo", null) as? Map<String, Any>) ?: emptyMap()
    }

    private fun openUninstallDialog(context: Context): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_DELETE, Uri.parse("package:${context.packageName}"))
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openInstallPermissionSettings(context: Context): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}")
                )
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                true
            } else {
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun installApk(context: Context, file: File): Map<String, Any> {
        synchronized(updateLock) {
            return try {
                val uri: Uri = FileProvider.getUriForFile(
                    context,
                    "${context.packageName}.updatefileprovider",
                    file
                )
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(intent)
                mapOf("started" to true)
            } catch (e: Exception) {
                mapOf("started" to false, "error" to (e.message ?: "无法打开系统安装器"))
            }
        }
    }

    private fun exportToDownloads(context: Context, file: File, fileName: String): Map<String, Any> {
        if (!file.exists()) return mapOf("ok" to false, "error" to "文件不存在")
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = context.contentResolver
                val safeName = fileName.replace(Regex("[\\\\/:*?\"<>|]"), "_")
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                    put(MediaStore.Downloads.MIME_TYPE, "application/vnd.android.package-archive")
                    put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: return mapOf("ok" to false, "error" to "无法创建下载目录文件")
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(file).use { input -> input.copyTo(out) }
                } ?: return mapOf("ok" to false, "error" to "写入文件失败")
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                mapOf("ok" to true, "location" to "Download/$safeName")
            } else {
                val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                dir.mkdirs()
                val target = File(dir, fileName)
                file.copyTo(target, overwrite = true)
                mapOf("ok" to true, "location" to target.absolutePath)
            }
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "导出失败"))
        }
    }
}
