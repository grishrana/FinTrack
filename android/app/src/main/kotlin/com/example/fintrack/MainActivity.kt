package com.example.fintrack

import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "fintrack/folders"
    private val pickFolderRequest = 6421
    private val storageExecutor = Executors.newSingleThreadExecutor()
    private var folderPickerResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> pickFolder(result)
                    "prepareSyncFolder" -> runStorageTask(result) {
                        prepareSyncFolder(requireString(call, "folderUri"))
                        null
                    }
                    "readLogs" -> runStorageTask(result) {
                        readLogs(
                            requireString(call, "folderUri"),
                            safeName(requireString(call, "fileName"))
                        )
                    }
                    "readAllLogs" -> runStorageTask(result) {
                        readAllLogs(requireString(call, "folderUri"))
                    }
                    "appendEvent" -> runStorageTask(result) {
                        appendEvent(call)
                        null
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        if (folderPickerResult != null) {
            result.error("picker_busy", "A folder picker is already open.", null)
            return
        }
        folderPickerResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
        }
        try {
            startActivityForResult(intent, pickFolderRequest)
        } catch (error: Exception) {
            folderPickerResult = null
            result.error("picker_failed", error.message, null)
        }
    }

    @Deprecated("The Flutter embedding still routes this Android picker callback here.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pickFolderRequest) return

        val result = folderPickerResult ?: return
        folderPickerResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }

        try {
            val grantedFlags = data.flags and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            contentResolver.takePersistableUriPermission(uri, grantedFlags)
            result.success(uri.toString())
        } catch (error: Exception) {
            result.error("permission_failed", error.message, null)
        }
    }

    private fun appendEvent(call: MethodCall) {
        val folderUri = Uri.parse(requireString(call, "folderUri"))
        val deviceId = safeName(requireString(call, "deviceId"))
        val fileName = safeName(requireString(call, "fileName"))
        val line = requireString(call, "line")
        val root = DocumentsContract.buildDocumentUriUsingTree(
            folderUri,
            DocumentsContract.getTreeDocumentId(folderUri)
        )
        val eventDirectory = ensureDirectories(folderUri, root, listOf("FinTrack", "events", deviceId))
        val file = findChild(folderUri, eventDirectory, fileName)
            ?: DocumentsContract.createDocument(
                contentResolver,
                eventDirectory,
                "text/plain",
                fileName
            )
            ?: throw FileNotFoundException("Could not create the transaction log.")

        contentResolver.openOutputStream(file, "wa")?.use { output ->
            output.write(line.toByteArray(Charsets.UTF_8))
        } ?: throw FileNotFoundException("Could not open the transaction log.")
    }

    private fun prepareSyncFolder(folderUriString: String) {
        val treeUri = Uri.parse(folderUriString)
        val root = DocumentsContract.buildDocumentUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri)
        )
        ensureDirectories(treeUri, root, listOf("FinTrack", "events"))
    }

    private fun readLogs(folderUriString: String, fileName: String): Map<String, String> {
        val treeUri = Uri.parse(folderUriString)
        val root = DocumentsContract.buildDocumentUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri)
        )
        val appDirectory = findChild(treeUri, root, "FinTrack") ?: return emptyMap()
        val eventDirectory = findChild(treeUri, appDirectory, "events") ?: return emptyMap()
        val logs = linkedMapOf<String, String>()

        for (deviceDirectory in children(treeUri, eventDirectory)) {
            val file = findChild(treeUri, deviceDirectory, fileName) ?: continue
            val contents = contentResolver.openInputStream(file)?.bufferedReader(Charsets.UTF_8)?.use {
                it.readText()
            } ?: continue
            logs["$fileName@${displayName(treeUri, deviceDirectory)}"] = contents
        }
        return logs
    }

    private fun readAllLogs(folderUriString: String): Map<String, String> {
        val treeUri = Uri.parse(folderUriString)
        val root = DocumentsContract.buildDocumentUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri)
        )
        val appDirectory = findChild(treeUri, root, "FinTrack") ?: return emptyMap()
        val eventDirectory = findChild(treeUri, appDirectory, "events") ?: return emptyMap()
        val logs = linkedMapOf<String, String>()

        for (deviceDirectory in children(treeUri, eventDirectory)) {
            val deviceName = displayName(treeUri, deviceDirectory) ?: continue
            for (file in children(treeUri, deviceDirectory)) {
                val fileName = displayName(treeUri, file) ?: continue
                if (!fileName.endsWith(".jsonl")) continue
                val contents = contentResolver.openInputStream(file)
                    ?.bufferedReader(Charsets.UTF_8)
                    ?.use { it.readText() }
                    ?: continue
                logs["$deviceName@$fileName"] = contents
            }
        }
        return logs
    }

    private fun ensureDirectories(treeUri: Uri, root: Uri, names: List<String>): Uri {
        var current = root
        for (name in names) {
            current = findChild(treeUri, current, name)
                ?: DocumentsContract.createDocument(
                    contentResolver,
                    current,
                    DocumentsContract.Document.MIME_TYPE_DIR,
                    name
                )
                ?: throw FileNotFoundException("Could not create the shared data folder.")
        }
        return current
    }

    private fun findChild(treeUri: Uri, parent: Uri, name: String): Uri? =
        children(treeUri, parent).firstOrNull { displayName(treeUri, it) == name }

    private fun children(treeUri: Uri, parent: Uri): List<Uri> {
        val documentId = DocumentsContract.getDocumentId(parent)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, documentId)
        val result = mutableListOf<Uri>()
        contentResolver.query(
            childrenUri,
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
            null,
            null,
            null
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            while (cursor.moveToNext()) {
                result.add(
                    DocumentsContract.buildDocumentUriUsingTree(treeUri, cursor.getString(idColumn))
                )
            }
        }
        return result
    }

    private fun displayName(treeUri: Uri, document: Uri): String? =
        queryColumn(treeUri, document, DocumentsContract.Document.COLUMN_DISPLAY_NAME)

    private fun queryColumn(treeUri: Uri, document: Uri, column: String): String? {
        val documentId = DocumentsContract.getDocumentId(document)
        val documentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId)
        return contentResolver.query(documentUri, arrayOf(column), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    }

    private fun requireString(call: MethodCall, key: String): String =
        call.argument<String>(key) ?: throw IllegalArgumentException("Missing $key.")

    private fun safeName(value: String): String {
        if (!value.matches(Regex("[A-Za-z0-9._-]+"))) {
            throw IllegalArgumentException("Invalid file name.")
        }
        return value
    }

    private fun runStorageTask(result: MethodChannel.Result, task: () -> Any?) {
        storageExecutor.execute {
            try {
                val value = task()
                runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error("folder_io", error.message ?: "Folder access failed.", null)
                }
            }
        }
    }
}
