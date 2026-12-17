@file:OptIn(UnstableApi::class)

package dev.roziboyev.native_player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import java.io.IOException
import kotlin.math.min

/**
 * Reads an HTTP resource in ranges of at most [chunkSize] bytes.
 *
 * YouTube's `googlevideo.com` answers `403` to a request for more than a few
 * megabytes of a file, and ExoPlayer asks for a file from the playback
 * position to its end in one request. This source answers that request by
 * making as many small ones as it takes, one after the other, over the same
 * connection.
 */
internal class ChunkedHttpDataSource(
    private val upstream: HttpDataSource,
    private val chunkSize: Long,
) : DataSource {

    private var spec: DataSpec? = null

    /** Where the next byte comes from, in the resource. */
    private var position = 0L

    /** Where reading stops, in the resource; unset until the size is known. */
    private var end = C.LENGTH_UNSET.toLong()

    /** What is left of the range that is open upstream. */
    private var chunkRemaining = 0L

    /** How much of that range has been read. */
    private var chunkRead = 0L
    private var chunkOpen = false

    /** Upstream had less than was asked for: with an unknown size, the end. */
    private var lastChunkShort = false

    override fun addTransferListener(transferListener: TransferListener) =
        upstream.addTransferListener(transferListener)

    override fun open(dataSpec: DataSpec): Long {
        spec = dataSpec
        position = dataSpec.position
        end = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
            dataSpec.position + dataSpec.length
        } else {
            C.LENGTH_UNSET.toLong()
        }
        openChunk()
        if (end == C.LENGTH_UNSET.toLong()) {
            // "bytes 0-3145727/52428800": the first answer tells the size.
            end = upstream.responseHeaders["Content-Range"]
                ?.firstOrNull()
                ?.substringAfterLast('/')
                ?.toLongOrNull()
                ?: C.LENGTH_UNSET.toLong()
        }
        return if (end == C.LENGTH_UNSET.toLong()) end else end - dataSpec.position
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        while (true) {
            val sizeKnown = end != C.LENGTH_UNSET.toLong()
            if (sizeKnown && position >= end) return C.RESULT_END_OF_INPUT
            if (chunkRemaining <= 0L) {
                if (!sizeKnown && lastChunkShort) return C.RESULT_END_OF_INPUT
                closeChunk()
                openChunk()
            }
            val read = upstream.read(buffer, offset, min(length.toLong(), chunkRemaining).toInt())
            if (read == C.RESULT_END_OF_INPUT) {
                // Upstream ended the range early. The rest is asked for again
                // from here, unless it gave nothing at all.
                if (chunkRead == 0L) throw IOException("The server sent an empty range.")
                lastChunkShort = true
                chunkRemaining = 0L
                continue
            }
            position += read
            chunkRead += read
            chunkRemaining -= read
            return read
        }
    }

    private fun openChunk() {
        val spec = checkNotNull(spec)
        val wanted =
            if (end == C.LENGTH_UNSET.toLong()) chunkSize else min(chunkSize, end - position)
        val opened = upstream.open(
            spec.buildUpon().setPosition(position).setLength(wanted).build(),
        )
        chunkOpen = true
        chunkRead = 0L
        chunkRemaining = if (opened == C.LENGTH_UNSET.toLong()) wanted else min(opened, wanted)
        lastChunkShort = chunkRemaining < wanted
    }

    private fun closeChunk() {
        if (!chunkOpen) return
        chunkOpen = false
        upstream.close()
    }

    override fun getUri(): Uri? = upstream.uri ?: spec?.uri

    override fun getResponseHeaders(): Map<String, List<String>> = upstream.responseHeaders

    override fun close() {
        chunkRemaining = 0L
        closeChunk()
    }

    class Factory(
        private val upstream: HttpDataSource.Factory,
        private val chunkSize: Long,
    ) : DataSource.Factory {
        override fun createDataSource(): DataSource =
            ChunkedHttpDataSource(upstream.createDataSource(), chunkSize)
    }
}
