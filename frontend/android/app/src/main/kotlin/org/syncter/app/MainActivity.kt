package org.syncter.app

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager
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
    private val secretLabel = "org.syncter.secret"
    private val clipboardHandler = Handler(Looper.getMainLooper())
    private var secretEndsAt = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PasskeyChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(statusMap())
                    "request" -> requestStorageAccess(result)
                    "openAppSettings" -> result.success(openAppSettings())
                    "openNotificationSettings" -> result.success(openNotificationSettings())
                    "pausedWhenUnused" -> result.success(
                        // Android 11 takes only the permissions of an unused app.
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                            !packageManager.isAutoRevokeWhitelisted,
                    )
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.syncter/keep_running")
            .setMethodCallHandler { call, result ->
                if (call.method == "set") {
                    result.success(
                        KeepRunningService.set(this, call.argument("work"), call.argument("percent")),
                    )
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.syncter/app_lock")
            .setMethodCallHandler { call, result ->
                if (call.method == "hidePreview") {
                    hidePreview(call.arguments == true)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.syncter/clipboard")
            .setMethodCallHandler { call, result ->
                val text = call.argument<String>("text")
                val milliseconds = call.argument<Int>("milliseconds")
                if (call.method != "copySecret" || text == null || milliseconds == null) {
                    result.notImplemented()
                } else {
                    copySecret(text, milliseconds.toLong())
                    result.success(null)
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // The jobs end with the engine.
        KeepRunningService.set(this, null, null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /// Before Android 12, Back closes the app, and its jobs with it.
    override fun finishAfterTransition() {
        if (!KeepRunningService.hasWork || !moveTaskToBack(false)) super.finishAfterTransition()
    }

    /// Before Android 13 this also refuses the person's own screenshots.
    private fun hidePreview(hide: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!hide)
        } else if (hide) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    private val clipboard: ClipboardManager
        get() = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager

    /// Copies a recovery key or code. Android hides it in its preview, and it goes
    /// after the given time.
    private fun copySecret(text: String, milliseconds: Long) {
        val clip = ClipData.newPlainText(secretLabel, text)
        clip.description.extras = PersistableBundle().apply {
            // ClipDescription.EXTRA_IS_SENSITIVE, which older systems ignore.
            putBoolean("android.content.extra.IS_SENSITIVE", true)
        }
        clipboard.setPrimaryClip(clip)
        secretEndsAt = SystemClock.elapsedRealtime() + milliseconds
        clipboardHandler.removeCallbacksAndMessages(null)
        clipboardHandler.postDelayed({ clearSecret() }, milliseconds)
    }

    /// Android tells only the app in front what is on the clipboard. While another
    /// app is, the secret goes when the person comes back.
    private fun clearSecret() {
        if (secretEndsAt == 0L || SystemClock.elapsedRealtime() < secretEndsAt) return
        val description = clipboard.primaryClipDescription ?: return
        secretEndsAt = 0L
        if (description.label != secretLabel) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            clipboard.clearPrimaryClip()
        } else {
            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) clearSecret()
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
            granted = fileAccessAllowed(this)
            state = if (granted) "granted" else "denied"
        } else {
            granted = fileAccessAllowed(this)
            state = when {
                granted -> "granted"
                wasAsked() && !shouldShowRequestPermissionRationale(Manifest.permission.READ_EXTERNAL_STORAGE) ->
                    "permanentlyDenied"
                else -> "denied"
            }
        }
        return mapOf(
            "state" to state,
            "allFiles" to allFiles,
            "apiLevel" to Build.VERSION.SDK_INT,
        )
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
        if (fileAccessAllowed(this)) {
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
        publishFileAccess(this)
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
