package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;

/**
 * DJ effects processor (see docs/AUTOMIX_SPEC.md, Addendum 2, section 1).
 *
 * Handles 16-bit PCM and float PCM, mono and stereo; any other format is left
 * inactive, so it passes through untouched. Chain per frame:
 * gain -> high-pass -> low-pass -> low-shelf -> feedback echo.
 *
 * Every parameter moves along a per-sample ramp (linear, exp, sCurve or step),
 * so there is never zipper noise. Biquad coefficients are recomputed every
 * {@link #COEF_INTERVAL} samples while a filter parameter is moving. When every
 * parameter is neutral the audio is copied through with a single bulk put.
 *
 * Like {@link StereoBalanceProcessor}, state is keyed by the just_audio player
 * id. The parameter state lives in a {@link State} shared by the id (so it
 * survives the processor being re-created); commands from the platform thread
 * are queued and only applied on the playback thread, at the start of
 * queueInput.
 */
public class MixFxProcessor extends BaseAudioProcessor {
    // Parameter indices.
    static final int GAIN = 0;
    static final int LOW_CUT = 1;
    static final int HIGH_CUT = 2;
    static final int BASS_DB = 3;
    static final int ECHO_WET = 4;
    static final int ECHO_MS = 5;
    static final int PARAM_COUNT = 6;

    // Ramp shapes.
    static final int LINEAR = 0;
    static final int EXP = 1;
    static final int S_CURVE = 2;
    static final int STEP = 3;

    private static final double[] NEUTRAL = {1.0, 20.0, 20000.0, 0.0, 0.0, 400.0};
    private static final double[] MIN = {0.0, 20.0, 500.0, -40.0, 0.0, 1.0};
    private static final double[] MAX = {1.0, 2000.0, 20000.0, 3.0, 0.6, 2000.0};

    private static final int COEF_INTERVAL = 32;
    private static final double FEEDBACK = 0.45;
    private static final double MAX_DELAY_SECONDS = 2.0;
    private static final double SHELF_HZ = 150.0;
    private static final double BUTTERWORTH_Q = 0.70710678118654752;

    /** A queued command: one parameter ramp, or (param == -1) a reset of all. */
    private static final class Cmd {
        final int param;
        final double target;
        final int rampMs;
        final int shape;

        Cmd(int param, double target, int rampMs, int shape) {
            this.param = param;
            this.target = target;
            this.rampMs = rampMs;
            this.shape = shape;
        }
    }

    /** Parameter state of one player id. */
    static final class State {
        final ConcurrentLinkedQueue<Cmd> queue = new ConcurrentLinkedQueue<>();
        // Below: touched on the playback thread only.
        final double[] cur = NEUTRAL.clone();
        final double[] start = NEUTRAL.clone();
        final double[] target = NEUTRAL.clone();
        final int[] pos = new int[PARAM_COUNT];
        final int[] len = new int[PARAM_COUNT];
        final int[] shape = new int[PARAM_COUNT];
    }

    private static final ConcurrentHashMap<String, State> states = new ConcurrentHashMap<>();

    private static State stateFor(String id) {
        State s = states.get(id);
        if (s == null) {
            State fresh = new State();
            s = states.putIfAbsent(id, fresh);
            if (s == null) {
                s = fresh;
            }
        }
        return s;
    }

    static int paramIndex(String name) {
        if (name == null) {
            return -1;
        }
        switch (name) {
            case "gain":
                return GAIN;
            case "lowCutHz":
                return LOW_CUT;
            case "highCutHz":
                return HIGH_CUT;
            case "bassDb":
                return BASS_DB;
            case "echoWet":
                return ECHO_WET;
            case "echoMs":
                return ECHO_MS;
            default:
                return -1;
        }
    }

    static int shapeIndex(String name) {
        if ("exp".equals(name)) {
            return EXP;
        }
        if ("sCurve".equals(name)) {
            return S_CURVE;
        }
        if ("step".equals(name)) {
            return STEP;
        }
        return LINEAR;
    }

    /**
     * Ramps one parameter of the player with the given id. A null id applies to
     * every known player. Unknown parameters are ignored.
     */
    public static void automate(String id, String param, double target, int rampMs, String shape) {
        int index = paramIndex(param);
        if (index < 0 || Double.isNaN(target)) {
            return;
        }
        double clamped = Math.max(MIN[index], Math.min(MAX[index], target));
        Cmd cmd = new Cmd(index, clamped, Math.max(0, rampMs), shapeIndex(shape));
        if (id == null) {
            for (State s : states.values()) {
                s.queue.add(cmd);
            }
        } else {
            stateFor(id).queue.add(cmd);
        }
    }

