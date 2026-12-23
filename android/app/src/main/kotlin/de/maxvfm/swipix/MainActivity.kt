package de.maxvfm.swipix

import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.media.ExifInterface
import android.net.Uri
import android.provider.MediaStore
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val copyExecutor = Executors.newSingleThreadExecutor()

    override fun onDestroy() {
        copyExecutor.shutdown()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Fotoalbum: true = kopiert, false = war schon da.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "swipix/album").setMethodCallHandler { call, result ->
            if (call.method != "copy") return@setMethodCallHandler result.notImplemented()
            copyExecutor.execute {
                val outcome = runCatching {
                    copyPhoto(
                        call.argument<Number>("id")!!.toLong(),
                        call.argument<String>("name")!!,
                        call.argument<String>("folder")!!,
                        call.argument<Number>("takenMs")!!.toLong(),
                    )
                }
                runOnUiThread {
                    outcome.fold({ result.success(it) }, { result.error("copy_failed", it.toString(), null) })
                }
            }
        }
        // App-Updates: APKs liegen in files/updates/ (freigegeben über den FileProvider, res/xml/filepaths.xml).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "swipix/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "apkDir" -> {
                    val dir = File(filesDir, "updates")
                    dir.mkdirs()
                    result.success(dir.absolutePath)
                }
                "install" -> {
                    if (!packageManager.canRequestPackageInstalls()) {
                        startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                        )
                        result.success("needs_permission")
                    } else {
                        val uri = FileProvider.getUriForFile(this, "$packageName.update_provider", File(call.arguments as String))
                        val intent = Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success("started")
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Kopiert die Originaldatei; die Bilddaten werden nie neu komprimiert. */
    private fun copyPhoto(id: Long, name: String, folder: String, takenMs: Long): Boolean {
        val images = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val source = ContentUris.withAppendedId(images, id)
        val mime = contentResolver.getType(source) ?: throw IOException("Foto nicht gefunden")
        val fileName = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)?.let { "$name.$it" } ?: name

        contentResolver.query(
            images,
            arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME}=?",
            arrayOf(folder, fileName),
            null,
        )?.use { if (it.moveToFirst()) return false }

        val temp = File.createTempFile("album", null, cacheDir)
        try {
            fun readSource() {
                val input = contentResolver.openInputStream(source) ?: throw IOException("Foto nicht lesbar")
                input.use { i -> temp.outputStream().use { o -> i.copyTo(o) } }
            }
            readSource()
            // Ohne Aufnahmezeit in der Datei (z. B. WhatsApp) ginge die Reihenfolge verloren:
            // nachtragen. Das ändert nur die Metadaten.
            if (mime == "image/jpeg") {
                try {
                    val exif = ExifInterface(temp.path)
                    if (exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL) == null) {
                        exif.setAttribute(
                            ExifInterface.TAG_DATETIME_ORIGINAL,
                            SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US).format(Date(takenMs)),
                        )
                        exif.saveAttributes()
                    }
                } catch (_: IOException) {
                    readSource() // Dann lieber die unveränderte Datei.
                }
            }

            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
                put(MediaStore.MediaColumns.DATE_TAKEN, takenMs)
                put(MediaStore.MediaColumns.IS_PENDING, 1) // Erst sichtbar, wenn vollständig.
            }
            val target = contentResolver.insert(images, values) ?: throw IOException("Ziel nicht anlegbar")
            try {
                val output = contentResolver.openOutputStream(target) ?: throw IOException("Ziel nicht beschreibbar")
                val written = output.use { o -> temp.inputStream().use { it.copyTo(o) } }
                if (written != temp.length()) throw IOException("Kopie unvollständig")
                // Android verwirft beim Einlesen eine EXIF-Zeit ohne Zeitzone, wenn die Dateizeit
                // mehr als einen Tag abweicht. Darum bekommt die Kopie die Aufnahmezeit als Dateizeit.
                contentResolver.query(target, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use {
                    if (it.moveToFirst()) File(it.getString(0)).setLastModified(takenMs)
                }
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                if (contentResolver.update(target, done, null, null) != 1) throw IOException("Kopie nicht abgeschlossen")
            } catch (e: Exception) {
                contentResolver.delete(target, null, null)
                throw e
            }
            return true
        } finally {
            temp.delete()
        }
    }
}
