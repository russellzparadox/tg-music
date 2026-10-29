package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;
import java.util.ArrayList;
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
 *
 * v3 (docs/AUTOMIX_NATIVE_V3.md): commands may carry a content time (media
 * position of this player, microseconds) and then start on the frame that has
 * that time, using the {@link MixTimedAudioSink.Timebase}; generated DJ sounds
 * (riser, swell, impact, downlifter) are mixed in after the effect chain; and
 * a frame shift inserts silence / drops input frames for alignment.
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
    /** Equal-power halves: sin(t*pi/2) and 1 - cos(t*pi/2). */
    static final int EQ_IN = 4;
    static final int EQ_OUT = 5;

    private static final double[] NEUTRAL = {1.0, 20.0, 20000.0, 0.0, 0.0, 400.0};
    private static final double[] MIN = {0.0, 20.0, 500.0, -40.0, 0.0, 1.0};
    private static final double[] MAX = {1.0, 2000.0, 20000.0, 3.0, 0.6, 2000.0};

    private static final int COEF_INTERVAL = 32;
    private static final double FEEDBACK = 0.45;
    // While the echo is on, the dry signal gives up this share of the wet
    // level, so dry and echo tails do not stack up to full scale.
    private static final double ECHO_DRY_SCALE = 0.35;
    // Output peaks above this (about -0.2 dBFS) are logged, at most once a second.
    private static final double PEAK_LOG_LEVEL = 0.98;
    private static final long PEAK_LOG_INTERVAL_NANOS = 1_000_000_000L;
    private long lastPeakLogNanos;
    private static final double MAX_DELAY_SECONDS = 2.0;
    private static final double SHELF_HZ = 150.0;
    private static final double BUTTERWORTH_Q = 0.70710678118654752;

    /** Content time meaning "now" (no schedule). */
    static final long NOW = Long.MIN_VALUE;

    // Generated sound kinds.
    static final int SFX_RISER = 0;
    static final int SFX_SWELL = 1;
    static final int SFX_IMPACT = 2;
    static final int SFX_DOWNLIFTER = 3;
    private static final int MAX_VOICES = 4;
    private static final double MAX_SHIFT_MS = 10000.0;
    /** How long a reset-for-next-song stays armed. */
    private static final long SNAP_WINDOW_NANOS = 10_000_000_000L;

    /**
     * A queued command. PARAM: ramp of one parameter (param, target, rampMs,
     * shape). RESET: all parameters to neutral over rampMs. CLEAR: drop pending
     * timed commands and sounds. SFX: param = kind, rampMs = length in ms,
     * target = gain. SHIFT: target = ms.
     */
    private static final class Cmd {
        static final int PARAM = 0;
        static final int RESET = 1;
        static final int CLEAR = 2;
        static final int SFX = 3;
        static final int SHIFT = 4;

        final int type;
        final int param;
        final double target;
        final int rampMs;
        final int shape;
        final long atUs;

        Cmd(int type, int param, double target, int rampMs, int shape, long atUs) {
            this.type = type;
            this.param = param;
            this.target = target;
            this.rampMs = rampMs;
            this.shape = shape;
            this.atUs = atUs;
        }
    }

    /** Parameter state of one player id. */
    static final class State {
        final ConcurrentLinkedQueue<Cmd> queue = new ConcurrentLinkedQueue<>();
        /**
         * Set by a reset sent because the song is about to be replaced: until
         * this System.nanoTime() deadline, the next stream (re)start of the
         * player snaps every parameter to neutral instead of letting the reset
         * ramp run over the first buffers of the next song. 0 = not requested.
         */
        volatile long snapDeadlineNanos = 0L;
        /**
         * False when the current stream format is one the effects cannot run on
         * (for example 5.1): the processor is then inactive and nothing is cut
         * or faded. Written on the playback thread when the format is set.
         */
        volatile boolean fxSupported = true;
        // Below: touched on the playback thread only.
        final double[] cur = NEUTRAL.clone();
        final double[] start = NEUTRAL.clone();
        final double[] target = NEUTRAL.clone();
        final int[] pos = new int[PARAM_COUNT];
        final int[] len = new int[PARAM_COUNT];
        final int[] shape = new int[PARAM_COUNT];
        /** Timed commands (and sounds) waiting for their content time, sorted by atUs. */
        final ArrayList<Cmd> pending = new ArrayList<>();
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
        if ("eqIn".equals(name)) {
            return EQ_IN;
        }
        if ("eqOut".equals(name)) {
            return EQ_OUT;
        }
        return LINEAR;
    }

    private static void enqueue(String id, Cmd cmd) {
        if (id == null) {
            for (State s : states.values()) {
                s.queue.add(cmd);
            }
        } else {
            stateFor(id).queue.add(cmd);
        }
    }

    /**
     * Like {@link #enqueue}, but never creates state: a command for a player
     * that was already disposed is dropped instead of leaving an orphan entry.
     */
    private static void enqueueIfPresent(String id, Cmd cmd) {
        if (id == null) {
            for (State s : states.values()) {
                s.queue.add(cmd);
            }
        } else {
            State s = states.get(id);
            if (s != null) {
                s.queue.add(cmd);
            }
        }
    }

    /**
     * Ramps one parameter of the player with the given id. A null id applies to
     * every known player. Unknown parameters are ignored.
     */
    public static void automate(String id, String param, double target, int rampMs, String shape) {
        automate(id, param, target, rampMs, shape, NOW);
    }

    /** Same, starting at the content time atUs of that player (NOW = immediately). */
    public static void automate(String id, String param, double target, int rampMs, String shape,
            long atUs) {
        int index = paramIndex(param);
        if (index < 0 || Double.isNaN(target)) {
            return;
        }
        double clamped = Math.max(MIN[index], Math.min(MAX[index], target));
        enqueue(id, new Cmd(Cmd.PARAM, index, clamped, Math.max(0, rampMs), shapeIndex(shape), atUs));
    }

    /**
     * Ramps every parameter back to neutral and drops pending timed commands
     * and sounds (active sounds fade out). A null id applies to every known player.
     */
    public static void reset(String id, int rampMs) {
        enqueue(id, new Cmd(Cmd.RESET, -1, 0.0, Math.max(0, rampMs), LINEAR, NOW));
    }

    /**
     * Same as {@link #reset(String, int)}, and when {@code atNextStream} is set
     * the player is about to load another song: its parameters jump to neutral
     * the moment the old stream is torn down (sink flush / configure), so the
     * ramp does not run over the first buffers of the new song (which would
     * start it faded, filtered or with echo). Not for a hand-off, which keeps
     * the state across the load on purpose.
     */
    public static void reset(String id, int rampMs, boolean atNextStream) {
        reset(id, rampMs);
        if (!atNextStream) {
            return;
        }
        long deadline = System.nanoTime() + SNAP_WINDOW_NANOS;
        if (id == null) {
            for (State s : states.values()) {
                s.snapDeadlineNanos = deadline;
            }
        } else {
            stateFor(id).snapDeadlineNanos = deadline;
        }
    }

    /** Drops pending timed commands and sounds; parameter values stay as they are. */
    public static void clear(String id) {
        enqueueIfPresent(id, new Cmd(Cmd.CLEAR, -1, 0.0, 0, LINEAR, NOW));
    }

    /** Starts a generated sound at content time atUs (NOW = immediately). */
    public static void sfx(String id, String kind, long atUs, double lengthMs, double gain) {
        int k = sfxKind(kind);
        if (k < 0 || Double.isNaN(lengthMs) || Double.isNaN(gain) || lengthMs < 1.0) {
            return;
        }
        int len = (int) Math.min(600000.0, lengthMs);
        double g = Math.max(0.0, Math.min(1.0, gain));
        enqueue(id, new Cmd(Cmd.SFX, k, g, len, LINEAR, atUs));
    }

    /** Delays (ms > 0) or advances (ms < 0) the song by whole frames, at the next buffer. */
    public static void shift(String id, double ms) {
        if (Double.isNaN(ms) || ms == 0.0) {
            return;
        }
        enqueueIfPresent(id, new Cmd(Cmd.SHIFT, -1, ms, 0, LINEAR, NOW));
    }

    static int sfxKind(String name) {
        if (name == null) {
            return -1;
        }
        switch (name) {
            case "riser":
                return SFX_RISER;
            case "swell":
                return SFX_SWELL;
            case "impact":
                return SFX_IMPACT;
            case "downlifter":
                return SFX_DOWNLIFTER;
            default:
                return -1;
        }
    }

    /**
     * Whether the effects can run on the current stream format of player [id].
     * True when the player has no format yet (unknown, so not reported as a
     * failure).
     */
    public static boolean fxSupported(String id) {
        State s = id == null ? null : states.get(id);
        return s == null || s.fxSupported;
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

        /** RBJ band-pass, constant 0 dB peak gain. */
        void bandPass(double hz, double q, double fs) {
            double w0 = 2.0 * Math.PI * clampHz(hz, fs) / fs;
            double cos = Math.cos(w0);
            double alpha = Math.sin(w0) / (2.0 * q);
            set(alpha, 0.0, -alpha, 1.0 + alpha, -2.0 * cos, 1.0 - alpha);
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

    // ---- Generated sounds ---------------------------------------------------

    private static final double TWO_PI = 2.0 * Math.PI;

    /**
     * One synthesised DJ sound. Envelopes and filter sweeps are evaluated every
     * {@link #COEF_INTERVAL} frames and interpolated linearly in between; noise
     * is a xorshift32 generator per channel (and per noise layer).
     */
    private static final class Voice {
        boolean active;
        int kind;
        long seq;
        long pos;       // frames into the sound (content position)
        long played;    // frames rendered since this voice started (for the attack)
        long len;
        double gain;
        double sr;
        double attackFrames = 1.0;
        double attack0Frames = 1.0;
        double attack1Frames = 1.0;
        double releaseFrames = 1.0;
        int fadeLeft;
        int fadeTotal;
        int ctl;
        double phase;
        double freq;
        double comp = 1.0;
        final double[] env = new double[3];
        final double[] envStep = new double[3];
        final int[] rng = new int[4];
        // Filters, index = channel * 2 + layer (a private instance per channel).
        final Biquad[] f = new Biquad[4];
        double outL;
        double outR;

        Voice() {
            for (int i = 0; i < f.length; i++) {
                f[i] = new Biquad();
            }
        }

        private double noise(int i) {
            int x = rng[i];
            x ^= x << 13;
            x ^= x >>> 17;
            x ^= x << 5;
            rng[i] = x;
            return x * (1.0 / 2147483648.0);
        }

        private double frames(double ms) {
            return Math.max(1.0, ms * sr / 1000.0);
        }

        void start(int kind, long len, double gain, double sr, long skip, long seq, int seed) {
            this.active = true;
            this.kind = kind;
            this.len = len;
            this.gain = gain;
            this.sr = sr;
            this.seq = seq;
            this.pos = skip;
            this.played = 0;
            this.fadeLeft = 0;
            this.fadeTotal = 0;
            this.phase = 0.0;
            this.freq = 0.0;
            this.comp = 1.0;
            for (int i = 0; i < rng.length; i++) {
                rng[i] = (seed ^ (0x9E3779B9 * (i + 1))) | 1;
            }
            for (int i = 0; i < f.length; i++) {
                f[i].clear();
            }
            switch (kind) {
                case SFX_RISER:
                    attackFrames = frames(3.0);
                    releaseFrames = frames(4.0);
                    break;
                case SFX_SWELL:
                    attackFrames = frames(3.0);
                    releaseFrames = frames(3.0);
                    for (int c = 0; c < 2; c++) {
                        f[c * 2].highPass(5000.0, sr);
                        f[c * 2 + 1].lowPass(14000.0, sr);
                    }
                    break;
                case SFX_IMPACT:
                    // The layers have their own (shorter) attacks; see render().
                    attackFrames = 1.0;
                    attack0Frames = frames(2.0);
                    attack1Frames = frames(1.0);
                    releaseFrames = frames(30.0);
                    for (int c = 0; c < 2; c++) {
                        f[c * 2].highPass(3500.0, sr);
                        f[c * 2 + 1].lowPass(1200.0, sr);
                    }
                    break;
                default:
                    attackFrames = frames(5.0);
                    releaseFrames = frames(3.0);
                    break;
            }
            for (int i = 0; i < 3; i++) {
                env[i] = layerAmp(i, pos);
            }
            control();
            ctl = COEF_INTERVAL;
        }

        /** Amplitude of one layer at a content position, without attack/release edges. */
        private double layerAmp(int layer, long at) {
            double t = Math.min(1.0, Math.max(0.0, (double) at / (double) len));
            switch (kind) {
                case SFX_RISER:
                    return Math.pow(t, 2.2);
                case SFX_SWELL:
                    return (Math.exp(4.0 * t) - 1.0) / (Math.exp(4.0) - 1.0);
                case SFX_IMPACT: {
                    double ts = (double) at / sr;
                    if (layer == 0) {
                        return 0.55 * Math.exp(-ts / 0.45);
                    } else if (layer == 1) {
                        return 0.16 * Math.exp(-ts / 0.7);
                    }
                    return 0.30 * Math.exp(-ts / 0.035);
                }
                default:
                    return Math.pow(1.0 - t, 1.5);
            }
        }

        /** Control-rate update: sweeps, pitch and the envelope slopes. */
        private void control() {
            double t = Math.min(1.0, (double) pos / (double) len);
            double nyq = sr * 0.5;
            switch (kind) {
                case SFX_RISER: {
                    double fc = 300.0 * Math.pow(30.0, t); // 300 Hz -> 9 kHz
                    f[0].bandPass(fc, 1.5, sr);
                    f[2].bandPass(fc, 1.5, sr);
                    // Rough constant-power compensation of the narrow band.
                    comp = Math.min(4.0, Math.sqrt(nyq / (1.0471975512 * fc)));
                    freq = 220.0 * Math.pow(4.0, t); // 220 Hz -> 880 Hz
                    break;
                }
                case SFX_IMPACT: {
                    double ts = (double) pos / sr;
                    freq = 72.0 * Math.pow(0.5, Math.min(ts, 0.35) / 0.35); // 72 -> 36 Hz
                    break;
                }
                case SFX_DOWNLIFTER: {
                    double fc = 9000.0 * Math.pow(250.0 / 9000.0, t);
                    f[0].lowPass(fc, sr);
                    f[2].lowPass(fc, sr);
                    comp = Math.min(3.0, Math.sqrt(nyq / Math.max(fc, 1.0)));
                    break;
                }
                default:
                    break;
            }
            long next = pos + COEF_INTERVAL;
            int layers = kind == SFX_IMPACT ? 3 : 1;
            for (int i = 0; i < layers; i++) {
                envStep[i] = (layerAmp(i, next) - env[i]) / COEF_INTERVAL;
            }
        }

        /** Renders one frame into outL / outR and advances. */
        void render() {
            if (ctl <= 0) {
                control();
                ctl = COEF_INTERVAL;
            }
            ctl--;
            double edge = Math.min(1.0, (double) played / attackFrames)
                    * Math.max(0.0, Math.min(1.0, (double) (len - pos - 1) / releaseFrames));
            double fade = 1.0;
            if (fadeTotal > 0) {
                fade = (double) fadeLeft / (double) fadeTotal;
                fadeLeft--;
            }
            double amp = edge * fade * gain;
            double l;
            double r;
            switch (kind) {
                case SFX_RISER: {
                    double sv = Math.sin(phase);
                    phase += TWO_PI * freq / sr;
                    if (phase > TWO_PI) {
                        phase -= TWO_PI;
                    }
                    double a = amp * 0.30 * env[0];
                    double nl = f[0].process(0, noise(0)) * comp;
                    double nr = f[2].process(0, noise(2)) * comp;
                    l = a * (0.55 * nl + 0.25 * sv);
                    r = a * (0.55 * nr + 0.25 * sv);
                    break;
                }
                case SFX_SWELL: {
                    double a = amp * 0.25 * env[0];
                    l = a * f[1].process(0, f[0].process(0, noise(0)));
                    r = a * f[3].process(0, f[2].process(0, noise(2)));
                    break;
                }
                case SFX_IMPACT: {
                    double sv = Math.sin(phase);
                    phase += TWO_PI * freq / sr;
                    if (phase > TWO_PI) {
                        phase -= TWO_PI;
                    }
                    double sub = sv * env[0] * Math.min(1.0, (double) played / attack0Frames);
                    double a1 = Math.min(1.0, (double) played / attack1Frames);
                    double crashL = f[0].process(0, noise(0)) * env[1] * a1;
                    double crashR = f[2].process(0, noise(2)) * env[1] * a1;
                    double thumpL = f[1].process(0, noise(1)) * 3.0 * env[2] * a1;
                    double thumpR = f[3].process(0, noise(3)) * 3.0 * env[2] * a1;
                    l = amp * (sub + crashL + thumpL);
                    r = amp * (sub + crashR + thumpR);
                    break;
                }
                default: {
                    double a = amp * 0.25 * env[0] * 0.55 * comp;
                    l = a * f[0].process(0, noise(0));
                    r = a * f[2].process(0, noise(2));
                    break;
                }
            }
            outL = l;
            outR = r;
            int layers = kind == SFX_IMPACT ? 3 : 1;
            for (int i = 0; i < layers; i++) {
                env[i] += envStep[i];
            }
            pos++;
            played++;
            if (pos >= len || (fadeTotal > 0 && fadeLeft <= 0)) {
                active = false;
            }
        }
    }

    // ---- Processor ----------------------------------------------------------

    private static final int NO_DUE = Integer.MAX_VALUE;

    private final String playerId;
    private final State state;
    private final MixTimedAudioSink.Timebase timebase;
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

    // Content time: input frames since the last flush / configure.
    private long framesSinceFlush;

    // Generated sounds.
    private final Voice[] voices = new Voice[MAX_VOICES];
    private int voiceCount;
    private long voiceSeq;
    private double mixL;
    private double mixR;

    // Frame shift still to apply (frames).
    private int pendingSilenceFrames;
    private int pendingDropFrames;

    public MixFxProcessor(String playerId) {
        this.playerId = playerId;
        // A processor without an id (should not happen) gets a private state.
        this.state = playerId != null ? stateFor(playerId) : new State();
        this.timebase = MixTimedAudioSink.timebaseFor(playerId);
        for (int i = 0; i < voices.length; i++) {
            voices[i] = new Voice();
        }
    }

    private static boolean supported(AudioProcessor.AudioFormat f) {
        return (f.channelCount == 1 || f.channelCount == 2)
                && (f.encoding == C.ENCODING_PCM_16BIT || f.encoding == C.ENCODING_PCM_FLOAT);
    }

    /**
     * Only decides whether this processor is active. The sample rate and channel
     * count are NOT taken here: the sink may configure a new format while audio
     * of the previous one is still draining through this same instance, and
     * {@link #queueInput} must keep using the format of the buffer it gets (the
     * input format only changes in flush()). They are adopted in
     * {@link #onFlush}.
     */
    @Override
    protected AudioProcessor.AudioFormat onConfigure(AudioProcessor.AudioFormat inputAudioFormat)
            throws AudioProcessor.UnhandledAudioFormatException {
        state.fxSupported = supported(inputAudioFormat);
        if (!state.fxSupported) {
            // Inactive: the audio sink skips inactive processors.
            return AudioProcessor.AudioFormat.NOT_SET;
        }
        // A new stream (or format) is being set up: sounds of the old one end,
        // and a reset sent for the song change takes effect now.
        for (Voice v : voices) {
            v.active = false;
        }
        voiceCount = 0;
        if (timebase.needsBase) {
            streamRestarted();
        }
        return inputAudioFormat;
    }

    /** The stream was torn down or reconfigured (not a mid-stream re-flush). */
    private void streamRestarted() {
        pendingSilenceFrames = 0;
        pendingDropFrames = 0;
        // Shifts still queued were meant for the old stream: they would drop or
        // pad the first frames of the next song.
        for (java.util.Iterator<Cmd> it = state.queue.iterator(); it.hasNext(); ) {
            if (it.next().type == Cmd.SHIFT) {
                it.remove();
            }
        }
        long deadline = state.snapDeadlineNanos;
        if (deadline != 0L) {
            state.snapDeadlineNanos = 0L;
            if (System.nanoTime() - deadline < 0L) {
                snapToNeutral();
            }
        }
    }

    /**
     * Every parameter to neutral at once; drops pending timed commands, sounds
     * and the commands still queued (they were sent for the song that just
     * ended, and applying them now would start the next one faded or filtered).
     */
    private void snapToNeutral() {
        State s = state;
        s.queue.clear();
        for (int p = 0; p < PARAM_COUNT; p++) {
            s.cur[p] = NEUTRAL[p];
            s.start[p] = NEUTRAL[p];
            s.target[p] = NEUTRAL[p];
            s.pos[p] = 0;
            s.len[p] = 0;
        }
        rampCount = 0;
        s.pending.clear();
        for (Voice v : voices) {
            v.active = false;
        }
        voiceCount = 0;
        hpOn = false;
        lpOn = false;
        shOn = false;
        echoActive = false;
        filterDirty = true;
        coefCountdown = 0;
    }

    @Override
    protected void onFlush() {
        // The input format is final from here on: adopt it. A different sample
        // rate or channel count invalidates everything that depends on it.
        AudioProcessor.AudioFormat f = inputAudioFormat;
        // The media3 sink also flushes this pipeline in the middle of a stream
        // (every speed change, for the deck's drift nudges). Then the audio
        // history (filters, echo line) must survive, or each nudge clicks.
        boolean keepHistory = false;
        if (supported(f)) {
            boolean changed = f.sampleRate != (int) sampleRate || f.channelCount != channels;
            keepHistory = !changed && !timebase.needsBase;
            sampleRate = Math.max(1, f.sampleRate);
            channels = f.channelCount;
            if (changed) {
                delayBuf = null;
                delayFrames = 0;
                writeFrame = 0;
                for (Voice v : voices) {
                    v.active = false;
                }
                voiceCount = 0;
                hpOn = false;
                lpOn = false;
                shOn = false;
                pendingSilenceFrames = 0;
                pendingDropFrames = 0;
            }
        }
        // Parameter values and ramps are kept; the audio history is dropped
        // unless this is a mid-stream flush of the same format.
        if (!keepHistory) {
            highPass.clear();
            lowPass.clear();
            lowShelf.clear();
            if (delayBuf != null) {
                java.util.Arrays.fill(delayBuf, 0f);
            }
            writeFrame = 0;
        }
        filterDirty = true;
        coefCountdown = 0;
        // Pending timed commands survive; the content clock restarts.
        framesSinceFlush = 0;
        timebase.onProcessorFlush();
        if (timebase.needsBase) {
            // The sink itself was flushed (seek, new song): an unapplied shift is void.
            streamRestarted();
        }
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

    private void startRamp(int p, double target, int rampMs, int shape, int lateSamples) {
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
        } else if (lateSamples >= samples) {
            // Started so late that the ramp is already over.
            s.cur[p] = target;
            s.len[p] = 0;
        } else {
            s.len[p] = samples;
            rampCount++;
            if (lateSamples > 0) {
                // Started late: continue as if it had begun on time.
                s.pos[p] = lateSamples;
                evalRamp(p);
            }
        }
        if (p >= LOW_CUT && p <= BASS_DB) {
            filterDirty = true;
            coefCountdown = 0;
        }
    }

    /** Sets cur[p] from the position of its running ramp. */
    private void evalRamp(int p) {
        State s = state;
        int shape = s.shape[p];
        if (shape == STEP) {
            return; // hold the start value until the ramp time is over
        }
        double t = (double) s.pos[p] / (double) s.len[p];
        if (shape == S_CURVE) {
            t = t * t * (3.0 - 2.0 * t);
        } else if (shape == EQ_IN) {
            t = Math.sin(t * Math.PI / 2.0);
        } else if (shape == EQ_OUT) {
            t = 1.0 - Math.cos(t * Math.PI / 2.0);
        }
        double from = s.start[p];
        double to = s.target[p];
        if (logSpace(p, shape, from, to)) {
            s.cur[p] = from * Math.pow(to / from, t);
        } else {
            s.cur[p] = from + (to - from) * t;
        }
    }

    private void insertPending(Cmd cmd) {
        ArrayList<Cmd> list = state.pending;
        int idx = list.size();
        while (idx > 0 && list.get(idx - 1).atUs > cmd.atUs) {
            idx--;
        }
        list.add(idx, cmd);
    }

    private void startVoice(int kind, int lengthMs, double gain, long lateFrames) {
        long len = Math.max(1L, Math.round(lengthMs * sampleRate / 1000.0));
        if (lateFrames >= len) {
            return;
        }
        Voice slot = null;
        for (Voice v : voices) {
            if (!v.active) {
                slot = v;
                break;
            }
        }
        if (slot == null) {
            // Drop the oldest.
            slot = voices[0];
            for (Voice v : voices) {
                if (v.seq < slot.seq) {
                    slot = v;
                }
            }
        }
        voiceSeq++;
        int seed = (int) (voiceSeq * 0x2545F491L) ^ 0x1234567;
        slot.start(kind, len, gain, sampleRate, lateFrames, voiceSeq, seed);
        int n = 0;
        for (Voice v : voices) {
            if (v.active) {
                n++;
            }
        }
        voiceCount = n;
    }

    private void fadeVoices(int ms) {
        int frames = Math.max(1, (int) Math.round(ms * sampleRate / 1000.0));
        for (Voice v : voices) {
            if (v.active && v.fadeTotal == 0) {
                v.fadeTotal = frames;
                v.fadeLeft = frames;
            }
        }
    }

    private void applyShift(double ms) {
        double c = Math.max(-MAX_SHIFT_MS, Math.min(MAX_SHIFT_MS, ms));
        long frames = Math.round(Math.abs(c) * sampleRate / 1000.0);
        if (frames <= 0) {
            return;
        }
        long us = Math.round(frames * 1.0e6 / sampleRate);
        if (c > 0) {
            pendingSilenceFrames += (int) frames;
            timebase.insertedUs += us; // single writer: the playback thread
        } else {
            pendingDropFrames += (int) frames;
            timebase.droppedUs += us;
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
            switch (cmd.type) {
                case Cmd.PARAM:
                    if (cmd.atUs == NOW) {
                        startRamp(cmd.param, cmd.target, cmd.rampMs, cmd.shape, 0);
                    } else {
                        insertPending(cmd);
                    }
                    break;
                case Cmd.RESET:
                    state.pending.clear();
                    fadeVoices(Math.max(cmd.rampMs, 10));
                    for (int p = 0; p < ECHO_MS; p++) {
                        startRamp(p, NEUTRAL[p], cmd.rampMs, LINEAR, 0);
                    }
                    break;
                case Cmd.CLEAR:
                    state.pending.clear();
                    fadeVoices(15);
                    break;
                case Cmd.SFX:
                    if (cmd.atUs == NOW) {
                        startVoice(cmd.param, cmd.rampMs, cmd.target, 0);
                    } else {
                        insertPending(cmd);
                    }
                    break;
                case Cmd.SHIFT:
                    applyShift(cmd.target);
                    break;
                default:
                    break;
            }
        }
    }

    /**
     * Index of the first frame of this buffer at which the earliest pending
     * command is due, or NO_DUE (none, content time unknown, or not in this
     * buffer). An index of 0 also covers commands that are already late.
     */
    private int findDueIndex(long baseUs, long fsf0, int frames) {
        if (state.pending.isEmpty() || baseUs == MixTimedAudioSink.Timebase.UNKNOWN) {
            return NO_DUE;
        }
        long at = state.pending.get(0).atUs;
        double needed = Math.ceil((double) (at - baseUs) * sampleRate / 1.0e6) - (double) fsf0;
        if (needed <= 0.0) {
            return 0;
        }
        if (needed >= (double) frames) {
            return NO_DUE;
        }
        return (int) needed;
    }

    /** Starts every pending command that is due at the frame with this index since the flush. */
    private void startDue(long baseUs, long frameIndex) {
        ArrayList<Cmd> list = state.pending;
        long now = baseUs + Math.round((double) frameIndex * 1.0e6 / sampleRate);
        boolean first = true; // the caller found the first one due (rounding)
        while (!list.isEmpty()) {
            Cmd c = list.get(0);
            if (!first && c.atUs > now) {
                break;
            }
            first = false;
            list.remove(0);
            long lateUs = now - c.atUs;
            long late = lateUs > 0 ? Math.round(lateUs * sampleRate / 1.0e6) : 0L;
            if (c.type == Cmd.PARAM) {
                startRamp(c.param, c.target, c.rampMs, c.shape, (int) Math.min(Integer.MAX_VALUE, late));
            } else if (c.type == Cmd.SFX) {
                startVoice(c.param, c.rampMs, c.target, late);
            }
        }
    }

    /** Renders all active voices for one frame into mixL / mixR; returns how many remain active. */
    private int mixVoices() {
        double l = 0.0;
        double r = 0.0;
        int n = 0;
        for (int k = 0; k < MAX_VOICES; k++) {
            Voice v = voices[k];
            if (!v.active) {
                continue;
            }
            v.render();
            l += v.outL;
            r += v.outR;
            if (v.active) {
                n++;
            }
        }
        mixL = l;
        mixR = r;
        return n;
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
            evalRamp(p);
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

        final State s = state;
        final boolean isFloat = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT;
        final int ch = channels;
        final int sampleBytes = isFloat ? 4 : 2;
        final int frameBytes = sampleBytes * ch;
        final int frames = size / frameBytes;
        final int maxDelayFrames = (int) (MAX_DELAY_SECONDS * sampleRate) + 1;

        // Content time of the first frame of this buffer: baseUs + fsf0 frames.
        final long baseUs = timebase.baseUs;
        final long fsf0 = framesSinceFlush;
        int dueIndex = findDueIndex(baseUs, fsf0, frames);
        final int silenceFrames = pendingSilenceFrames;
        pendingSilenceFrames = 0;
        final int dropFrames = Math.min(pendingDropFrames, frames);
        pendingDropFrames -= dropFrames;

        ByteBuffer output = replaceOutputBuffer(size + silenceFrames * frameBytes);
        if (silenceFrames == 0 && dropFrames == 0 && dueIndex == NO_DUE && voiceCount == 0
                && neutral()) {
            // Cheap path: nothing to do, plain copy.
            echoActive = false;
            output.put(inputBuffer);
            output.flip();
            framesSinceFlush = fsf0 + frames;
            return;
        }

        // Frame shift, part 1: silence before this buffer's audio. It bypasses
        // all processing.
        for (int k = silenceFrames * frameBytes; k > 0; k--) {
            output.put((byte) 0);
        }

        int p = position;
        double bufferPeak = 0.0;
        for (int i = 0; i < frames; i++) {
            if (i < dropFrames) {
                // Frame shift, part 2: dropped input still counts as content.
                p += frameBytes;
                continue;
            }
            if (i >= dueIndex) {
                startDue(baseUs, fsf0 + i);
                dueIndex = findDueIndex(baseUs, fsf0, frames);
            }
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

            // Generated sounds: after gain, filters and echo, so the song's
            // automation does not touch them.
            final boolean voiced = voiceCount > 0;
            if (voiced) {
                voiceCount = mixVoices();
            }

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
                    v = v * (1.0 - ECHO_DRY_SCALE * wet) + wet * delayed;
                }
                if (voiced) {
                    v += c == 0 ? mixL : mixR;
                }
                if (echo || voiced) {
                    double a = Math.abs(v);
                    if (a > 0.9) {
                        // Soft knee above 0.9: the output stays under full scale.
                        v = Math.copySign(0.9 + 0.1 * Math.tanh((a - 0.9) / 0.1), v);
                    }
                }
                double level = Math.abs(v);
                if (level > bufferPeak) {
                    bufferPeak = level;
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
        if (bufferPeak > PEAK_LOG_LEVEL) {
            long now = System.nanoTime();
            if (now - lastPeakLogNanos > PEAK_LOG_INTERVAL_NANOS) {
                lastPeakLogNanos = now;
                android.util.Log.w("MixFx", "output peak " + bufferPeak
                        + " (" + (20.0 * Math.log10(bufferPeak)) + " dBFS)");
            }
        }
        framesSinceFlush = fsf0 + frames;
        // Copy any trailing partial frame unchanged (should not happen).
        while (p < limit) {
            output.put(inputBuffer.get(p));
            p++;
        }
        inputBuffer.position(limit);
        output.flip();
    }
}