    /** Ramps every parameter back to neutral. A null id applies to every known player. */
    public static void reset(String id, int rampMs) {
        Cmd cmd = new Cmd(-1, 0.0, Math.max(0, rampMs), LINEAR);
        if (id == null) {
            for (State s : states.values()) {
                s.queue.add(cmd);
            }
        } else {
            stateFor(id).queue.add(cmd);
        }
    }

    /** Forgets the state of a disposed player. */
    public static void remove(String id) {
        if (id != null) {
            states.remove(id);
        }
    }

    // ---- Biquad -------------------------------------------------------------

    private static final class Biquad {
        double b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
        final double[] z1 = new double[2];
        final double[] z2 = new double[2];

        void clear() {
            z1[0] = 0.0;
            z1[1] = 0.0;
            z2[0] = 0.0;
            z2[1] = 0.0;
        }

        void set(double nb0, double nb1, double nb2, double na0, double na1, double na2) {
            b0 = nb0 / na0;
            b1 = nb1 / na0;
            b2 = nb2 / na0;
            a1 = na1 / na0;
            a2 = na2 / na0;
        }

        /** Transposed direct form II. */
        double process(int ch, double x) {
            double y = b0 * x + z1[ch];
            z1[ch] = b1 * x - a1 * y + z2[ch];
            z2[ch] = b2 * x - a2 * y;
            return y;
        }

        void highPass(double hz, double fs) {
            double w0 = 2.0 * Math.PI * clampHz(hz, fs) / fs;
            double cos = Math.cos(w0);
            double alpha = Math.sin(w0) / (2.0 * BUTTERWORTH_Q);
            set((1.0 + cos) / 2.0, -(1.0 + cos), (1.0 + cos) / 2.0,
                    1.0 + alpha, -2.0 * cos, 1.0 - alpha);
        }

        void lowPass(double hz, double fs) {
            double w0 = 2.0 * Math.PI * clampHz(hz, fs) / fs;
            double cos = Math.cos(w0);
            double alpha = Math.sin(w0) / (2.0 * BUTTERWORTH_Q);
            set((1.0 - cos) / 2.0, 1.0 - cos, (1.0 - cos) / 2.0,
                    1.0 + alpha, -2.0 * cos, 1.0 - alpha);
        }

        /** RBJ low shelf, slope S = 1. */
        void lowShelf(double hz, double db, double fs) {
            double a = Math.pow(10.0, db / 40.0);
            double w0 = 2.0 * Math.PI * clampHz(hz, fs) / fs;
            double cos = Math.cos(w0);
            double sin = Math.sin(w0);
            double alpha = sin / 2.0 * Math.sqrt(2.0) /* S = 1 */;
            double twoSqrtAAlpha = 2.0 * Math.sqrt(a) * alpha;
            set(a * ((a + 1.0) - (a - 1.0) * cos + twoSqrtAAlpha),
                    2.0 * a * ((a - 1.0) - (a + 1.0) * cos),
                    a * ((a + 1.0) - (a - 1.0) * cos - twoSqrtAAlpha),
                    (a + 1.0) + (a - 1.0) * cos + twoSqrtAAlpha,
                    -2.0 * ((a - 1.0) + (a + 1.0) * cos),
                    (a + 1.0) + (a - 1.0) * cos - twoSqrtAAlpha);
        }

        private static double clampHz(double hz, double fs) {
            return Math.max(5.0, Math.min(hz, fs * 0.45));
        }
    }

    // ---- Processor ----------------------------------------------------------

    private final String playerId;
    private final State state;
    private final Biquad highPass = new Biquad();
    private final Biquad lowPass = new Biquad();
    private final Biquad lowShelf = new Biquad();
    private boolean hpOn;
    private boolean lpOn;
    private boolean shOn;
    private boolean filterDirty = true;
    private int coefCountdown;
    private int rampCount;

    private double sampleRate = 48000.0;
    private int channels = 2;
    private float[] delayBuf;
    private int delayFrames;
    private int writeFrame;
    private boolean echoActive;

    public MixFxProcessor(String playerId) {
        this.playerId = playerId;
        // A processor without an id (should not happen) gets a private state.
        this.state = playerId != null ? stateFor(playerId) : new State();
    }

