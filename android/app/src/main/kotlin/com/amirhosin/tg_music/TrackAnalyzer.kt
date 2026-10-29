package com.amirhosin.tg_music

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/// AutoMix signal analysis. Channel `com.amirhosin.tg_music/analysis`,
/// method `analyze({path})`. Decodes the file with MediaExtractor +
/// MediaCodec to PCM, downmixes to mono and decimates to about 11 kHz, then
/// measures BPM / beat grid / silence trim / intro / outro / loudness /
/// phrases / key. The estimators follow lib/audio/analysis_math.dart step for
/// step; keep the two in sync and bump TrackAnalysis.currentVersion on change.
/// Work runs on a single background thread at background priority; every
/// reply is posted to the main thread.
class TrackAnalyzer {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(m: BinaryMessenger) {
        MethodChannel(m, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "analyze" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("BAD_ARGS", "path is required", null)
                        return@setMethodCallHandler
                    }
                    io.execute {
                        try {
                            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                        } catch (e: Exception) {
                            // Priority is best effort.
                        }
                        try {
                            val map = analyze(path)
                            main.post { result.success(map) }
                        } catch (e: Throwable) {
                            main.post { result.error("ANALYSIS_FAILED", e.message ?: e.toString(), null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    // ---------------------------------------------------------------- decode

    private class Decoded(
        val mono: FloatArray,
        val count: Int,
        val rate: Double,
        val durationMs: Long,
        val truncated: Boolean,
    )

    /// Growable mono buffer fed one decimated sample at a time.
    private class Mono(private val limit: Int) {
        var data = FloatArray(1 shl 20)
        var count = 0
        val full: Boolean get() = count >= limit

        fun add(v: Float) {
            if (count >= limit) return
            if (count == data.size) data = data.copyOf(min(limit, data.size * 2))
            data[count++] = v
        }
    }

    private fun decode(path: String): Decoded {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            if (trackIndex < 0 || format == null) throw IllegalStateException("no audio track")
            extractor.selectTrack(trackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            var declaredUs = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else 0L

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            var channels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) else 2
            var sampleRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) format.getInteger(MediaFormat.KEY_SAMPLE_RATE) else 44100
            var floatPcm = false
            var factor = max(1, (sampleRate / TARGET_RATE).roundToInt())
            var mono = Mono(MAX_SECONDS * max(1, sampleRate / factor))
            // Anti-alias filter before the boxcar decimation; designed with the factor.
            var lowPass = LowPass(sampleRate.toDouble(), LOWPASS_HZ)
            // Encoder padding at the start is not trimmed by the decoder.
            var skipFrames = encoderDelay(format)
            var accSum = 0f
            var accCount = 0

            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var truncated = false
            var idleLoops = 0
            while (!outputDone) {
                var progressed = false
                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)
                        val size = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                        if (size < 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                        progressed = true
                    }
                }
                val outIdx = codec.dequeueOutputBuffer(info, TIMEOUT_US)
                if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val of = codec.outputFormat
                    if (of.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) channels = of.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    if (of.containsKey(MediaFormat.KEY_SAMPLE_RATE)) sampleRate = of.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    floatPcm = of.containsKey("pcm-encoding") && of.getInteger("pcm-encoding") == ENCODING_PCM_FLOAT
                    if (mono.count == 0) {
                        factor = max(1, (sampleRate / TARGET_RATE).roundToInt())
                        mono = Mono(MAX_SECONDS * max(1, sampleRate / factor))
                        lowPass = LowPass(sampleRate.toDouble(), LOWPASS_HZ)
                    }
                    progressed = true
                } else if (outIdx >= 0) {
                    progressed = true
                    val outBuf = codec.getOutputBuffer(outIdx)
                    if (outBuf != null && info.size > 0 && channels > 0) {
                        outBuf.position(info.offset)
                        outBuf.limit(info.offset + info.size)
                        val ordered = outBuf.order(ByteOrder.nativeOrder())
                        if (floatPcm) {
                            val fb = ordered.asFloatBuffer()
                            val drop = min(skipFrames, fb.remaining() / channels)
                            if (drop > 0) {
                                fb.position(fb.position() + drop * channels)
                                skipFrames -= drop
                            }
                            while (fb.remaining() >= channels) {
                                var s = 0.0
                                for (c in 0 until channels) s += fb.get()
                                val m = s / channels
                                accSum += (if (factor > 1) lowPass.process(m) else m).toFloat()
                                accCount++
                                if (accCount == factor) {
                                    mono.add(accSum / factor)
                                    accSum = 0f
                                    accCount = 0
                                }
                            }
                        } else {
                            val sb = ordered.asShortBuffer()
                            val drop = min(skipFrames, sb.remaining() / channels)
                            if (drop > 0) {
                                sb.position(sb.position() + drop * channels)
                                skipFrames -= drop
                            }
                            while (sb.remaining() >= channels) {
                                var s = 0
                                for (c in 0 until channels) s += sb.get().toInt()
                                val m = s / (channels * 32768.0)
                                accSum += (if (factor > 1) lowPass.process(m) else m).toFloat()
                                accCount++
                                if (accCount == factor) {
                                    mono.add(accSum / factor)
                                    accSum = 0f
                                    accCount = 0
                                }
                            }
                        }
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputDone = true
                    if (mono.full) {
                        truncated = !outputDone
                        outputDone = true
                    }
                }
                idleLoops = if (progressed) 0 else idleLoops + 1
                if (idleLoops > MAX_IDLE_LOOPS) throw IllegalStateException("decoder stalled")
            }
            val effRate = sampleRate.toDouble() / factor
            val decodedMs = (mono.count * 1000.0 / effRate).toLong()
            if (declaredUs <= 0L || !truncated) declaredUs = decodedMs * 1000L
            return Decoded(mono.data, mono.count, effRate, declaredUs / 1000L, truncated)
        } finally {
            try {
                codec?.stop()
            } catch (e: Exception) {
                // Already stopped.
            }
            try {
                codec?.release()
            } catch (e: Exception) {
                // Nothing to do.
            }
            extractor.release()
        }
    }

