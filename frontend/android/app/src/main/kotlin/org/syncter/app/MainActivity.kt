package org.syncter.app

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FragmentActivity lets the local app lock show the biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    private val channelName = "org.syncter/storage_access"
    private val deviceNameChannelName = "org.syncter/device_name"
    private val permissionRequestCode = 4107
    private val preferencesName = "syncter_storage_access"
    private val askedKey = "permission_asked"
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingSettingsResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(statusMap())
                    "request" -> requestStorageAccess(result)
                    "openAppSettings" -> result.success(openAppSettings())
                    "openNotificationSettings" -> result.success(openNotificationSettings())
                    "isProtectedFolder" -> {
                        val path = call.argument<String>("path")
                        result.success(protectedFolderName(path))
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceNameChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceName" -> result.success(deviceDisplayName())
                    else -> result.notImplemented()
                }
            }
    }

    private fun deviceDisplayName(): String? {
        val configured = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
        } else {
            null
        }
        val name = configured?.trim()?.takeIf { it.isNotEmpty() }
            ?: Build.MODEL?.trim()?.takeIf { it.isNotEmpty() }
        return name
    }

    private fun statusMap(): Map<String, Any> {
        val granted: Boolean
        val state: String
        val allFiles = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
        if (allFiles) {
            granted = Environment.isExternalStorageManager()
            state = if (granted) "granted" else "denied"
        } else {
            granted = legacyGranted()
            state = when {
                granted -> "granted"
                wasAsked() && !shouldShowRequestPermissionRationale(Manifest.permission.READ_EXTERNAL_STORAGE) ->
                    "permanentlyDenied"
                else -> "denied"
            }
        }
        return mapOf(
            "state" to state,
            "granted" to granted,
            "allFiles" to allFiles,
            "apiLevel" to Build.VERSION.SDK_INT,
        )
    }

    private fun legacyGranted(): Boolean {
        val read = checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return read
        val write = checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
        return read && write
    }

    private fun legacyPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        } else {
            arrayOf(
                Manifest.permission.READ_EXTERNAL_STORAGE,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            )
        }
    }

    private fun wasAsked(): Boolean =
        getSharedPreferences(preferencesName, Context.MODE_PRIVATE).getBoolean(askedKey, false)

    private fun markAsked() {
        getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(askedKey, true)
            .apply()
    }

    private fun requestStorageAccess(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            if (Environment.isExternalStorageManager()) {
                result.success(statusMap())
                return
            }
            if (pendingSettingsResult != null) {
                result.error("busy", "A settings request is already in progress", null)
                return
            }
            pendingSettingsResult = result
            val packageUri = Uri.parse("package:$packageName")
            val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, packageUri)
            val launched = tryStart(intent) || tryStart(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            if (!launched) {
                pendingSettingsResult = null
                result.error("no_settings", "All files access settings are unavailable", null)
                return
            }
            // The caller gets the refreshed state when the user returns here.
            return
        }
        if (legacyGranted()) {
            result.success(statusMap())
            return
        }
        if (pendingPermissionResult != null) {
            result.error("busy", "A permission request is already in progress", null)
            return
        }
        markAsked()
        pendingPermissionResult = result
        requestPermissions(legacyPermissions(), permissionRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != permissionRequestCode) return
        val result = pendingPermissionResult ?: return
        pendingPermissionResult = null
        result.success(statusMap())
    }

    override fun onResume() {
        super.onResume()
        val result = pendingSettingsResult ?: return
        pendingSettingsResult = null
        result.success(statusMap())
    }

    override fun onDestroy() {
        pendingPermissionResult?.error("activity_closed", "Activity closed during request", null)
        pendingPermissionResult = null
        pendingSettingsResult?.error("activity_closed", "Activity closed during request", null)
        pendingSettingsResult = null
        super.onDestroy()
    }

    private fun openAppSettings(): Boolean {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:$packageName"),
        )
        return tryStart(intent) || tryStart(Intent(Settings.ACTION_SETTINGS))
    }

    private fun openNotificationSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            if (tryStart(intent)) return true
        }
        return openAppSettings()
    }

    private fun tryStart(intent: Intent): Boolean {
        return try {
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    private fun protectedFolderName(path: String?): String? {
        if (path.isNullOrBlank()) return null
        val parts = path.split('/', '\\').filter { it.isNotEmpty() }
        for (index in 0 until parts.size - 1) {
            if (!parts[index].equals("android", ignoreCase = true)) continue
            val next = parts[index + 1]
            if (next.equals("data", ignoreCase = true)) return "Android/data"
            if (next.equals("obb", ignoreCase = true)) return "Android/obb"
        }
        return null
    }
}