    @Override
    protected AudioProcessor.AudioFormat onConfigure(AudioProcessor.AudioFormat inputAudioFormat)
            throws AudioProcessor.UnhandledAudioFormatException {
        if ((inputAudioFormat.channelCount != 1 && inputAudioFormat.channelCount != 2)
                || (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT
                        && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)) {
            // Inactive: the audio sink skips inactive processors.
            return AudioProcessor.AudioFormat.NOT_SET;
        }
        sampleRate = Math.max(1, inputAudioFormat.sampleRate);
        channels = inputAudioFormat.channelCount;
        delayBuf = null;
        delayFrames = 0;
        writeFrame = 0;
        echoActive = false;
        hpOn = false;
        lpOn = false;
        shOn = false;
        filterDirty = true;
        coefCountdown = 0;
        return inputAudioFormat;
    }

    @Override
    protected void onFlush() {
        // Parameter values and ramps are kept; only the audio history is dropped.
        highPass.clear();
        lowPass.clear();
        lowShelf.clear();
        if (delayBuf != null) {
            java.util.Arrays.fill(delayBuf, 0f);
        }
        writeFrame = 0;
        filterDirty = true;
        coefCountdown = 0;
    }

    @Override
    protected void onReset() {
        delayBuf = null;
        delayFrames = 0;
        echoActive = false;
        hpOn = false;
        lpOn = false;
        shOn = false;
    }

    private void startRamp(int p, double target, int rampMs, int shape) {
        State s = state;
        int samples = (int) Math.min(Integer.MAX_VALUE / 2, Math.round(rampMs * sampleRate / 1000.0));
        if (s.len[p] > 0) {
            rampCount--;
        }
        s.start[p] = s.cur[p];
        s.target[p] = target;
        s.shape[p] = shape;
        s.pos[p] = 0;
        if (p == ECHO_MS || samples < 1) {
            // Delay length is not ramped (that would bend pitch); applied at once.
            s.cur[p] = target;
            s.len[p] = 0;
        } else {
            s.len[p] = samples;
            rampCount++;
        }
        if (p >= LOW_CUT && p <= BASS_DB) {
            filterDirty = true;
            coefCountdown = 0;
        }
    }

    private void drainCommands() {
        // Recount: ramps may have been started by a previous processor instance.
        int active = 0;
        for (int p = 0; p < PARAM_COUNT; p++) {
            if (state.len[p] > 0) {
                active++;
            }
        }
        rampCount = active;
        Cmd cmd;
        while ((cmd = state.queue.poll()) != null) {
            if (cmd.param < 0) {
                for (int p = 0; p < ECHO_MS; p++) {
                    startRamp(p, NEUTRAL[p], cmd.rampMs, LINEAR);
                }
            } else {
                startRamp(cmd.param, cmd.target, cmd.rampMs, cmd.shape);
            }
        }
    }

    private static boolean logSpace(int p, int shape, double from, double to) {
        boolean wantsLog = p == LOW_CUT || p == HIGH_CUT || shape == EXP;
        return wantsLog && from > 0.0 && to > 0.0;
    }

    private void stepRamps() {
        State s = state;
        for (int p = 0; p < PARAM_COUNT; p++) {
            int len = s.len[p];
            if (len <= 0) {
                continue;
            }
            int pos = ++s.pos[p];
            if (p >= LOW_CUT && p <= BASS_DB) {
                filterDirty = true;
            }
            if (pos >= len) {
                s.cur[p] = s.target[p];
                s.len[p] = 0;
                s.pos[p] = 0;
                rampCount--;
                continue;
            }
            int shape = s.shape[p];
            if (shape == STEP) {
                continue; // hold the start value until the ramp time is over
            }
            double t = (double) pos / (double) len;
            if (shape == S_CURVE) {
                t = t * t * (3.0 - 2.0 * t);
            }
            double from = s.start[p];
            double to = s.target[p];
            if (logSpace(p, shape, from, to)) {
                s.cur[p] = from * Math.pow(to / from, t);
            } else {
                s.cur[p] = from + (to - from) * t;
            }
        }
    }

