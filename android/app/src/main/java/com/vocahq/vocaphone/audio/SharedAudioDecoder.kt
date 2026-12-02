package com.vocahq.vocaphone.audio

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.File
import java.io.IOException
import java.nio.ByteOrder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/** Why a shared file could not be turned into audio the engines can read. */
class SharedAudioException(message: String) : IOException(message)

/**
 * Decodes a shared audio file (WhatsApp and Telegram voice notes are Opus in
 * Ogg; also M4A/AAC, MP3, WAV, FLAC — whatever the phone's codecs read) into
 * the capture WAV format, 16 kHz mono PCM16, with [MediaExtractor] and
 * [MediaCodec]. Nothing leaves the device here.
 *
 * The output streams to [WavWriter] a block at a time, so memory stays flat
 * however long the file is; [SharedAudioLimits.MAXIMUM_MILLIS] still bounds
 * what is accepted.
 */
object SharedAudioDecoder {

    suspend fun decodeToWav(
        context: Context,
        uri: Uri,
        destination: File,
        maximumMillis: Long = SharedAudioLimits.MAXIMUM_MILLIS,
        onProgress: (Float) -> Unit = {},
    ): Long = withContext(Dispatchers.IO) {
        val extractor = MediaExtractor()
        try {
            try {
                extractor.setDataSource(context, uri, null)
            } catch (error: Exception) {
                throw SharedAudioException("VocaPhone could not open this file.")
            }
            val track = (0 until extractor.trackCount).firstOrNull { index ->
                extractor.getTrackFormat(index).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw SharedAudioException("This file has no audio VocaPhone can read.")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val mime = checkNotNull(format.getString(MediaFormat.KEY_MIME))
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION).takeIf { it > 0 }
            } else {
                null
            }
            if (durationUs != null && durationUs / 1_000 > maximumMillis) {
                throw SharedAudioException(SharedAudioLimits.tooLongMessage())
            }
            val codec = try {
                MediaCodec.createDecoderByType(mime)
            } catch (error: Exception) {
                throw SharedAudioException("This phone cannot decode this kind of audio ($mime).")
            }
            try {
                codec.configure(format, null, null, 0)
            } catch (error: Exception) {
                // Created but never started: still a decoder instance to free.
                codec.release()
                throw SharedAudioException("This phone cannot decode this kind of audio ($mime).")
            }
            try {
                codec.start()
                WavWriter(destination).use { writer ->
                    decodeLoop(extractor, codec, writer, durationUs, maximumMillis, onProgress)
                }
            } finally {
                runCatching { codec.stop() }
                codec.release()
            }
        } finally {
            extractor.release()
        }
    }

    private suspend fun decodeLoop(
        extractor: MediaExtractor,
        codec: MediaCodec,
        writer: WavWriter,
        durationUs: Long?,
        maximumMillis: Long,
        onProgress: (Float) -> Unit,
    ): Long {
        val coroutine = currentCoroutineContext()
        val info = MediaCodec.BufferInfo()
        var inputEnded = false
        var outputEnded = false
        var resampler: StreamingResampler? = null
        var channels = 1
        var floatPcm = false
        var shorts = ShortArray(0)
        var floats = FloatArray(0)
        var pcmOut = ShortArray(0)
        var lastProgress = System.nanoTime()

        fun write(converted: FloatArray) {
            if (converted.isEmpty()) return
            if (pcmOut.size < converted.size) pcmOut = ShortArray(converted.size)
            writer.write(SharedAudioPcm.toPcm16(converted, converted.size, pcmOut), converted.size)
            if (writer.durationMillis > maximumMillis) {
                throw SharedAudioException(SharedAudioLimits.tooLongMessage())
            }
        }

        fun configure(output: MediaFormat) {
            channels = output.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            floatPcm = output.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                output.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
            val rate = output.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            // A format change mid-stream is rare; keep what the old rate owed.
            resampler?.let { write(it.flush()) }
            resampler = StreamingResampler(rate, CaptureFormat.SAMPLE_RATE)
        }

        while (!outputEnded) {
            coroutine.ensureActive()
            if (!inputEnded) {
                val index = codec.dequeueInputBuffer(TIMEOUT_US)
                if (index >= 0) {
                    val buffer = checkNotNull(codec.getInputBuffer(index))
                    val size = extractor.readSampleData(buffer, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputEnded = true
                    } else {
                        codec.queueInputBuffer(index, 0, size, extractor.sampleTime.coerceAtLeast(0), 0)
                        extractor.advance()
                    }
                    lastProgress = System.nanoTime()
                }
            }
            val index = codec.dequeueOutputBuffer(info, TIMEOUT_US)
            when {
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    configure(codec.outputFormat)
                    lastProgress = System.nanoTime()
                }
                index >= 0 -> {
                    try {
                        if (resampler == null) configure(codec.getOutputFormat(index))
                        if (info.size > 0) {
                            val buffer = checkNotNull(codec.getOutputBuffer(index))
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            buffer.order(ByteOrder.nativeOrder())
                            val mono = if (floatPcm) {
                                val count = info.size / 4
                                if (floats.size < count) floats = FloatArray(count)
                                buffer.asFloatBuffer().get(floats, 0, count)
                                SharedAudioPcm.downmixFloat(floats, count, channels)
                            } else {
                                val count = info.size / 2
                                if (shorts.size < count) shorts = ShortArray(count)
                                buffer.asShortBuffer().get(shorts, 0, count)
                                SharedAudioPcm.downmixPcm16(shorts, count, channels)
                            }
                            write(checkNotNull(resampler).process(mono))
                            if (durationUs != null) {
                                onProgress((info.presentationTimeUs.toFloat() / durationUs).coerceIn(0f, 1f))
                            }
                        }
                        outputEnded = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                    } finally {
                        codec.releaseOutputBuffer(index, false)
                    }
                    lastProgress = System.nanoTime()
                }
            }
            if (System.nanoTime() - lastProgress > STALL_NANOS) {
                throw SharedAudioException("The audio decoder stopped responding.")
            }
        }
        resampler?.let { write(it.flush()) }
        if (writer.durationMillis <= 0) throw SharedAudioException("This file has no audio VocaPhone can read.")
        onProgress(1f)
        return writer.durationMillis
    }

    private const val TIMEOUT_US = 10_000L
    private const val STALL_NANOS = 5_000_000_000L
}

object SharedAudioLimits {
    /**
     * The longest shared recording accepted. The engines decode in bounded
     * windows, so length costs time rather than accuracy; this keeps the
     * decoded floats (about 115 MB at thirty minutes) inside what a phone
     * running a large model can spare.
     */
    const val MAXIMUM_MINUTES = 30
    const val MAXIMUM_MILLIS = MAXIMUM_MINUTES * 60_000L

    fun tooLongMessage(): String =
        "This recording is longer than $MAXIMUM_MINUTES minutes. VocaPhone transcribes shared audio up to $MAXIMUM_MINUTES minutes long."
}
