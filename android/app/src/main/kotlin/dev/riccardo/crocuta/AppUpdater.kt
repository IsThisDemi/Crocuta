package dev.riccardo.crocuta

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * L'aggiornamento dell'APK dall'app (lib/services/app_update.dart): Crocuta
 * non sta su uno store, e la versione nuova la scarica l'app stessa. Qui
 * solo l'ultimo passo, consegnare il file all'installatore di Android, che
 * chiede conferma all'utente.
 *
 * La prima volta Android vuole il permesso di installare app da Crocuta:
 * si apre la sua pagina nelle impostazioni, e al ritorno si riprova.
 */
object AppUpdater {
    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "crocuta/update").setMethodCallHandler { call, result ->
            if (call.method != "installApk") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.arguments as? String
            if (path == null || !File(path).exists()) {
                result.error("install", "file mancante", null)
                return@setMethodCallHandler
            }
            if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
                activity.startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:${activity.packageName}"),
                    )
                )
                result.success("permission")
                return@setMethodCallHandler
            }
            try {
                val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", File(path))
                activity.startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                result.success("started")
            } catch (e: Exception) {
                result.error("install", e.message, null)
            }
        }
    }
}