    // --------------------------------------------------------------- measure

    private fun analyze(path: String): Map<String, Any> {
        val d = decode(path)
        if (d.count < FFT_SIZE * 8) throw IllegalStateException("audio too short")
        val hopMs = HOP * 1000.0 / d.rate
        val frames = (d.count - FFT_SIZE) / HOP + 1

        val onset = DoubleArray(frames)
        val lowOnset = DoubleArray(frames)
        val lowBins = ceil(LOW_BAND_HZ * FFT_SIZE / d.rate).toInt()
        val rms = DoubleArray(frames)
        val chroma = DoubleArray(12)
        val re = DoubleArray(FFT_SIZE)
        val im = DoubleArray(FFT_SIZE)
        val window = DoubleArray(FFT_SIZE) { 0.5 - 0.5 * cos(2.0 * PI * it / FFT_SIZE) }
        val cosT = DoubleArray(FFT_SIZE / 2) { cos(2.0 * PI * it / FFT_SIZE) }
        val sinT = DoubleArray(FFT_SIZE / 2) { -sin(2.0 * PI * it / FFT_SIZE) }
        val bins = FFT_SIZE / 2
        val pitchClass = IntArray(bins) { -1 }
        for (k in 1 until bins) {
            val f = k * d.rate / FFT_SIZE
            if (f >= CHROMA_LOW_HZ && f <= CHROMA_HIGH_HZ) {
                val midi = (12.0 * log2(f / 440.0) + 69.0).roundToInt()
                pitchClass[k] = ((midi % 12) + 12) % 12
            }
        }
        var prev = DoubleArray(bins)
        var cur = DoubleArray(bins)
        val x = d.mono
        for (fr in 0 until frames) {
            val base = fr * HOP
            for (i in 0 until FFT_SIZE) {
                re[i] = x[base + i] * window[i]
                im[i] = 0.0
            }
            fft(re, im, cosT, sinT)
            var flux = 0.0
            var lowFlux = 0.0
            for (k in 0 until bins) {
                val mag = sqrt(re[k] * re[k] + im[k] * im[k]) / (FFT_SIZE / 4.0)
                val c = ln(1.0 + 20.0 * mag)
                cur[k] = c
                val diff = c - prev[k]
                if (diff > 0) {
                    flux += diff
                    if (k < lowBins) lowFlux += diff
                }
                val pc = pitchClass[k]
                if (pc >= 0) chroma[pc] += c
            }
            onset[fr] = if (fr == 0) 0.0 else flux
            lowOnset[fr] = if (fr == 0) 0.0 else lowFlux
            val t = prev
            prev = cur
            cur = t
            var sq = 0.0
            for (i in 0 until HOP) {
                val v = x[base + i].toDouble()
                sq += v * v
            }
            rms[fr] = sqrt(sq / HOP)
        }

        // Frame k is timed at its window start; the onset of its FFT window sits
        // at the centre, FFT_SIZE / 2 samples later (AM-26).
        val frameCentreMs = FFT_SIZE / 2 * 1000.0 / d.rate
        val tempo = estimateTempo(onset, lowOnset, hopMs, frameCentreMs)
        val st = analyzeStructure(rms, hopMs, d.durationMs, d.truncated)
        val phrases = detectPhrases(rms, hopMs, tempo, st)
        val key = detectKey(chroma)

        val out = HashMap<String, Any>()
        out["bpm"] = tempo.bpm
        out["bpmConfidence"] = tempo.confidence
        out["beatMs"] = tempo.beatMs
        out["firstBeatMs"] = tempo.firstBeatMs
        out["downbeatMs"] = tempo.downbeatMs
        out["startMs"] = st.startMs
        out["endMs"] = st.endMs
        out["introEndMs"] = st.introEndMs
        out["outroStartMs"] = st.outroStartMs
        out["loudnessDb"] = st.loudnessDb
        out["durationMs"] = d.durationMs.toInt()
        out["keyIndex"] = key.index
        out["keyConfidence"] = key.confidence
        val list = ArrayList<Map<String, Any>>()
        for (p in phrases) {
            val m = HashMap<String, Any>()
            m["startMs"] = p.startMs
            m["energy"] = p.energy
            list.add(m)
        }
        out["phrases"] = list
        return out
    }

