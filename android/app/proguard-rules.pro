# ---------------------------------------------------------------------------
# Adivery SDK (com.adivery:sdk:4.9.0) release shrinking rules.
#
# The AAR ships its own consumer rules (proguard.txt), but those dontwarn
# lines only match one or two package segments (e.g. com.mbridge.msdk.*.*),
# so deeper optional-mediation classes such as
# com.mbridge.msdk.nativex.view.MBMediaView still fail R8 with
# "Missing classes detected". The packages below are the third-party
# (non-Adivery, non-Android/Java) classes referenced by classes.jar that are
# not part of the SDK itself. They are optional mediation adapters; the app
# does not ship them unless it declares them, so their absence is expected.
# ---------------------------------------------------------------------------

# Adivery SDK itself (also declared in its consumer rules; kept explicitly).
-keep class com.adivery.** { *; }

# MBridge (Mintegral) mediation adapter.
-dontwarn com.mbridge.msdk.**

# ironSource mediation adapter.
-dontwarn com.ironsource.mediationsdk.**

# StartApp (Start.io) mediation adapter.
-dontwarn com.startapp.sdk.**

# Chartboost mediation adapter.
-dontwarn com.chartboost.sdk.**

# AdMob / Google Mobile Ads (nativead.MediaView, AdLoader, identifier, ...).
-dontwarn com.google.android.gms.ads.**

# Huawei Ads advertising-ID client (optional, used on Huawei devices).
-dontwarn com.huawei.hms.ads.**
