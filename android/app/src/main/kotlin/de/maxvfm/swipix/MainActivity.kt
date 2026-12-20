package de.maxvfm.swipix

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
}