    /// In-place radix-2 FFT of [re] / [im] (size a power of two).
    private fun fft(re: DoubleArray, im: DoubleArray, cosT: DoubleArray, sinT: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                val tr = re[i]; re[i] = re[j]; re[j] = tr
                val ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var len = 2
        while (len <= n) {
            val half = len shr 1
            val step = n / len
            var i = 0
            while (i < n) {
                for (k in 0 until half) {
                    val wr = cosT[k * step]
                    val wi = sinT[k * step]
                    val a = i + k
                    val b = a + half
                    val xr = re[b] * wr - im[b] * wi
                    val xi = re[b] * wi + im[b] * wr
                    re[b] = re[a] - xr
                    im[b] = im[a] - xi
                    re[a] += xr
                    im[a] += xi
                }
                i += len
            }
            len = len shl 1
        }
    }

    // ----------------------------------------------- estimators (Dart port)

    /// [downbeatMs] is the first bar line: firstBeatMs + k * beatMs, k in 0..3.
    private class Tempo(
        val bpm: Double,
        val confidence: Double,
        val beatMs: Double,
        val firstBeatMs: Double,
        val downbeatMs: Double,
    )

    private class Structure(
        val startMs: Int,
        val endMs: Int,
        val introEndMs: Int,
        val outroStartMs: Int,
        val loudnessDb: Double,
    )

    private class Phrase(val startMs: Int, val energy: Double)

    private class Key(val index: Int, val confidence: Double)

    private fun at(a: DoubleArray, x: Double): Double {
        if (x < 0 || x > a.size - 1) return 0.0
        val i = floor(x).toInt()
        if (i >= a.size - 1) return a[a.size - 1]
        val f = x - i
        return a[i] * (1 - f) + a[i + 1] * f
    }

    private fun detrend(onset: DoubleArray, hopMs: Double): DoubleArray {
        val n = onset.size
        val half = max(1, (500 / hopMs).roundToInt())
        val prefix = DoubleArray(n + 1)
        for (i in 0 until n) prefix[i + 1] = prefix[i] + onset[i]
        val out = DoubleArray(n)
        for (i in 0 until n) {
            val lo = max(0, i - half)
            val hi = min(n, i + half + 1)
            val mean = (prefix[hi] - prefix[lo]) / (hi - lo)
            val v = onset[i] - mean
            out[i] = if (v > 0) v else 0.0
        }
        return out
    }