    private void updateCoefficients() {
        State s = state;
        boolean newHp = s.cur[LOW_CUT] > 20.5;
        boolean newLp = s.cur[HIGH_CUT] < 19990.0;
        boolean newSh = Math.abs(s.cur[BASS_DB]) > 0.01;
        if (newHp) {
            if (!hpOn) {
                highPass.clear();
            }
            highPass.highPass(s.cur[LOW_CUT], sampleRate);
        }
        if (newLp) {
            if (!lpOn) {
                lowPass.clear();
            }
            lowPass.lowPass(s.cur[HIGH_CUT], sampleRate);
        }
        if (newSh) {
            if (!shOn) {
                lowShelf.clear();
            }
            lowShelf.lowShelf(SHELF_HZ, s.cur[BASS_DB], sampleRate);
        }
        hpOn = newHp;
        lpOn = newLp;
        shOn = newSh;
        coefCountdown = COEF_INTERVAL;
        boolean ramping = s.len[LOW_CUT] > 0 || s.len[HIGH_CUT] > 0 || s.len[BASS_DB] > 0;
        filterDirty = ramping;
    }

    private boolean neutral() {
        State s = state;
        return rampCount <= 0
                && s.cur[GAIN] == 1.0
                && s.cur[LOW_CUT] <= 20.5
                && s.cur[HIGH_CUT] >= 19990.0
                && Math.abs(s.cur[BASS_DB]) <= 0.01
                && s.cur[ECHO_WET] <= 0.0005
                && !hpOn && !lpOn && !shOn;
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
        int position = inputBuffer.position();
        int limit = inputBuffer.limit();
        int size = limit - position;
        if (size <= 0) {
            return;
        }
        drainCommands();
        ByteBuffer output = replaceOutputBuffer(size);
        if (neutral()) {
            // Cheap path: nothing to do, plain copy.
            echoActive = false;
            output.put(inputBuffer);
            output.flip();
            return;
        }

        final State s = state;
        final boolean isFloat = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT;
        final int ch = channels;
        final int sampleBytes = isFloat ? 4 : 2;
        final int frameBytes = sampleBytes * ch;
        final int frames = size / frameBytes;
        final int maxDelayFrames = (int) (MAX_DELAY_SECONDS * sampleRate) + 1;

        int p = position;
        for (int i = 0; i < frames; i++) {
            if (rampCount > 0) {
                stepRamps();
            }
            if (filterDirty && --coefCountdown <= 0) {
                updateCoefficients();
            }
            final float gain = (float) s.cur[GAIN];
            final float wet = (float) s.cur[ECHO_WET];
            final boolean echo = wet > 0.0005f;
            int readFrame = 0;
            if (echo) {
                if (!echoActive || delayBuf == null) {
                    if (delayBuf == null || delayFrames != maxDelayFrames) {
                        delayBuf = new float[maxDelayFrames * ch];
                        delayFrames = maxDelayFrames;
                    } else {
                        java.util.Arrays.fill(delayBuf, 0f);
                    }
                    writeFrame = 0;
                }
                int delay = (int) Math.round(s.cur[ECHO_MS] * sampleRate / 1000.0);
                delay = Math.max(1, Math.min(delayFrames - 1, delay));
                readFrame = writeFrame - delay;
                if (readFrame < 0) {
                    readFrame += delayFrames;
                }
            }
            echoActive = echo;

            for (int c = 0; c < ch; c++) {
                double v;
                if (isFloat) {
                    v = inputBuffer.getFloat(p + c * 4);
                } else {
                    v = inputBuffer.getShort(p + c * 2) / 32768.0;
                }
                v *= gain;
                if (hpOn) {
                    v = highPass.process(c, v);
                }
                if (lpOn) {
                    v = lowPass.process(c, v);
                }
                if (shOn) {
                    v = lowShelf.process(c, v);
                }
                if (echo) {
                    int base = c;
                    float delayed = delayBuf[readFrame * ch + base];
                    delayBuf[writeFrame * ch + base] = (float) (v + FEEDBACK * delayed);
                    v += wet * delayed;
                }
                if (isFloat) {
                    output.putFloat((float) v);
                } else {
                    long q = Math.round(v * 32768.0);
                    if (q > 32767L) {
                        q = 32767L;
                    } else if (q < -32768L) {
                        q = -32768L;
                    }
                    output.putShort((short) q);
                }
            }
            if (echo) {
                writeFrame++;
                if (writeFrame >= delayFrames) {
                    writeFrame = 0;
                }
            }
            p += frameBytes;
        }
        // Copy any trailing partial frame unchanged (should not happen).
        while (p < limit) {
            output.put(inputBuffer.get(p));
            p++;
        }
        inputBuffer.position(limit);
        output.flip();
    }
}
