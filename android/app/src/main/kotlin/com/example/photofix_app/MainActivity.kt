package com.example.photofix_app

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.ExifInterface
import android.media.MediaScannerConnection
import android.media.ThumbnailUtils
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    private val workers = Executors.newFixedThreadPool(3)
    private var pendingPick: MethodChannel.Result? = null

    // Is the file in the gallery index, with its current modified time?
    private fun upToDate(path: String): Boolean {
        val expected = File(path).lastModified() / 1000
        return contentResolver.query(
            MediaStore.Files.getContentUri("external"),
            arrayOf(MediaStore.MediaColumns.DATE_MODIFIED),
            "${MediaStore.MediaColumns.DATA}=?", arrayOf(path), null
        )?.use { it.moveToFirst() && Math.abs(it.getLong(0) - expected) <= 2 } ?: false
    }

    private fun scanAndWait(paths: List<String>) {
        val latch = CountDownLatch(paths.size)
        MediaScannerConnection.scanFile(this, paths.toTypedArray(), null) { _, _ -> latch.countDown() }
        latch.await(30, TimeUnit.SECONDS)
    }

    // Turns the folder the user picked into a normal file path.
    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 4711) return
        val pending = pendingPick
        pendingPick = null
        var path: String? = null
        val uri = data?.data
        if (resultCode == RESULT_OK && uri != null) {
            val parts = DocumentsContract.getTreeDocumentId(uri).split(":", limit = 2)
            val rest = parts.getOrElse(1) { "" }
            val base = if (parts[0] == "primary") "/storage/emulated/0" else "/storage/${parts[0]}"
            path = if (rest.isEmpty()) base else "$base/$rest"
        }
        pending?.success(path)
    }

    // Runs file work off the UI thread and replies on it.
    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        workers.execute {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("failed", e.message, null) }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val prefs = getSharedPreferences("datefixer", Context.MODE_PRIVATE)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "datefixer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasAccess" -> result.success(
                        Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager())
                    "askAccess" -> {
                        startActivity(Intent(
                            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                            Uri.parse("package:$packageName")))
                        result.success(null)
                    }
                    "pickFolder" -> {
                        pendingPick?.success(null)
                        pendingPick = result
                        @Suppress("DEPRECATION")
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), 4711)
                    }
                    "getFolders" -> result.success(
                        prefs.getStringSet("folders", emptySet())!!.toList())
                    "setFolders" -> {
                        val folders = call.argument<List<String>>("folders")!!
                        prefs.edit().putStringSet("folders", folders.toSet()).apply()
                        result.success(null)
                    }
                    // Replacing many files quickly can make the gallery drop or skip some,
                    // so check afterwards and re-scan whatever is missing or stale.
                    "scanAll" -> background(result) {
                        val paths = call.argument<List<String>>("paths")!!
                        for (round in 0 until 3) {
                            Thread.sleep(1000)
                            val stale = paths.filter { !upToDate(it) }
                            if (stale.isEmpty()) break
                            scanAndWait(stale)
                        }
                        paths.filter { !upToDate(it) }
                    }
                    "getHidden" -> result.success(
                        prefs.getStringSet("hidden", emptySet())!!.toList())
                    "setHidden" -> {
                        val paths = call.argument<List<String>>("paths")!!
                        prefs.edit().putStringSet("hidden", paths.toSet()).apply()
                        result.success(null)
                    }
                    "delete" -> background(result) {
                        val failed = mutableListOf<String>()
                        val done = mutableListOf<String>()
                        for (p in call.argument<List<String>>("paths")!!) {
                            val f = File(p)
                            if (!f.exists() || f.delete()) done.add(p) else failed.add(p)
                        }
                        // Tell the gallery these files are gone.
                        if (done.isNotEmpty()) MediaScannerConnection.scanFile(this, done.toTypedArray(), null, null)
                        failed
                    }
                    "readDates" -> background(result) {
                        call.argument<List<String>>("paths")!!.map { path ->
                            try {
                                ExifInterface(path).getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
                            } catch (e: Exception) {
                                null
                            }
                        }
                    }
                    "setExif" -> background(result) {
                        val exif = ExifInterface(call.argument<String>("path")!!)
                        val stamp = call.argument<String>("stamp")!!
                        exif.setAttribute(ExifInterface.TAG_DATETIME, stamp)
                        exif.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, stamp)
                        exif.setAttribute(ExifInterface.TAG_DATETIME_DIGITIZED, stamp)
                        exif.saveAttributes()
                        null
                    }
                    "thumb" -> background(result) {
                        val file = File(call.argument<String>("path")!!)
                        val size = Size(320, 320)
                        val bitmap = if (call.argument<Boolean>("video") == true)
                            ThumbnailUtils.createVideoThumbnail(file, size, null)
                        else ThumbnailUtils.createImageThumbnail(file, size, null)
                        val out = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 80, out)
                        out.toByteArray()
                    }
                    "scan" -> MediaScannerConnection.scanFile(
                        this, arrayOf(call.argument<String>("path")!!), null
                    ) { _, _ -> runOnUiThread { result.success(null) } }
                    else -> result.notImplemented()
                }
            }
    }
}
