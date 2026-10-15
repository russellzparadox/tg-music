package com.ryanheise.just_audio;

import androidx.annotation.Nullable;
import androidx.media3.common.Format;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.ForwardingAudioSink;
import java.nio.ByteBuffer;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Audio sink wrapper that tells {@link MixFxProcessor} the media position of
 * the audio it processes (see docs/AUTOMIX_NATIVE_V3.md, section 1).
 *
 * Time base (checked in media3 1.4.1): {@code MediaCodecAudioRenderer} passes
 * {@code presentationTimeUs = mediaTimestamp + outputStreamOffsetUs} to
 * {@code handleBuffer}, and tells the sink that offset through
 * {@code setOutputStreamOffsetUs} (the plain {@code DefaultAudioSink} ignores
 * it: the default method is a no-op, and it uses the pts as is for its own
 * position bookkeeping). So {@code pts - offset} is the media position of the
 * first frame of the buffer, in the same base as {@code ExoPlayer.getCurrentPosition()}.
 *
 * Everything here runs on the playback thread; the shared {@link Timebase}
 * fields are volatile because the platform thread reads them too.
 */
public final class MixTimedAudioSink extends ForwardingAudioSink {
    /** Media-time bookkeeping of one player id, shared with the processor. */
    static final class Timebase {
        static final long UNKNOWN = Long.MIN_VALUE;

        /** Output stream offset (renderer time base minus media time). */
        volatile long offsetUs = 0;
        /** Media position of the first frame the processor sees since its last (re)start. */
        volatile long baseUs = UNKNOWN;
        /** The next buffer handed to the sink defines {@link #baseUs}. */
        volatile boolean needsBase = true;
        /** pts of the latest buffer given to handleBuffer. */
        volatile long lastPtsUs = UNKNOWN;
        /** Silence inserted / audio dropped by shift commands since the last sink flush. */
        volatile long insertedUs = 0;
        volatile long droppedUs = 0;

        /**
         * Called by the processor when the processing pipeline is flushed. A
         * flush inside the sink's own flush() waits for the next buffer
         * (needsBase); a flush in the middle of a stream (the sink re-applies
         * its processors on a discontinuity or a parameter change) continues
         * with the buffer that is being handled right now.
         */
        void onProcessorFlush() {
            if (!needsBase && lastPtsUs != UNKNOWN) {
                baseUs = lastPtsUs - offsetUs;
            }
        }
    }

    private static final ConcurrentHashMap<String, Timebase> timebases = new ConcurrentHashMap<>();

    static Timebase timebaseFor(String id) {
        if (id == null) {
            return new Timebase(); // private, nobody else can see it
        }
        Timebase t = timebases.get(id);
        if (t == null) {
            Timebase fresh = new Timebase();
            t = timebases.putIfAbsent(id, fresh);
            if (t == null) {
                t = fresh;
            }
        }
        return t;
    }

    /** The timebase of a player, or null when none exists. */
    @Nullable
    static Timebase peek(String id) {
        return id == null ? null : timebases.get(id);
    }

    /** Forgets the timebase of a disposed player. */
    static void remove(String id) {
        if (id != null) {
            timebases.remove(id);
        }
    }

    private final Timebase timebase;

    public MixTimedAudioSink(AudioSink sink, String playerId) {
        super(sink);
        this.timebase = timebaseFor(playerId);
    }

    @Override
    public void setOutputStreamOffsetUs(long outputStreamOffsetUs) {
        timebase.offsetUs = outputStreamOffsetUs;
        super.setOutputStreamOffsetUs(outputStreamOffsetUs);
    }

    @Override
    public void configure(Format inputFormat, int specifiedBufferSize, @Nullable int[] outputChannels)
            throws AudioSink.ConfigurationException {
        // A new configuration may be queued behind data that is still draining,
        // so the old base is kept until the next buffer defines a new one.
        timebase.needsBase = true;
        super.configure(inputFormat, specifiedBufferSize, outputChannels);
    }

    @Override
    public boolean handleBuffer(ByteBuffer buffer, long presentationTimeUs, int encodedAccessUnitCount)
            throws AudioSink.InitializationException, AudioSink.WriteException {
        timebase.lastPtsUs = presentationTimeUs;
        if (timebase.needsBase) {
            // A buffer that is retried comes back with the same pts, so the
            // first call decides.
            timebase.baseUs = presentationTimeUs - timebase.offsetUs;
            timebase.needsBase = false;
        }
        return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount);
    }

    private void markUnknown() {
        timebase.baseUs = Timebase.UNKNOWN;
        timebase.lastPtsUs = Timebase.UNKNOWN;
        timebase.needsBase = true;
        timebase.insertedUs = 0;
        timebase.droppedUs = 0;
    }

    @Override
    public void flush() {
        // The sink flushes its processing pipeline inside this call, so the
        // processor's flush sees needsBase already set.
        markUnknown();
        super.flush();
    }

    @Override
    public void reset() {
        markUnknown();
        super.reset();
    }
}
