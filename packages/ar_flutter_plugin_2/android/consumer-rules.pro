# ONNX Runtime calls its Java classes from native code (JNI) by name.
# Release builds (R8) must not rename or remove them, or loading the
# door/window model crashes with NoSuchMethodError in OrtSession.getInputInfo.
-keep class ai.onnxruntime.** { *; }
-keepclassmembers class ai.onnxruntime.** { *; }
