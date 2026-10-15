package com.ryanheise.just_audio;

import android.content.Context;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.FlutterEngine.EngineLifecycleListener;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;
import java.util.List;
import java.util.Map;

/**
 * JustAudioPlugin
 */
public class JustAudioPlugin implements FlutterPlugin {
    private MethodChannel channel;
    private MethodChannel balanceChannel;
    private MethodChannel mixFxChannel;
    private MainMethodCallHandler methodCallHandler;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        Context applicationContext = binding.getApplicationContext();
        BinaryMessenger messenger = binding.getBinaryMessenger();
        methodCallHandler = new MainMethodCallHandler(applicationContext, messenger);

        channel = new MethodChannel(messenger, "com.ryanheise.just_audio.methods");
        channel.setMethodCallHandler(methodCallHandler);
        balanceChannel = new MethodChannel(messenger, "com.ryanheise.just_audio.balance");
        balanceChannel.setMethodCallHandler((call, result) -> {
            if ("setBalance".equals(call.method)) {
                // Either a bare number (every player) or {id, value}.
                Object arg = call.arguments;
                String id = null;
                double value = 0.0;
                if (arg instanceof Number) {
                    value = ((Number) arg).doubleValue();
                } else if (arg instanceof Map) {
                    Object rawValue = ((Map<?, ?>) arg).get("value");
                    Object rawId = ((Map<?, ?>) arg).get("id");
                    if (rawValue instanceof Number) {
                        value = ((Number) rawValue).doubleValue();
                    }
                    if (rawId instanceof String) {
                        id = (String) rawId;
                    }
                }
                StereoBalanceProcessor.setBalance(id, value);
                result.success(null);
            } else {
                result.notImplemented();
            }
        });
        mixFxChannel = new MethodChannel(messenger, "com.ryanheise.just_audio.mixfx");
        mixFxChannel.setMethodCallHandler((call, result) -> {
            Object arg = call.arguments;
            if (!(arg instanceof Map)) {
                result.notImplemented();
                return;
            }
            Map<?, ?> args = (Map<?, ?>) arg;
            Object rawId = args.get("id");
            String id = rawId instanceof String ? (String) rawId : null;
            if ("automate".equals(call.method)) {
                applyMixFxStep(id, args);
                result.success(null);
            } else if ("automateMany".equals(call.method)) {
                Object rawSteps = args.get("steps");
                if (rawSteps instanceof List) {
                    for (Object step : (List<?>) rawSteps) {
                        if (step instanceof Map) {
                            applyMixFxStep(id, (Map<?, ?>) step);
                        }
                    }
                }
                result.success(null);
            } else if ("reset".equals(call.method)) {
                Object rawRamp = args.get("rampMs");
                int rampMs = rawRamp instanceof Number ? ((Number) rawRamp).intValue() : 150;
                MixFxProcessor.reset(id, rampMs);
                result.success(null);
            } else {
                result.notImplemented();
            }
        });
        @SuppressWarnings("deprecation")
        FlutterEngine engine = binding.getFlutterEngine();
        engine.addEngineLifecycleListener(new EngineLifecycleListener() {
            @Override
            public void onPreEngineRestart() {
                methodCallHandler.dispose();
            }

            @Override
            public void onEngineWillDestroy() {
            }
        });
    }

    private static void applyMixFxStep(String id, Map<?, ?> step) {
        Object param = step.get("param");
        Object target = step.get("target");
        Object rampMs = step.get("rampMs");
        Object shape = step.get("shape");
        if (!(param instanceof String) || !(target instanceof Number)) {
            return;
        }
        MixFxProcessor.automate(
                id,
                (String) param,
                ((Number) target).doubleValue(),
                rampMs instanceof Number ? ((Number) rampMs).intValue() : 0,
                shape instanceof String ? (String) shape : "linear");
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        methodCallHandler.dispose();
        methodCallHandler = null;

        channel.setMethodCallHandler(null);
        if (balanceChannel != null) {
            balanceChannel.setMethodCallHandler(null);
            balanceChannel = null;
        }
        if (mixFxChannel != null) {
            mixFxChannel.setMethodCallHandler(null);
            mixFxChannel = null;
        }
    }
}
