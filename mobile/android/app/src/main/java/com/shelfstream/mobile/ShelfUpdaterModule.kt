package com.shelfstream.mobile

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import java.io.File

/** Hands a downloaded Shelf APK to Android's package installer (in-app updates). */
class ShelfUpdateFileProvider : FileProvider()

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

  /** Shows Android's "Do you want to update this app?" prompt for the APK at path. */
  @ReactMethod
  fun installApk(path: String, promise: Promise) {
    try {
      val file = File(path)
      val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", file)
      val intent = Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, "application/vnd.android.package-archive")
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
      start(intent)
      promise.resolve(null)
    } catch (error: Exception) {
      promise.reject("E_INSTALL", "Could not start the installer: ${error.message}", error)
    }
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