    private fun estimateTempo(onset: DoubleArray, lowOnset: DoubleArray, hopMs: Double, centreMs: Double): Tempo {
        val none = Tempo(0.0, 0.0, 0.0, 0.0, 0.0)
        val n = onset.size
        if (n < 16 || hopMs <= 0) return none
        val env = detrend(onset, hopMs)
        var energy = 0.0
        for (v in env) energy += v
        if (energy <= 1e-9) return none

        fun acf(lag: Double): Double {
            if (lag >= n - 1) return 0.0
            var s = 0.0
            val end = n - 1 - lag
            for (i in 0 until n) {
                if (i > end) break
                val v = env[i]
                if (v == 0.0) continue
                s += v * at(env, i + lag)
            }
            return s / (n - lag)
        }

        val count = ((MAX_BPM - MIN_BPM) / 0.5).toInt() + 1
        val scores = DoubleArray(count)
        val bpms = DoubleArray(count)
        var bestScore = -1.0
        var bestIdx = 0
        for (k in 0 until count) {
            val bpm = MIN_BPM + k * 0.5
            val lag = 60000 / bpm / hopMs
            val s = acf(lag) + 0.5 * acf(lag * 2) + 0.33 * acf(lag * 3) + 0.25 * acf(lag * 4)
            scores[k] = s
            bpms[k] = bpm
            if (s > bestScore) {
                bestScore = s
                bestIdx = k
            }
        }
        if (bestScore <= 0) return none
        var mean = 0.0
        for (s in scores) mean += s
        mean /= scores.size
        val ratio = if (mean > 0) bestScore / mean else 10.0
        val confidence = ((ratio - 1) / 3).coerceIn(0.0, 1.0)

        val bestBpm = bpms[bestIdx]
        var refined = bestBpm
        if (bestIdx > 0 && bestIdx < scores.size - 1) {
            val a = scores[bestIdx - 1]
            val b = scores[bestIdx]
            val c = scores[bestIdx + 1]
            val dd = a - 2 * b + c
            if (dd < 0) refined = bestBpm + 0.5 * 0.5 * (a - c) / dd
        }
        var bpm = refined
        while (bpm < FOLD_LOW) bpm *= 2
        while (bpm > FOLD_HIGH) bpm /= 2

        val beatMs = 60000 / bpm
        val period = beatMs / hopMs
        var bestPhase = 0.0
        var bestSum = -1.0
        var ph = 0.0
        while (ph < period) {
            var s = 0.0
            var p = ph
            while (p <= n - 1) {
                s += at(env, p)
                p += period
            }
            if (s > bestSum) {
                bestSum = s
                bestPhase = ph
            }
            ph += 0.25
        }
        val bar = pickDownbeat(detrend(lowOnset, hopMs), bestPhase, period)
        return Tempo(
            bpm,
            confidence,
            beatMs,
            bestPhase * hopMs + centreMs,
            (bestPhase + bar * period) * hopMs + centreMs,
        )
    }

    /// Which of the four beats of the grid starts the bar (0..3). Each candidate
    /// is scored by the low-band (kick and bass) onset at every fourth beat from
    /// it; the strongest bar line wins, ties keep the earlier one.
    private fun pickDownbeat(lowEnv: DoubleArray, phase: Double, period: Double): Int {
        var best = 0
        var bestSum = -1.0
        for (k in 0 until 4) {
            var s = 0.0
            var p = phase + k * period
            while (p <= lowEnv.size - 1) {
                s += at(lowEnv, p)
                p += 4 * period
            }
            if (s > bestSum) {
                bestSum = s
                best = k
            }
        }
        return best
    }

    /// Two-pole Butterworth low-pass (RBJ biquad), run on the input rate before
    /// decimation so content above the new Nyquist does not fold into the band.
    private class LowPass(rate: Double, cutoffHz: Double) {
        private val b0: Double
        private val b1: Double
        private val b2: Double
        private val a1: Double
        private val a2: Double
        private var x1 = 0.0
        private var x2 = 0.0
        private var y1 = 0.0
        private var y2 = 0.0

        init {
            val w = 2.0 * PI * cutoffHz / rate
            val alpha = sin(w) / sqrt(2.0)
            val cw = cos(w)
            val a0 = 1.0 + alpha
            b0 = (1.0 - cw) / 2.0 / a0
            b1 = (1.0 - cw) / a0
            b2 = b0
            a1 = -2.0 * cw / a0
            a2 = (1.0 - alpha) / a0
        }

