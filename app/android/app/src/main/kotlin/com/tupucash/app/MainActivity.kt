package com.tupucash.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// FragmentActivity: la necesita el bloqueo con huella (local_auth).
class MainActivity : FlutterFragmentActivity() {
    private val pickRequest = 4711
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Copia automática fuera del móvil: el usuario elige una vez un fichero (en Drive, Descargas…) con el selector
        // del sistema; la app guarda el permiso y lo sobrescribe en cada copia.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tupucash/backup").setMethodCallHandler { call, result ->
            when (call.method) {
                "pickTarget" -> {
                    pending?.error("cancelled", null, null)
                    pending = result
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "TupuCash.tupucash")
                    }
                    startActivityForResult(intent, pickRequest)
                }
                "write" -> {
                    try {
                        val uri = Uri.parse(call.argument<String>("uri"))
                        val src = File(call.argument<String>("path")!!)
                        contentResolver.openOutputStream(uri, "wt").use { out ->
                            if (out == null) throw IllegalStateException("no stream")
                            src.inputStream().use { it.copyTo(out) }
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("write_failed", e.message, null)
                    }
                }
                "name" -> {
                    val uri = Uri.parse(call.argument<String>("uri"))
                    var name: String? = null
                    try {
                        contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                            if (c.moveToFirst()) name = c.getString(0)
                        }
                    } catch (_: Exception) {}
                    result.success(name)
                }
                else -> result.notImplemented()
            }
        }
        // Actualizaciones: qué procesador tiene el móvil (para elegir la APK) y abrir el instalador con la descargada.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tupucash/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
                // Nombre del dispositivo para la lista de dispositivos del servidor de sincronización.
                "model" -> result.success(
                    if (Build.MODEL.startsWith(Build.MANUFACTURER, ignoreCase = true)) Build.MODEL
                    else "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}"
                )
                "open" -> {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url"))).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "install" -> {
                    try {
                        // Android 8+: hace falta el permiso «Instalar apps desconocidas» para esta app; si no está, se abre ese ajuste.
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                            result.success("permission")
                            return@setMethodCallHandler
                        }
                        val file = File(call.argument<String>("path")!!)
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success("started")
                    } catch (e: Exception) {
                        result.error("install_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Selector de documentos del sistema")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pickRequest) return
        val r = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            r.success(null)
            return
        }
        try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        } catch (_: Exception) {}
        r.success(uri.toString())
    }
}
