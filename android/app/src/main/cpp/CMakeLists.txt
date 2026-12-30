cmake_minimum_required(VERSION 3.22.1)
project("termux_pty")

add_library(termux_pty SHARED termux_pty.cpp)
target_link_libraries(termux_pty log)

# Adaptive turn-taking: DuplexTurn-Nano v2.1 CPU ONNX runtime.
# Uses the libonnxruntime.so already bundled by sherpa_onnx_android (ORT
# 1.17.1), resolved with dlopen at runtime; no additional native runtime is
# packaged. ONNX Runtime C API header is vendored under Apache-2.0/MIT
# (see ONNXRUNTIME_LICENSE).
add_library(duplexturn_jni SHARED duplexturn_jni.cpp duplexturn_core.cpp)
target_compile_options(duplexturn_jni PRIVATE -O2 -fvisibility=hidden)
target_link_libraries(duplexturn_jni dl log)
