package com.shelfstream.mobile

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import java.io.File
import java.io.FileInputStream

/** Hands a downloaded Shelf APK to Android's package installer (in-app updates). */
class ShelfUpdaterModule(private val context: ReactApplicationContext) : ReactContextBaseJavaModule(context) {

  override fun getName() = "ShelfUpdater"

  override fun getConstants(): Map<String, Any> {
    val info = context.packageManager.getPackageInfo(context.packageName, 0)
    return mapOf(
      "packageName" to context.packageName,
      "versionName" to (info.versionName ?: ""),
      "versionCode" to versionCodeOf(info).toDouble(),
    )
  }

  /** Whether the user has allowed Shelf to install apps ("Install unknown apps"). */
  @ReactMethod
  fun canInstallPackages(promise: Promise) {
    promise.resolve(Build.VERSION.SDK_INT < Build.VERSION_CODES.O || context.packageManager.canRequestPackageInstalls())
  }

  /** Opens the "Install unknown apps" page for Shelf. */
  @ReactMethod
  fun openInstallPermissionSettings(promise: Promise) {
    try {
      val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
      start(intent)
      promise.resolve(null)
    } catch (error: Exception) {
      promise.reject("E_SETTINGS", "Could not open the install permission page: ${error.message}", error)
    }
  }

  /** Reads the package name and version of an APK file without installing it. */
  @ReactMethod
  fun readApk(path: String, promise: Promise) {
    @Suppress("DEPRECATION")
    val info = context.packageManager.getPackageArchiveInfo(path, 0)
    if (info == null) {
      promise.reject("E_APK", "The downloaded file is not a valid Android app.")
      return
    }
    val result = Arguments.createMap()
    result.putString("packageName", info.packageName)
    result.putString("versionName", info.versionName ?: "")
    result.putDouble("versionCode", versionCodeOf(info).toDouble())
    promise.resolve(result)
  }

  /**
   * Shows Android's "Do you want to update this app?" prompt for the APK at path, through
   * a PackageInstaller session (the supported way to install from an app). Resolves once
   * the prompt is on screen; Android then installs the update and closes Shelf.
   */
  @ReactMethod
  fun installApk(path: String, promise: Promise) {
    try {
      val installer = context.packageManager.packageInstaller
      val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
      params.setAppPackageName(context.packageName)
      val sessionId = installer.createSession(params)
      installer.openSession(sessionId).use { session ->
        val file = File(path)
        FileInputStream(file).use { input ->
          session.openWrite("shelf.apk", 0, file.length()).use { output ->
            input.copyTo(output)
            session.fsync(output)
          }
        }
        val action = "${context.packageName}.INSTALL_STATUS.$sessionId"
        val receiver = object : BroadcastReceiver() {
          override fun onReceive(receiverContext: Context, intent: Intent) {
            val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
            when (status) {
              PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                if (confirm == null) {
                  settle(this, promise) { it.reject("E_INSTALL", "Android did not provide its update prompt.") }
                } else {
                  try {
                    start(confirm)
                    settle(this, promise) { it.resolve(null) }
                  } catch (error: Exception) {
                    settle(this, promise) { it.reject("E_INSTALL", "Could not show Android's update prompt: ${error.message}", error) }
                  }
                }
              }
              PackageInstaller.STATUS_SUCCESS -> settle(this, promise) { it.resolve(null) }
              else -> {
                val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "status $status"
                settle(this, promise) { it.reject("E_INSTALL", "Android did not install the update ($message).") }
              }
            }
          }
        }
        ContextCompat.registerReceiver(context, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(context, sessionId, Intent(action).setPackage(context.packageName), flags)
        session.commit(callback.intentSender)
      }
    } catch (error: Exception) {
      promise.reject("E_INSTALL", "Could not start the installer: ${error.message}", error)
    }
  }

  private val settled = mutableSetOf<Promise>()

  private fun settle(receiver: BroadcastReceiver, promise: Promise, action: (Promise) -> Unit) {
    try { context.unregisterReceiver(receiver) } catch (_: Exception) {}
    synchronized(settled) { if (!settled.add(promise)) return }
    action(promise)
  }

  private fun start(intent: Intent) {
    val activity = context.currentActivity
    if (activity != null) {
      activity.startActivity(intent)
    } else {
      context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
  }

  private fun versionCodeOf(info: android.content.pm.PackageInfo): Long =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
}
