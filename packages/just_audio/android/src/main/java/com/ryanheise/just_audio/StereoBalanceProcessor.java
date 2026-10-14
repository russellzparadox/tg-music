package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;

/**
 * Stereo balance (pan) processor. Handles 16-bit PCM and float PCM stereo;
 * any other format is left inactive, so it passes through untouched.
 *
 * The balance goes from -1 (left only) to 1 (right only). The channel on the
 * side opposite to the balance is attenuated linearly, the other one is left
 * at unity gain. Changes are slewed per sample to avoid zipper noise/clicks.
 *
 * Each player owns one processor instance (processors are stateful), while the
 * target balance is a process-wide value so that the Dart side can set it
 * without knowing which player is active.
 */
public class StereoBalanceProcessor extends BaseAudioProcessor {
    private static volatile float globalBalance = 0f;

    /** Sets the target balance (-1..1) for every processor instance. */
    public static void setGlobalBalance(double balance) {
        if (Double.isNaN(balance)) {
            balance = 0.0;
        }
        globalBalance = (float) Math.max(-1.0, Math.min(1.0, balance));
    }

    public static float getGlobalBalance() {
        return globalBalance;
    }

    /** Seconds the balance takes to travel one unit (half of the full -1..1 range). */
    private static final float SLEW_SECONDS_PER_UNIT = 0.012f;

    private float current = globalBalance;
    private float maxStep = 1f;

    @Override
    protected AudioProcessor.AudioFormat onConfigure(AudioProcessor.AudioFormat inputAudioFormat)
            throws AudioProcessor.UnhandledAudioFormatException {
        if (inputAudioFormat.channelCount != 2
                || (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT
                        && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)) {
            // Inactive: the audio sink skips inactive processors.
            return AudioProcessor.AudioFormat.NOT_SET;
        }
        maxStep = 1f / Math.max(1f, SLEW_SECONDS_PER_UNIT * inputAudioFormat.sampleRate);
        return inputAudioFormat;
    }

    @Override
    protected void onFlush() {
        // Jump straight to the target after a seek/track change.
        current = globalBalance;
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
        int position = inputBuffer.position();
        int limit = inputBuffer.limit();
        int size = limit - position;
        if (size <= 0) {
            return;
        }
        ByteBuffer output = replaceOutputBuffer(size);
        final float target = globalBalance;
        final boolean isFloat = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT;
        final int frameBytes = isFloat ? 8 : 4;
        final int frames = size / frameBytes;

        float balance = current;
        int p = position;
        for (int i = 0; i < frames; i++) {
            if (balance != target) {
                float diff = target - balance;
                if (diff > maxStep) {
                    balance += maxStep;
                } else if (diff < -maxStep) {
                    balance -= maxStep;
                } else {
                    balance = target;
                }
            }
            float leftGain = balance > 0f ? 1f - balance : 1f;
            float rightGain = balance < 0f ? 1f + balance : 1f;
            if (isFloat) {
                float l = inputBuffer.getFloat(p);
                float r = inputBuffer.getFloat(p + 4);
                output.putFloat(l * leftGain);
                output.putFloat(r * rightGain);
            } else {
                short l = inputBuffer.getShort(p);
                short r = inputBuffer.getShort(p + 2);
                output.putShort((short) Math.round(l * leftGain));
                output.putShort((short) Math.round(r * rightGain));
            }
            p += frameBytes;
        }
        current = balance;
        // Copy any trailing partial frame unchanged (should not happen).
        while (p < limit) {
            output.put(inputBuffer.get(p));
            p++;
        }
        inputBuffer.position(limit);
        output.flip();
    }
}
