package io.github.squished18.kjvbible.data

import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.zip.ZipInputStream
import kotlin.coroutines.coroutineContext

/** The Kokoro text-to-speech voices the audio was recorded with. [id] names the files online. */
enum class Voice(val id: String, val label: String, val description: String) {
    BELLA("af_bella", "Bella", "American, female"),
    ERIC("am_eric", "Eric", "American, male"),
    DANIEL("bm_daniel", "Daniel", "British, male"),
    ;

    companion object {
        fun fromId(id: String?) = entries.firstOrNull { it.id == id }
    }
}

/** One zip's entry in the release's manifest.json (see tools/audio_manifest.py). */
data class ManifestEntry(val version: Int, val sha256: String, val size: Long)

/**
 * Chapter recordings, downloaded one book at a time as `<voice>_<BB>.zip` (BB = 01..66) from
 * [baseUrl]. Each zip holds `CCC.mp3` per chapter and `timings.tsv` with
 * `chapter<TAB>verse<TAB>start_ms` lines. Books are unpacked to `files/audio/<voice>/<BB>/`,
 * along with `version.txt`, the manifest version that was downloaded.
 */
class AudioStore(context: Context, private val baseUrl: String) {
    private val root = File(context.filesDir, "audio")
    private val timingCache = HashMap<Pair<Voice, Int>, Map<Int, IntArray>>()

    private fun bookDir(voice: Voice, book: Int) = File(root, "${voice.id}/%02d".format(book + 1))

    fun zipName(voice: Voice, book: Int) = "${voice.id}_%02d.zip".format(book + 1)

    /** timings.tsv is moved into place last, so its presence means the book is complete. */
    fun isDownloaded(voice: Voice, book: Int) = File(bookDir(voice, book), TIMINGS).isFile

    /** The manifest version of a downloaded book. Books saved before manifests existed are version 1. */
    fun installedVersion(voice: Voice, book: Int): Int =
        File(bookDir(voice, book), VERSION).takeIf { it.isFile }?.readText()?.trim()?.toIntOrNull() ?: 1

