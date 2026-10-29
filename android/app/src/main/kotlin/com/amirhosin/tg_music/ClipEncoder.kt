package com.amirhosin.tg_music

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.media.AudioFormat
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.Layout
import android.text.StaticLayout
import android.text.TextDirectionHeuristics
import android.text.TextPaint
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

/**
 * Makes a short MP4 clip of a song segment with its audio and live lyrics
 * (feature V). The background is a PNG that Dart pre-renders (blurred cover,
 * cover art, title, artist); lyrics and the progress bar are drawn per frame.
 *
 * Channels: [METHOD_CHANNEL] takes "encode" (returns the output path) and
 * "cancel"; [EVENT_CHANNEL] streams progress doubles from 0 to 1.
 * Work runs on one background thread; results and events go to the main thread.
 */
class ClipEncoder private constructor(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())

    /** Cancel flag of the clip being made, or null when none is running. */
    private val running = AtomicReference<AtomicBoolean?>(null)

    @Volatile
    private var sink: EventChannel.EventSink? = null

    private fun bind(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "encode" -> startEncode(call, result)
                "cancel" -> {
                    running.get()?.set(true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
    }

    private fun startEncode(call: MethodCall, result: MethodChannel.Result) {
        val request = try {
            Request.from(call)
        } catch (e: IllegalArgumentException) {
            result.error("BAD_ARGS", e.message, null)
            return
        }
        val token = AtomicBoolean(false)
        if (!running.compareAndSet(null, token)) {
            result.error("BUSY", "A clip is already being made.", null)
            return
        }
        val progress = Progress { value ->
            main.post { sink?.success(value) }
        }
        worker.execute {
            try {
                val path = render(request, token, progress)
                main.post { result.success(path) }
            } catch (e: ClipCancelled) {
                main.post { result.error("CANCELLED", "The clip was cancelled.", null) }
            } catch (e: Throwable) {
                main.post { result.error("ENCODE_FAILED", e.message ?: e.javaClass.simpleName, null) }
            } finally {
                running.compareAndSet(token, null)
            }
        }
    }

    companion object {
        const val METHOD_CHANNEL = "com.amirhosin.tg_music/clip"
        const val EVENT_CHANNEL = "com.amirhosin.tg_music/clip_progress"

        // One worker per process: a clip is long-running, and the engine can be
        // re-created with the cached engine (see TrackAnalyzer in MainActivity).
        private val worker: ExecutorService by lazy { Executors.newSingleThreadExecutor() }

        fun register(messenger: BinaryMessenger, context: Context) {
            ClipEncoder(context.applicationContext).bind(messenger)
        }
    }
}

// Video geometry and timing.
private const val WIDTH = 720
private const val HEIGHT = 1280
private const val FPS = 24
private const val MIME_VIDEO = "video/avc"
private const val VIDEO_BITRATE = 1_200_000
private const val KEY_FRAME_SECONDS = 2

// Longest clip the encoder accepts.
private const val MAX_DURATION_MS = 60_000L

// Audio: 44.1 kHz stereo AAC-LC, 96 kbps.
private const val OUT_RATE = 44_100
private const val AUDIO_CHANNELS = 2
private const val AUDIO_BITRATE = 96_000
private const val FADE_MS = 300
private const val TIMEOUT_US = 10_000L

// Lyric layout.
private const val MARGIN = 56f
private const val TEXT_SIZE = 40f
private const val LINE_GAP = 28.0
private const val TEXT_WIDTH = WIDTH - 2 * 56
private const val SCROLL_MS = 350.0
private const val VISIBLE_LINES = 6
// Lyrics live below the cover and title that the Dart background PNG draws
// above y=820; the progress bar sits at the bottom (HEIGHT - 72).
private const val LYRIC_TOP = 840.0
private const val LYRIC_BOTTOM = 1160.0

private class ClipCancelled : Exception("cancelled")

private class LyricLine(val timeMs: Long, val text: String)

/** Lyric look sent by Dart. Missing values keep the original white, centred text. */
private class LyricStyle(
    val textArgb: Int,
    val dimArgb: Int,
    val alignStart: Boolean,
    val scale: Float,
) {
    companion object {
        val DEFAULT = LyricStyle(Color.WHITE, Color.WHITE, alignStart = false, scale = 1f)

        fun from(raw: Map<*, *>?): LyricStyle {
            if (raw == null) return DEFAULT
            // Dart ints above 2^31 arrive as Long; toLong().toInt() keeps the ARGB bits.
            val text = (raw["textArgb"] as? Number)?.toLong()?.toInt() ?: Color.WHITE
            val dim = (raw["dimArgb"] as? Number)?.toLong()?.toInt() ?: Color.WHITE
            val start = raw["align"] == "start"
            val scale = ((raw["textScale"] as? Number)?.toDouble() ?: 1.0).coerceIn(0.7, 1.4).toFloat()
            return LyricStyle(text, dim, start, scale)
        }
    }
}

private class Request(
    val audioPath: String,
    val startMs: Long,
    val durationMs: Long,
    val backgroundPng: String,
    val lyrics: List<LyricLine>,
    val outPath: String,
    val style: LyricStyle,
) {
    companion object {
        fun from(call: MethodCall): Request {
            val audio = call.argument<String>("audioPath") ?: throw IllegalArgumentException("audioPath missing")
            val startMs = call.argument<Number>("startMs")?.toLong() ?: throw IllegalArgumentException("startMs missing")
            val durationMs = call.argument<Number>("durationMs")?.toLong()
                ?: throw IllegalArgumentException("durationMs missing")
            require(startMs >= 0 && durationMs > 0 && durationMs <= MAX_DURATION_MS) { "bad segment" }
            val background = call.argument<String>("backgroundPng")
                ?: throw IllegalArgumentException("backgroundPng missing")
            val out = call.argument<String>("outPath") ?: throw IllegalArgumentException("outPath missing")
            return Request(
                audio,
                startMs,
                durationMs,
                background,
                parseLyrics(call.argument<List<*>>("lyrics")),
                out,
                LyricStyle.from(call.argument<Map<*, *>>("style")),
            )
        }

        /** Keeps lines with text, sorted by time. Malformed entries are skipped. */
        private fun parseLyrics(raw: List<*>?): List<LyricLine> {
            if (raw == null) return emptyList()
            return raw.mapNotNull { item ->
                val map = item as? Map<*, *> ?: return@mapNotNull null
                val time = (map["timeMs"] as? Number)?.toLong() ?: return@mapNotNull null
                val text = (map["text"] as? String)?.trim().orEmpty()
                if (text.isEmpty()) null else LyricLine(time, text)
            }.sortedBy { it.timeMs }
        }
    }
}

/** Reports progress at most every 1 %, and always the final 1.0. */
private class Progress(private val report: (Double) -> Unit) {
    private var last = -1.0

    fun set(value: Double) {
        val v = value.coerceIn(0.0, 1.0)
        if (v >= last + 0.01 || (v >= 1.0 && last < 1.0)) {
            last = v
            report(v)
        }
    }
}

/** One encoded AAC access unit, kept in memory until the video is muxed. */
private class Sample(val data: ByteArray, val ptsUs: Long, val flags: Int)

private class AudioResult(val format: MediaFormat, val samples: List<Sample>)

/** Growable interleaved stereo PCM. */
private class StereoBuffer {
    var data = ShortArray(OUT_RATE * 2)
    var frames = 0

    fun add(left: Short, right: Short) {
        if (frames * 2 + 2 > data.size) data = data.copyOf(data.size * 2)
        data[frames * 2] = left
        data[frames * 2 + 1] = right
        frames++
    }
}

private fun render(request: Request, cancel: AtomicBoolean, progress: Progress): String {
    val out = File(request.outPath)
    out.parentFile?.mkdirs()
    out.delete()
    var done = false
    try {
        encodeClip(request, cancel, progress, out)
        done = true
        return request.outPath
    } finally {
        if (!done) out.delete()
    }
}

private fun encodeClip(request: Request, cancel: AtomicBoolean, progress: Progress, out: File) {
    // Audio first (0 .. 0.2): decoded and encoded fully into memory, since the
    // muxer can only start once both tracks are known.
    val pcm = decodeSegment(request, cancel) { p -> progress.set(0.1 * p) }
    val audio = encodeAac(pcm, cancel) { p -> progress.set(0.1 + 0.1 * p) }

    // Video (0.2 .. 1.0).
    val frames = (request.durationMs * FPS / 1000).toInt().coerceAtLeast(1)
    val renderer = ClipRenderer(
        loadBackground(request.backgroundPng),
        request.lyrics,
        request.startMs,
        request.style,
    )
    val canvasBitmap = Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(canvasBitmap)
    val pixels = IntArray(WIDTH * HEIGHT)
    val muxing = Muxing(out.absolutePath, audio)
    val codec = MediaCodec.createEncoderByType(MIME_VIDEO)
    val format = MediaFormat.createVideoFormat(MIME_VIDEO, WIDTH, HEIGHT).apply {
        setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
        setInteger(MediaFormat.KEY_BIT_RATE, VIDEO_BITRATE)
        setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
        setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, KEY_FRAME_SECONDS)
        // VBR gives smaller files at the same quality; keep the encoder's default when it is not offered.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP && supportsVbr(codec)) {
            setInteger(MediaFormat.KEY_BITRATE_MODE, MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR)
        }
    }
    val info = MediaCodec.BufferInfo()
    var videoEos = false

    // Takes whatever the encoder has ready; [timeoutUs] 0 never waits.
    fun drain(timeoutUs: Long) {
        while (true) {
            when (val idx = codec.dequeueOutputBuffer(info, timeoutUs)) {
                MediaCodec.INFO_TRY_AGAIN_LATER -> return
                MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> muxing.onVideoFormat(codec.outputFormat)
                else -> if (idx >= 0) {
                    val buf = codec.getOutputBuffer(idx)
                    if (buf != null && (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 && info.size > 0) {
                        buf.limit(info.offset + info.size)
                        buf.position(info.offset)
                        muxing.writeVideo(buf, info)
                    }
                    codec.releaseOutputBuffer(idx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        videoEos = true
                        return
                    }
                }
            }
        }
    }

    try {
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()
        for (f in 0 until frames) {
            if (cancel.get()) throw ClipCancelled()
            renderer.draw(canvas, f, frames)
            canvasBitmap.getPixels(pixels, 0, WIDTH, 0, 0, WIDTH, HEIGHT)
            var inIndex = codec.dequeueInputBuffer(TIMEOUT_US)
            while (inIndex < 0) {
                drain(0)
                inIndex = codec.dequeueInputBuffer(TIMEOUT_US)
            }
            val image = codec.getInputImage(inIndex) ?: throw IOException("The encoder has no input image.")
            try {
                writeYuv(image, pixels)
            } finally {
                image.close()
            }
            codec.queueInputBuffer(inIndex, 0, WIDTH * HEIGHT * 3 / 2, f * 1_000_000L / FPS, 0)
            drain(0)
            progress.set(0.2 + 0.8 * (f + 1).toDouble() / frames)
        }
        var eosIndex = codec.dequeueInputBuffer(TIMEOUT_US)
        while (eosIndex < 0) {
            drain(0)
            eosIndex = codec.dequeueInputBuffer(TIMEOUT_US)
        }
        codec.queueInputBuffer(
            eosIndex, 0, 0, frames * 1_000_000L / FPS, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
        )
        while (!videoEos) {
            if (cancel.get()) throw ClipCancelled()
            drain(TIMEOUT_US)
        }
        if (!muxing.started) throw IOException("The encoder produced no video.")
        muxing.finish()
    } finally {
        releaseCodec(codec)
        muxing.close()
        canvasBitmap.recycle()
    }
}

