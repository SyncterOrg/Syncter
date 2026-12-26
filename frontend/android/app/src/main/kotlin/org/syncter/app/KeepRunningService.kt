package org.syncter.app

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/// Lets a backup, a restore or a transfer go on after the person leaves the app.
/// Without it Android freezes Syncter soon after. Its notification shows the job.
class KeepRunningService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification(this),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } catch (e: IllegalStateException) {
            // Android 15 allows six hours a day.
            Log.w(TAG, "not allowed: ${e.javaClass.simpleName}")
            work = null
        }
        running = this
        // The job may have ended before Android started this.
        if (work == null) {
            end()
            return START_NOT_STICKY
        }
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "syncter:keep-running")
                .apply { acquire(WAKE_LIMIT_MS) }
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) = end()

    /// The jobs live in the app's screen, which is gone after a swipe away.
    override fun onTaskRemoved(rootIntent: Intent?) = end()

    /// A job that starts from now on needs a new service: this one is going.
    private fun end() {
        if (running === this) running = null
        stopSelf()
    }

    override fun onDestroy() {
        if (running === this) running = null
        wakeLock?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "KeepRunning"
        private const val NOTIFICATION_ID = 1
        // The channel that LocalNotificationService makes for progress.
        private const val CHANNEL_ID = "backup_status"
        private const val WAKE_LIMIT_MS = 6L * 60 * 60 * 1000

        private var running: KeepRunningService? = null
        private var work: String? = null
        private var percent: Int? = null

        val hasWork get() = work != null

        /// Shows [title] while it runs; null ends it. Answers whether Syncter goes
        /// on in the background now.
        fun set(context: Context, title: String?, progress: Int?): Boolean {
            work = title
            percent = progress
            val service = running
            if (title == null) {
                // One that Android has not started yet stops itself: stopping it
                // from here would crash the app.
                service?.end()
                return false
            }
            if (service != null) {
                service.getSystemService(android.app.NotificationManager::class.java)
                    .notify(NOTIFICATION_ID, notification(service))
                return true
            }
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, KeepRunningService::class.java),
                )
                true
            } catch (e: IllegalStateException) {
                // Android 12 and newer let only an open app start it.
                Log.w(TAG, "not started: ${e.javaClass.simpleName}")
                false
            }
        }

        private fun notification(context: Context): Notification {
            NotificationManagerCompat.from(context).createNotificationChannel(
                NotificationChannelCompat
                    .Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_LOW)
                    .setName("Backup Status")
                    .build(),
            )
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_syncter)
                .setContentTitle(work ?: "Syncter")
                .setContentText("This goes on while you use other apps.")
                .setProgress(100, percent ?: 0, percent == null)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(
                    open?.let {
                        PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE)
                    },
                )
                .build()
        }
    }
}
