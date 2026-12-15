# Preserve Flutter's generated plugin registration and implementations for
# plugins that are discovered through the embedding rather than direct calls.
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-keep class * implements io.flutter.embedding.engine.plugins.FlutterPlugin { *; }