/** True when [codec]'s AVC encoder can run in variable bitrate mode. */
private fun supportsVbr(codec: MediaCodec): Boolean = try {
    codec.codecInfo
        .getCapabilitiesForType(MIME_VIDEO)
        .encoderCapabilities
        .isBitrateModeSupported(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR)
} catch (e: IllegalArgumentException) {
    false
}

/** Decodes [startMs, startMs + durationMs) of the song to 44.1 kHz stereo, with fades. */
private fun decodeSegment(request: Request, cancel: AtomicBoolean, progress: (Double) -> Unit): ShortArray {
    val extractor = MediaExtractor()
    var decoder: MediaCodec? = null
    try {
        extractor.setDataSource(request.audioPath)
        val track = findTrack(extractor, "audio/") ?: throw IOException("The song file has no audio track.")
        extractor.selectTrack(track)
        val inFormat = extractor.getTrackFormat(track)
        val mime = inFormat.getString(MediaFormat.KEY_MIME) ?: throw IOException("Unknown audio type.")
        val startUs = request.startMs * 1000
        val endUs = startUs + request.durationMs * 1000
        extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

        val codec = MediaCodec.createDecoderByType(mime)
        decoder = codec
        codec.configure(inFormat, null, null, 0)
        codec.start()

        var rate = inFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = inFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        var encoding = AudioFormat.ENCODING_PCM_16BIT
        val pcm = StereoBuffer()
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var outputDone = false
        while (!outputDone) {
            if (cancel.get()) throw ClipCancelled()
            if (!inputDone) {
                val inIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                if (inIndex >= 0) {
                    val buf = codec.getInputBuffer(inIndex) ?: throw IOException("No decoder input buffer.")
                    val size = extractor.readSampleData(buf, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(inIndex, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            when (val idx = codec.dequeueOutputBuffer(info, TIMEOUT_US)) {
                MediaCodec.INFO_TRY_AGAIN_LATER -> Unit
                MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    val f = codec.outputFormat
                    rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    // KEY_PCM_ENCODING is API 24+; older decoders output 16-bit PCM.
                    encoding = if (Build.VERSION.SDK_INT >= 24 && f.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                        f.getInteger(MediaFormat.KEY_PCM_ENCODING)
                    } else {
                        AudioFormat.ENCODING_PCM_16BIT
                    }
                }
                else -> if (idx >= 0) {
                    val buf = codec.getOutputBuffer(idx)
                    if (buf != null && info.size > 0) {
                        val samples = readPcm(buf, info.offset, info.size, encoding)
                        appendSegment(pcm, samples, channels, rate, info.presentationTimeUs, startUs, endUs)
                    }
                    codec.releaseOutputBuffer(idx, false)
                    val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                    if (eos || info.presentationTimeUs >= endUs) outputDone = true
                    progress(((info.presentationTimeUs - startUs).toDouble() / (endUs - startUs)).coerceIn(0.0, 1.0))
                }
            }
        }
        return toOutputPcm(pcm, rate, request.durationMs)
    } finally {
        releaseCodec(decoder)
        extractor.release()
    }
}

/** Keeps the frames of one decoded buffer that fall inside the segment, as stereo. */
private fun appendSegment(
    dst: StereoBuffer,
    samples: ShortArray,
    channels: Int,
    rate: Int,
    bufferPtsUs: Long,
    startUs: Long,
    endUs: Long,
) {
    if (channels <= 0) return
    val frames = samples.size / channels
    val absStart = bufferPtsUs * rate / 1_000_000L
    val segStart = startUs * rate / 1_000_000L
    val segEnd = endUs * rate / 1_000_000L
    val from = maxOf(0L, segStart - absStart).coerceAtMost(frames.toLong()).toInt()
    val to = minOf(frames.toLong(), segEnd - absStart).coerceAtLeast(from.toLong()).toInt()
    for (i in from until to) {
        val left = samples[i * channels]
        val right = if (channels >= 2) samples[i * channels + 1] else left
        dst.add(left, right)
    }
}

/**
 * Resamples the captured segment to 44.1 kHz and pads or trims it to exactly
 * [durationMs], then applies the fades. Linear interpolation is enough here.
 */
private fun toOutputPcm(src: StereoBuffer, srcRate: Int, durationMs: Long): ShortArray {
    val outFrames = (durationMs * OUT_RATE / 1000).toInt()
    val out = ShortArray(outFrames * AUDIO_CHANNELS)
    if (src.frames > 0) {
        val step = srcRate.toDouble() / OUT_RATE
        for (j in 0 until outFrames) {
            val x = j * step
            val i0 = x.toInt()
            if (i0 >= src.frames) break
            val frac = x - i0
            val i1 = minOf(i0 + 1, src.frames - 1)
            for (c in 0 until AUDIO_CHANNELS) {
                val a = src.data[i0 * 2 + c].toDouble()
                val b = src.data[i1 * 2 + c].toDouble()
                out[j * 2 + c] = (a + (b - a) * frac).roundToInt().toShort()
            }
        }
    }
    applyFades(out)
    return out
}

private fun applyFades(pcm: ShortArray) {
    val frames = pcm.size / AUDIO_CHANNELS
    val fade = minOf(OUT_RATE * FADE_MS / 1000, frames / 2)
    if (fade <= 0) return
    for (i in 0 until frames) {
        val gain = when {
            i < fade -> i.toDouble() / fade
            i >= frames - fade -> (frames - 1 - i).toDouble() / fade
            else -> 1.0
        }
        if (gain < 1.0) {
            for (c in 0 until AUDIO_CHANNELS) {
                pcm[i * 2 + c] = (pcm[i * 2 + c].toDouble() * gain).roundToInt().toShort()
            }
        }
    }
}

/** Encodes interleaved 44.1 kHz stereo PCM to AAC-LC, keeping the access units in memory. */
private fun encodeAac(pcm: ShortArray, cancel: AtomicBoolean, progress: (Double) -> Unit): AudioResult {
    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, OUT_RATE, AUDIO_CHANNELS).apply {
        setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        setInteger(MediaFormat.KEY_BIT_RATE, AUDIO_BITRATE)
        setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
    }
    val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
    try {
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()
        val frames = pcm.size / AUDIO_CHANNELS
        val samples = ArrayList<Sample>()
        var outFormat: MediaFormat? = null
        var fed = 0
        var inputDone = false
        var outputDone = false
        val info = MediaCodec.BufferInfo()
        while (!outputDone) {
            if (cancel.get()) throw ClipCancelled()
            if (!inputDone) {
                val inIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                if (inIndex >= 0) {
                    val buf = codec.getInputBuffer(inIndex) ?: throw IOException("No encoder input buffer.")
                    if (fed >= frames) {
                        codec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        val n = minOf(frames - fed, buf.capacity() / (2 * AUDIO_CHANNELS))
                        buf.clear()
                        buf.order(ByteOrder.nativeOrder()).asShortBuffer().put(pcm, fed * AUDIO_CHANNELS, n * AUDIO_CHANNELS)
                        val ptsUs = fed * 1_000_000L / OUT_RATE
                        codec.queueInputBuffer(inIndex, 0, n * AUDIO_CHANNELS * 2, ptsUs, 0)
                        fed += n
                    }
                }
            }
            when (val idx = codec.dequeueOutputBuffer(info, TIMEOUT_US)) {
                MediaCodec.INFO_TRY_AGAIN_LATER -> Unit
                MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    outFormat = codec.outputFormat
                }
                else -> if (idx >= 0) {
                    val buf = codec.getOutputBuffer(idx)
                    if (buf != null && (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 && info.size > 0) {
                        samples.add(
                            Sample(
                                copyBytes(buf, info),
                                info.presentationTimeUs,
                                info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME,
                            ),
                        )
                    }
                    codec.releaseOutputBuffer(idx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputDone = true
                    progress(if (frames == 0) 1.0 else fed.toDouble() / frames)
                }
            }
        }
        val resolved = outFormat ?: throw IOException("The audio encoder reported no format.")
        return AudioResult(resolved, samples)
    } finally {
        releaseCodec(codec)
    }
}

private fun copyBytes(buf: ByteBuffer, info: MediaCodec.BufferInfo): ByteArray {
    val dup = buf.duplicate()
    dup.limit(info.offset + info.size)
    dup.position(info.offset)
    val bytes = ByteArray(info.size)
    dup.get(bytes)
    return bytes
}

/** Reads decoder output as 16-bit PCM samples, converting float output. */
private fun readPcm(buf: ByteBuffer, offset: Int, size: Int, encoding: Int): ShortArray {
    val view = buf.duplicate().order(ByteOrder.nativeOrder())
    view.limit(offset + size)
    view.position(offset)
    return if (encoding == AudioFormat.ENCODING_PCM_FLOAT) {
        val fb = view.asFloatBuffer()
        ShortArray(fb.remaining()) { i -> (fb.get(i).coerceIn(-1f, 1f) * 32767f).roundToInt().toShort() }
    } else {
        val sb = view.asShortBuffer()
        ShortArray(sb.remaining()) { i -> sb.get(i) }
    }
}

private fun findTrack(extractor: MediaExtractor, mimePrefix: String): Int? {
    for (i in 0 until extractor.trackCount) {
        val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
        if (mime.startsWith(mimePrefix)) return i
    }
    return null
}

private fun releaseCodec(codec: MediaCodec?) {
    if (codec == null) return
    try {
        codec.stop()
    } catch (e: Exception) {
        // Never started or already failed: nothing to stop.
    }
    try {
        codec.release()
    } catch (e: Exception) {
        // Already released.
    }
}

/**
 * Owns the MediaMuxer. The video track is added when the encoder reports its
 * format; audio samples are written in time order alongside the video.
 */
private class Muxing(path: String, private val audio: AudioResult) {
    private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private var audioTrack = -1
    private var videoTrack = -1
    private var nextAudio = 0

    var started = false
        private set

    fun onVideoFormat(format: MediaFormat) {
        if (started) return
        videoTrack = muxer.addTrack(format)
        audioTrack = muxer.addTrack(audio.format)
        muxer.start()
        started = true
    }

    fun writeVideo(buf: ByteBuffer, info: MediaCodec.BufferInfo) {
        flushAudioUntil(info.presentationTimeUs)
        muxer.writeSampleData(videoTrack, buf, info)
    }

    fun finish() {
        flushAudioUntil(Long.MAX_VALUE)
    }

    private fun flushAudioUntil(ptsUs: Long) {
        while (nextAudio < audio.samples.size && audio.samples[nextAudio].ptsUs <= ptsUs) {
            val s = audio.samples[nextAudio++]
            val info = MediaCodec.BufferInfo()
            info.set(0, s.data.size, s.ptsUs, s.flags)
            muxer.writeSampleData(audioTrack, ByteBuffer.wrap(s.data), info)
        }
    }

    fun close() {
        if (started) {
            try {
                muxer.stop()
            } catch (e: Exception) {
                // The file is incomplete; the caller deletes it.
            }
        }
        try {
            muxer.release()
        } catch (e: Exception) {
            // Already released.
        }
    }
}

/** Decodes the background PNG to the clip size. */
private fun loadBackground(path: String): Bitmap {
    val decoded = BitmapFactory.decodeFile(path) ?: throw IOException("Cannot read the clip background.")
    if (decoded.width == WIDTH && decoded.height == HEIGHT) return decoded
    val scaled = Bitmap.createScaledBitmap(decoded, WIDTH, HEIGHT, true)
    decoded.recycle()
    return scaled
}

/** Converts ARGB pixels (BT.601, limited range) into the encoder's YUV 4:2:0 input image. */
private fun writeYuv(image: Image, argb: IntArray) {
    val yPlane = image.planes[0]
    val uPlane = image.planes[1]
    val vPlane = image.planes[2]
    val yBuf = yPlane.buffer
    val uBuf = uPlane.buffer
    val vBuf = vPlane.buffer
    val yRow = yPlane.rowStride
    val yPix = yPlane.pixelStride
    val uRow = uPlane.rowStride
    val uPix = uPlane.pixelStride
    val vRow = vPlane.rowStride
    val vPix = vPlane.pixelStride
    for (cy in 0 until HEIGHT / 2) {
        for (cx in 0 until WIDTH / 2) {
            var sumR = 0
            var sumG = 0
            var sumB = 0
            for (dy in 0..1) {
                for (dx in 0..1) {
                    val x = cx * 2 + dx
                    val y = cy * 2 + dy
                    val c = argb[y * WIDTH + x]
                    val r = (c shr 16) and 0xff
                    val g = (c shr 8) and 0xff
                    val b = c and 0xff
                    sumR += r
                    sumG += g
                    sumB += b
                    val luma = ((66 * r + 129 * g + 25 * b + 128) shr 8) + 16
                    yBuf.put(y * yRow + x * yPix, luma.toByte())
                }
            }
            val r = sumR / 4
            val g = sumG / 4
            val b = sumB / 4
            val u = ((-38 * r - 74 * g + 112 * b + 128) shr 8) + 128
            val v = ((112 * r - 94 * g - 18 * b + 128) shr 8) + 128
            uBuf.put(cy * uRow + cx * uPix, u.toByte())
            vBuf.put(cy * vRow + cx * vPix, v.toByte())
        }
    }
}

/**
 * Draws one frame: background, a light scrim, the lyric block and the progress
 * bar. Lines are laid out once; the scroll position eases between lines.
 */
private class ClipRenderer(
    private val background: Bitmap,
    private val lines: List<LyricLine>,
    private val startMs: Long,
    style: LyricStyle,
) {
    private val lyricSize = TEXT_SIZE * style.scale
    private val alignment = if (style.alignStart) Layout.Alignment.ALIGN_NORMAL else Layout.Alignment.ALIGN_CENTER

    // Paints take their colour without alpha; the alpha of the ARGB colour is
    // applied per frame together with the fade, so it is kept as a factor here.
    private val boldAlpha = Color.alpha(style.textArgb) / 255.0
    private val normalAlpha = Color.alpha(style.dimArgb) / 255.0
    private val normalPaint = textPaint(opaque(style.dimArgb), lyricSize, bold = false)
    private val boldPaint = textPaint(opaque(style.textArgb), lyricSize, bold = true)
    private val normal: Array<StaticLayout> =
        Array(lines.size) { buildLayout(lines[it].text, normalPaint, alignment) }
    private val bold: Array<StaticLayout> =
        Array(lines.size) { buildLayout(lines[it].text, boldPaint, alignment) }

    /** Vertical centre of each line when the block is not scrolled. */
    private val centers = DoubleArray(lines.size)

    private val scrim = Paint().apply { color = Color.argb(0x40, 0, 0, 0) }
    private val barTrack = Paint().apply { color = Color.argb(0x55, 255, 255, 255) }
    private val barFill = Paint().apply { color = Color.WHITE }

    init {
        var top = 0.0
        for (k in lines.indices) {
            val h = normal[k].height.toDouble()
            centers[k] = top + h / 2
            top += h + LINE_GAP
        }
    }

    fun draw(canvas: Canvas, frame: Int, totalFrames: Int) {
        canvas.drawBitmap(background, 0f, 0f, null)
        canvas.drawRect(0f, 0f, WIDTH.toFloat(), HEIGHT.toFloat(), scrim)
        if (lines.isNotEmpty()) drawLyrics(canvas, startMs + frame * 1000.0 / FPS)
        drawProgress(canvas, frame.toDouble() / totalFrames)
    }

    private fun drawLyrics(canvas: Canvas, songMs: Double) {
        val cur = lines.indexOfLast { it.timeMs <= songMs }
        val pos = scrollPosition(cur, songMs)
        val focusY = (LYRIC_TOP + LYRIC_BOTTOM) / 2
        val centerAt = centerAt(pos)
        val from = maxOf(0, floor(pos).toInt() - VISIBLE_LINES)
        val to = minOf(lines.size - 1, ceil(pos).toInt() + VISIBLE_LINES)
        canvas.save()
        canvas.clipRect(0f, LYRIC_TOP.toFloat(), WIDTH.toFloat(), LYRIC_BOTTOM.toFloat())
        for (k in from..to) {
            // d = 0 is the focus line; w is its bold weight, the rest is dimmed.
            val d = abs(k - pos)
            val w = (1.0 - d).coerceIn(0.0, 1.0)
            val dim = maxOf(0.3, 1.0 - 0.4 * d)
            val n = normal[k]
            val b = bold[k]
            val y = focusY + centers[k] - centerAt
            val top = y - n.height / 2.0
            if (top > HEIGHT || top + n.height < 0) continue
            normalPaint.alpha = (255 * (1 - w) * dim * normalAlpha).roundToInt()
            boldPaint.alpha = (255 * w * boldAlpha).roundToInt()
            canvas.save()
            canvas.translate(MARGIN, top.toFloat())
            if (normalPaint.alpha > 0) n.draw(canvas)
            if (boldPaint.alpha > 0) b.draw(canvas)
            canvas.restore()
        }
        canvas.restore()
    }

    /** Index of the line the block is centred on. Between lines it eases over [SCROLL_MS]. */
    private fun scrollPosition(cur: Int, songMs: Double): Double {
        if (cur <= 0) return 0.0
        val elapsed = songMs - lines[cur].timeMs
        val t = (elapsed / SCROLL_MS).coerceIn(0.0, 1.0)
        return (cur - 1) + t * t * (3 - 2 * t)
    }

    private fun centerAt(pos: Double): Double {
        if (centers.isEmpty()) return 0.0
        val i = floor(pos).toInt().coerceIn(0, centers.size - 1)
        val j = minOf(i + 1, centers.size - 1)
        val f = (pos - i).coerceIn(0.0, 1.0)
        return centers[i] + (centers[j] - centers[i]) * f
    }

    private fun drawProgress(canvas: Canvas, fraction: Double) {
        val left = MARGIN
        val right = WIDTH - MARGIN
        val top = HEIGHT - 72f
        canvas.drawRect(left, top, right, top + 6f, barTrack)
        canvas.drawRect(left, top, left + (right - left) * fraction.coerceIn(0.0, 1.0).toFloat(), top + 6f, barFill)
    }

    private companion object {
        /** [color] with full opacity; the alpha is set later per frame. */
        fun opaque(color: Int): Int = Color.argb(255, Color.red(color), Color.green(color), Color.blue(color))

        fun textPaint(color: Int, size: Float, bold: Boolean): TextPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            textSize = size
            typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            setShadowLayer(8f, 0f, 2f, Color.argb(0x99, 0, 0, 0))
        }

        /** Direction comes from the first strong character (Persian is RTL). */
        @Suppress("DEPRECATION")
        fun buildLayout(text: String, paint: TextPaint, alignment: Layout.Alignment): StaticLayout =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                StaticLayout.Builder.obtain(text, 0, text.length, paint, TEXT_WIDTH)
                    .setAlignment(alignment)
                    .setTextDirection(TextDirectionHeuristics.FIRSTSTRONG_LTR)
                    .setIncludePad(false)
                    .setLineSpacing(0f, 1.1f)
                    .build()
            } else {
                StaticLayout(text, paint, TEXT_WIDTH, alignment, 1.1f, 0f, false)
            }
    }
}
