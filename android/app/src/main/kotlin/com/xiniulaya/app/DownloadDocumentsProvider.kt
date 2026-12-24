package com.xiniulaya.app

import android.database.Cursor
import android.database.MatrixCursor
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import android.webkit.MimeTypeMap
import java.io.File
import java.io.FileNotFoundException
import java.util.Locale

/**
 * Read-only DocumentsProvider for the app's downloaded audio directory.
 *
 * Download folders live under Android/data/<package>/files, which Android 11+
 * intentionally hides from other apps and from SAF's ExternalStorageProvider.
 * Exposing the same tree through a DocumentsProvider lets the system Files app
 * (DocumentsUI) and any DocumentsProvider-aware file manager browse the exact
 * folder through content URIs, without requesting broad storage permissions.
 */
class DownloadDocumentsProvider : DocumentsProvider() {
    companion object {
        const val AUTHORITY_SUFFIX = ".documents"
        const val ROOT_ID = "xiniulaya_downloads"
        const val ROOT_DOCUMENT_ID = "downloads"
        private const val CHILD_PREFIX = "$ROOT_DOCUMENT_ID/"

        private val ROOT_COLUMNS = arrayOf(
            Root.COLUMN_ROOT_ID,
            Root.COLUMN_DOCUMENT_ID,
            Root.COLUMN_TITLE,
            Root.COLUMN_SUMMARY,
            Root.COLUMN_FLAGS,
            Root.COLUMN_ICON,
            Root.COLUMN_AVAILABLE_BYTES
        )

        private val DOCUMENT_COLUMNS = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_FLAGS,
            Document.COLUMN_SIZE,
            Document.COLUMN_LAST_MODIFIED
        )
    }

    override fun onCreate(): Boolean = true

    private fun rootDirectory(): File? {
        val context = context ?: return null
        val base = context.getExternalFilesDir(null) ?: return null
        val root = File(base, "XMPlus")
        if (!root.exists()) root.mkdirs()
        return try {
            root.canonicalFile
        } catch (_: Exception) {
            root.absoluteFile
        }
    }

    private fun cursor(projection: Array<out String>?, required: Array<String>): MatrixCursor {
        val columns = LinkedHashSet<String>()
        projection?.let { columns.addAll(it.toList()) }
        columns.addAll(required.toList())
        return MatrixCursor(columns.toTypedArray())
    }

    private fun fileForDocumentId(documentId: String): File? {
        val root = rootDirectory() ?: return null
        if (documentId == ROOT_DOCUMENT_ID) return root
        if (!documentId.startsWith(CHILD_PREFIX)) return null
        val relative = documentId.removePrefix(CHILD_PREFIX)
        if (relative.isEmpty()) return root
        val candidate = File(root, relative)
        val canonical = try {
            candidate.canonicalFile
        } catch (_: Exception) {
            return null
        }
        if (canonical != root && !canonical.path.startsWith(root.path + File.separator)) {
            return null
        }
        return canonical
    }

    private fun documentIdFor(file: File, root: File): String {
        val canonical = file.canonicalFile
        if (canonical == root) return ROOT_DOCUMENT_ID
        val relative = canonical.path.substring(root.path.length + 1)
            .replace(File.separatorChar, '/')
        return "$ROOT_DOCUMENT_ID/$relative"
    }

    private fun isInside(file: File, root: File): Boolean {
        return try {
            val canonical = file.canonicalFile
            canonical == root || canonical.path.startsWith(root.path + File.separator)
        } catch (_: Exception) {
            false
        }
    }

    override fun queryRoots(projection: Array<out String>?): Cursor {
        val result = cursor(projection, ROOT_COLUMNS)
        val root = rootDirectory() ?: return result
        val row = result.newRow()
        row.add(Root.COLUMN_ROOT_ID, ROOT_ID)
        row.add(Root.COLUMN_DOCUMENT_ID, ROOT_DOCUMENT_ID)
        row.add(Root.COLUMN_TITLE, "喜牛拉雅下载")
        row.add(Root.COLUMN_SUMMARY, "应用内下载的音频")
        row.add(Root.COLUMN_FLAGS, Root.FLAG_LOCAL_ONLY or Root.FLAG_SUPPORTS_IS_CHILD)
        row.add(Root.COLUMN_ICON, android.R.drawable.ic_menu_upload)
        val available = try {
            root.usableSpace
        } catch (_: Exception) {
            -1L
        }
        row.add(Root.COLUMN_AVAILABLE_BYTES, available)
        return result
    }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor {
        val result = cursor(projection, DOCUMENT_COLUMNS)
        val root = rootDirectory() ?: throw FileNotFoundException()
        val file = fileForDocumentId(documentId) ?: throw FileNotFoundException()
        if (!file.exists() || !isInside(file, root)) throw FileNotFoundException()
        includeFile(result, file, root)
        return result
    }

    override fun queryChildDocuments(
        parentDocumentId: String,
        projection: Array<out String>?,
        sortOrder: String?
    ): Cursor {
        val result = cursor(projection, DOCUMENT_COLUMNS)
        val root = rootDirectory() ?: return result
        val parent = fileForDocumentId(parentDocumentId) ?: throw FileNotFoundException()
        if (!parent.isDirectory || !isInside(parent, root)) throw FileNotFoundException()
        val children = parent.listFiles()?.filter { child ->
            !child.name.startsWith(".xmplus-") && isInside(child, root)
        }?.sortedWith(compareBy<File>(
            { !it.isDirectory },
            { it.name.lowercase(Locale.ROOT) }
        )).orEmpty()
        for (child in children) includeFile(result, child, root)
        return result
    }

    private fun includeFile(result: MatrixCursor, file: File, root: File) {
        val row = result.newRow()
        val isDirectory = file.isDirectory
        row.add(Document.COLUMN_DOCUMENT_ID, documentIdFor(file, root))
        row.add(Document.COLUMN_DISPLAY_NAME, file.name)
        row.add(Document.COLUMN_MIME_TYPE, if (isDirectory) Document.MIME_TYPE_DIR else mimeType(file))
        row.add(Document.COLUMN_FLAGS, 0)
        row.add(Document.COLUMN_SIZE, if (isDirectory) 0L else file.length())
        row.add(Document.COLUMN_LAST_MODIFIED, file.lastModified())
    }

    private fun mimeType(file: File): String {
        val extension = file.extension.lowercase(Locale.ROOT)
        return when (extension) {
            "mp3" -> "audio/mpeg"
            "m4a", "aac" -> "audio/mp4"
            "flac" -> "audio/flac"
            "ogg", "opus" -> "audio/ogg"
            "wav" -> "audio/wav"
            "amr" -> "audio/amr"
            else -> MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                ?: "application/octet-stream"
        }
    }

    override fun openDocument(
        documentId: String,
        mode: String,
        signal: CancellationSignal?
    ): ParcelFileDescriptor {
        val file = fileForDocumentId(documentId) ?: throw FileNotFoundException()
        if (file.isDirectory || !file.isFile) throw FileNotFoundException()
        if (mode != "r") throw SecurityException("下载目录为只读浏览")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun isChildDocument(parentDocumentId: String, documentId: String): Boolean {
        val root = rootDirectory() ?: return false
        val parent = fileForDocumentId(parentDocumentId) ?: return false
        val child = fileForDocumentId(documentId) ?: return false
        if (!isInside(parent, root) || !isInside(child, root)) return false
        return child.path != parent.path && child.path.startsWith(parent.path + File.separator)
    }
}