        fun process(x: Double): Double {
            val y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1
            x1 = x
            y2 = y1
            y1 = y
            return y
        }
    }

    /// Samples of encoder padding at the start ("encoder-delay"), 0 when absent.
    private fun encoderDelay(format: MediaFormat): Int = try {
        if (format.containsKey(KEY_ENCODER_DELAY)) max(0, format.getInteger(KEY_ENCODER_DELAY)) else 0
    } catch (e: Exception) {
        0
    }

    private fun db(linear: Double): Double = 20 * ln(linear + 1e-9) / ln(10.0)

    private fun smooth(rms: DoubleArray, hopMs: Double): DoubleArray {
        val n = rms.size
        val half = max(1, (SMOOTH_MS / hopMs / 2).roundToInt())
        val prefix = DoubleArray(n + 1)
        for (i in 0 until n) prefix[i + 1] = prefix[i] + rms[i]
        return DoubleArray(n) { i ->
            val lo = max(0, i - half)
            val hi = min(n, i + half + 1)
            (prefix[hi] - prefix[lo]) / (hi - lo)
        }
    }

    private fun flat(s: Int, e: Int, loud: Double) = Structure(s, e, s, e, loud)

    private fun analyzeStructure(rms: DoubleArray, hopMs: Double, totalMs: Long, truncated: Boolean): Structure {
        val n = rms.size
        val durationMs = totalMs.toInt()
        if (n == 0) return flat(0, durationMs, -60.0)
        var first = -1
        var last = -1
        for (i in 0 until n) {
            if (db(rms[i]) > SILENCE_DB) {
                if (first < 0) first = i
                last = i
            }
        }
        if (first < 0) return flat(0, durationMs, -60.0)

        val startMs = (first * hopMs).roundToInt()
        var endMs = ((last + 1) * hopMs).roundToInt()
        if (truncated) endMs = durationMs
        if (endMs > durationMs) endMs = durationMs
        if (endMs <= startMs) return flat(startMs, max(startMs, durationMs), -60.0)

        val sm = smooth(rms, hopMs)
        val activeEnd = min(n - 1, last)
        val active = DoubleArray(activeEnd - first + 1) { sm[first + it] }
        active.sort()
        val median = active[active.size / 2]
        val thr = median * ENERGY_RATIO

        var introFrame = first
        for (i in first..activeEnd) {
            if (sm[i] >= thr) {
                introFrame = i
                break
            }
        }
        var lastLoud = activeEnd
        for (i in activeEnd downTo first) {
            if (sm[i] >= thr) {
                lastLoud = i
                break
            }
        }
        val span = endMs - startMs
        val introEndMs = (introFrame * hopMs).roundToInt()
            .coerceIn(startMs, startMs + (span * MAX_INTRO_FRACTION).roundToInt())
        val rawOutro = if (truncated) endMs else ((lastLoud + 1) * hopMs).roundToInt()
        val outroStartMs = rawOutro.coerceIn(endMs - (span * MAX_OUTRO_FRACTION).roundToInt(), endMs)

        var sumSq = 0.0
        var cnt = 0
        for (i in first..activeEnd) {
            if (sm[i] >= thr) {
                sumSq += rms[i] * rms[i]
                cnt++
            }
        }
        val loud = if (cnt == 0) -60.0 else db(sqrt(sumSq / cnt))
        return Structure(startMs, endMs, introEndMs, outroStartMs, loud)
    }

