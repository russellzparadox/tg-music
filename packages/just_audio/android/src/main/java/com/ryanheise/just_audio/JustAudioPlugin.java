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
import java.util.Map;

/**
 * JustAudioPlugin
 */
public class JustAudioPlugin implements FlutterPlugin {
    private MethodChannel channel;
    private MethodChannel balanceChannel;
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

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        methodCallHandler.dispose();
        methodCallHandler = null;

        channel.setMethodCallHandler(null);
        if (balanceChannel != null) {
            balanceChannel.setMethodCallHandler(null);
            balanceChannel = null;
        }
    }
}