    /**
     * The release's list of zips and their current versions, or null when it can't be fetched
     * (no connection, or a release without one). Short timeouts: this runs before playback starts.
     */
    suspend fun fetchManifest(): Map<String, ManifestEntry>? = withContext(Dispatchers.IO) {
        try {
            val conn = URL("$baseUrl/$MANIFEST").openConnection() as HttpURLConnection
            conn.connectTimeout = 5_000
            conn.readTimeout = 8_000
            try {
                if (conn.responseCode != HttpURLConnection.HTTP_OK) return@withContext null
                val files = JSONObject(conn.inputStream.bufferedReader().readText()).getJSONObject("files")
                files.keys().asSequence().associateWith { name ->
                    val e = files.getJSONObject(name)
                    ManifestEntry(e.getInt("version"), e.getString("sha256"), e.optLong("size"))
                }
            } finally {
                conn.disconnect()
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            null
        }
    }

    fun chapterFile(voice: Voice, book: Int, chapter: Int) = File(bookDir(voice, book), "%03d.mp3".format(chapter))

    /** Verse start times in ms for each chapter of [book]; index 0 is verse 1. */
    fun timings(voice: Voice, book: Int): Map<Int, IntArray> = synchronized(timingCache) {
        timingCache.getOrPut(voice to book) {
            val rows = File(bookDir(voice, book), TIMINGS).readLines().mapNotNull { line ->
                val p = line.split('\t')
                if (p.size == 3) Triple(p[0].toInt(), p[1].toInt(), p[2].toInt()) else null
            }
            rows.groupBy { it.first }.mapValues { (_, vs) ->
                val arr = IntArray(vs.maxOf { it.second })
                vs.forEach { arr[it.second - 1] = it.third }
                arr
            }
        }
    }

    /**
     * Downloads and unpacks one book, reporting progress from 0 to 1. Cancellable. When [expected]
     * is known, the zip must match its checksum. A book already on the device is only replaced once
     * the new copy has arrived complete, so a failed update leaves the old copy playable.
     */
    suspend fun download(voice: Voice, book: Int, expected: ManifestEntry?, onProgress: (Float) -> Unit) = withContext(Dispatchers.IO) {
        val target = bookDir(voice, book)
        val tmp = File(target.parentFile, target.name + ".part")
        tmp.deleteRecursively()
        tmp.mkdirs()
        try {
            val conn = URL("$baseUrl/${zipName(voice, book)}").openConnection() as HttpURLConnection
            conn.connectTimeout = 15_000
            conn.readTimeout = 30_000
            try {
                if (conn.responseCode != HttpURLConnection.HTTP_OK) throw IOException("server replied ${conn.responseCode}")
                val total = conn.contentLengthLong.takeIf { it > 0 } ?: expected?.size ?: 0L
                val digest = MessageDigest.getInstance("SHA-256")
                var read = 0L
                var lastReported = -1
                val counting = object : FilterInputStream(conn.inputStream) {
                    override fun read(b: ByteArray, off: Int, len: Int): Int {
                        val n = super.read(b, off, len)
                        if (n > 0) {
                            digest.update(b, off, n)
                            read += n
                            if (total > 0) {
                                val pct = (read * 100 / total).toInt().coerceAtMost(100)
                                if (pct != lastReported) {
                                    lastReported = pct
                                    onProgress(pct / 100f)
                                }
                            }
                        }
                        return n
                    }
                }
                var gotTimings = false
                ZipInputStream(counting.buffered()).use { zip ->
                    while (true) {
                        val entry = zip.nextEntry ?: break
                        coroutineContext.ensureActive()
                        // Only accept the expected flat file names (no paths), so nothing can be
                        // written outside the book folder.
                        if (entry.isDirectory || !ENTRY.matches(entry.name)) continue
                        val name = if (entry.name == TIMINGS) "$TIMINGS.new" else entry.name
                        File(tmp, name).outputStream().use { out -> zip.copyToCancellable(out) }
                        if (entry.name == TIMINGS) gotTimings = true
                    }
                    // Read the rest of the file (the zip's directory) so the checksum covers it all.
                    val buf = ByteArray(16 * 1024)
                    while (counting.read(buf) >= 0) coroutineContext.ensureActive()
                }
                if (!gotTimings) throw IOException("the download had no verse timings")
                val hex = digest.digest().joinToString("") { "%02x".format(it) }
                if (expected != null && !hex.equals(expected.sha256, ignoreCase = true)) {
                    throw IOException("the download was damaged (checksum mismatch)")
                }
                File(tmp, VERSION).writeText("${expected?.version ?: 1}\n")
            } finally {
                conn.disconnect()
            }
            target.deleteRecursively()
            if (!tmp.renameTo(target)) throw IOException("couldn't save the audio")
            File(target, "$TIMINGS.new").renameTo(File(target, TIMINGS))
            synchronized(timingCache) { timingCache.remove(voice to book) }
        } finally {
            tmp.deleteRecursively()
        }
    }

    private suspend fun InputStream.copyToCancellable(out: java.io.OutputStream) {
        val buf = ByteArray(64 * 1024)
        while (true) {
            coroutineContext.ensureActive()
            val n = read(buf)
            if (n < 0) break
            out.write(buf, 0, n)
        }
    }

    fun downloadedBytes(): Long = root.walkTopDown().filter { it.isFile }.sumOf { it.length() }

    fun deleteAll() {
        root.deleteRecursively()
        synchronized(timingCache) { timingCache.clear() }
    }

    companion object {
        private const val TIMINGS = "timings.tsv"
        private const val VERSION = "version.txt"
        private const val MANIFEST = "manifest.json"
        private val ENTRY = Regex("""\d{3}\.mp3|timings\.tsv""")
    }
}
