package org.syncter.app

import android.Manifest
import android.app.Application
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.system.Os

// The background worker has no activity, so it reads this variable instead of
// asking MainActivity's channel.
class SyncterApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        publishFileAccess(this)
    }
}

fun publishFileAccess(context: Context) =
    Os.setenv("SYNCTER_FILE_ACCESS", if (fileAccessAllowed(context)) "1" else "0", true)

fun fileAccessAllowed(context: Context): Boolean {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        return Environment.isExternalStorageManager()
    }
    val read = context.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
        PackageManager.PERMISSION_GRANTED
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return read
    val write = context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
        PackageManager.PERMISSION_GRANTED
    return read && write
}