    private fun detectPhrases(rms: DoubleArray, hopMs: Double, tempo: Tempo, st: Structure): List<Phrase> {
        val n = rms.size
        if (n == 0 || st.endMs <= st.startMs) return emptyList()
        val sm = smooth(rms, hopMs)
        val firstFrame = floor(st.startMs / hopMs).toInt().coerceIn(0, n - 1)
        val lastFrame = min(n - 1, ceil(st.endMs / hopMs).toInt())
        if (lastFrame < firstFrame) return emptyList()
        val active = DoubleArray(lastFrame - firstFrame + 1) { sm[firstFrame + it] }
        active.sort()
        val median = active[active.size / 2]
        if (median <= 0) return emptyList()

        val useGrid = tempo.bpm > 0 && tempo.confidence >= 0.35
        val phraseMs = if (useGrid) tempo.beatMs * 32 else 16000.0
        var anchor = st.startMs.toDouble()
        if (useGrid) {
            // Phrases start on a bar line of the downbeat grid, not on any beat.
            val k = ceil((st.startMs - tempo.downbeatMs) / phraseMs)
            anchor = tempo.downbeatMs + k * phraseMs
        }
        val starts = ArrayList<Double>()
        if (anchor - st.startMs > 1000) starts.add(st.startMs.toDouble())
        var t = anchor
        while (t < st.endMs - phraseMs / 2) {
            starts.add(t)
            t += phraseMs
        }
        val out = ArrayList<Phrase>()
        for (i in starts.indices) {
            val from = starts[i]
            val to = if (i + 1 < starts.size) starts[i + 1] else st.endMs.toDouble()
            val a = floor(from / hopMs).toInt().coerceIn(0, n - 1)
            val b = ceil(to / hopMs).toInt().coerceIn(a + 1, n)
            var sum = 0.0
            for (f in a until b) sum += sm[f]
            val e = (sum / (b - a)) / median
            out.add(Phrase(from.roundToInt(), e.coerceIn(0.0, 1.0)))
        }
        return out
    }

    private fun pearson(a: DoubleArray, b: DoubleArray): Double {
        var ma = 0.0
        var mb = 0.0
        for (i in 0 until 12) {
            ma += a[i]
            mb += b[i]
        }
        ma /= 12
        mb /= 12
        var num = 0.0
        var da = 0.0
        var dbb = 0.0
        for (i in 0 until 12) {
            num += (a[i] - ma) * (b[i] - mb)
            da += (a[i] - ma) * (a[i] - ma)
            dbb += (b[i] - mb) * (b[i] - mb)
        }
        val d = sqrt(da * dbb)
        return if (d <= 1e-12) 0.0 else num / d
    }

    private fun detectKey(chroma: DoubleArray): Key {
        var total = 0.0
        for (c in chroma) total += c
        if (total <= 1e-12) return Key(-1, 0.0)
        val scores = DoubleArray(24)
        for (tonic in 0 until 12) {
            val rotMajor = DoubleArray(12) { KRUMHANSL_MAJOR[((it - tonic) % 12 + 12) % 12] }
            val rotMinor = DoubleArray(12) { KRUMHANSL_MINOR[((it - tonic) % 12 + 12) % 12] }
            scores[tonic] = pearson(chroma, rotMajor)
            scores[12 + tonic] = pearson(chroma, rotMinor)
        }
        var best = 0
        for (i in 1 until 24) if (scores[i] > scores[best]) best = i
        val sorted = scores.copyOf()
        sorted.sort()
        val median = (sorted[11] + sorted[12]) / 2
        return Key(best, ((scores[best] - median) / 0.6).coerceIn(0.0, 1.0))
    }

    companion object {
        private const val CHANNEL = "com.amirhosin.tg_music/analysis"
        private const val TARGET_RATE = 11025.0
        private const val MAX_SECONDS = 12 * 60
        private const val TIMEOUT_US = 10_000L
        private const val MAX_IDLE_LOOPS = 500
        private const val ENCODING_PCM_FLOAT = 4
        private const val FFT_SIZE = 1024
        private const val HOP = 512
        private const val LOWPASS_HZ = 4500.0
        private const val LOW_BAND_HZ = 200.0
        private const val KEY_ENCODER_DELAY = "encoder-delay"
        // Bins are about 10.8 Hz wide, so pitch classes below ~130 Hz smear.
        private const val CHROMA_LOW_HZ = 130.0
        private const val CHROMA_HIGH_HZ = 5000.0
        private const val MIN_BPM = 70.0
        private const val MAX_BPM = 180.0
        private const val FOLD_LOW = 80.0
        private const val FOLD_HIGH = 160.0
        private const val SILENCE_DB = -45.0
        private const val SMOOTH_MS = 4000.0
        private const val ENERGY_RATIO = 0.7
        private const val MAX_INTRO_FRACTION = 0.4
        private const val MAX_OUTRO_FRACTION = 0.45
        private val KRUMHANSL_MAJOR = doubleArrayOf(6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88)
        private val KRUMHANSL_MINOR = doubleArrayOf(6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17)
    }
}
