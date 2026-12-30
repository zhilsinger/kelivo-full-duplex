// JNI bridge for the DuplexTurn-Nano v2.1 streaming adaptive turn-taking model.
//
// Kotlin: com.psyche.kelivo.voice.DuplexTurnNative (object, loads
// "duplexturn_jni"). All heavy work runs on the caller's single-thread
// executor; no Android APIs are used here.
#include <jni.h>

#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#include "duplexturn_core.h"

namespace {

duplexturn::NanoStreamingModel* FromHandle(jlong handle) {
  return reinterpret_cast<duplexturn::NanoStreamingModel*>(handle);
}

jfloatArray LatestArray(JNIEnv* env, const duplexturn::NanoStreamingModel* model, bool include_meta) {
  float probs[3];
  const bool has_prediction = model->LatestEou(probs);
  jfloatArray result = env->NewFloatArray(include_meta ? 4 : 3);
  if (result == nullptr) return nullptr;
  float values[4] = {probs[0], probs[1], probs[2], has_prediction ? 1.0f : 0.0f};
  if (!has_prediction) {
    values[0] = 0.0f;
    values[1] = 1.0f;
    values[2] = 0.0f;
  }
  env->SetFloatArrayRegion(result, 0, include_meta ? 4 : 3, values);
  return result;
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_psyche_kelivo_voice_DuplexTurnNative_nativeCreate(JNIEnv* env, jobject /*thiz*/,
                                                           jstring model_path, jint num_threads) {
  if (model_path == nullptr) return 0;
  const char* raw_path = env->GetStringUTFChars(model_path, nullptr);
  if (raw_path == nullptr) return 0;
  std::string path(raw_path);
  env->ReleaseStringUTFChars(model_path, raw_path);

  auto* model = new duplexturn::NanoStreamingModel();
  std::string error;
  if (!model->Load(path, static_cast<int>(num_threads), &error)) {
    delete model;
    return 0;
  }
  return reinterpret_cast<jlong>(model);
}

JNIEXPORT jfloatArray JNICALL
Java_com_psyche_kelivo_voice_DuplexTurnNative_nativePushPcm(JNIEnv* env, jobject /*thiz*/, jlong handle,
                                                            jbyteArray pcm_bytes) {
  auto* model = FromHandle(handle);
  if (model == nullptr || pcm_bytes == nullptr) return nullptr;
  const jsize byte_count = env->GetArrayLength(pcm_bytes);
  if (byte_count <= 0) return LatestArray(env, model, true);
  std::vector<int16_t> samples;
  samples.resize(static_cast<size_t>(byte_count / 2));
  if (!samples.empty()) {
    env->GetByteArrayRegion(pcm_bytes, 0, static_cast<jsize>(samples.size() * 2),
                            reinterpret_cast<jbyte*>(samples.data()));
    // Android is little-endian; normalize explicitly for portability.
    const auto* bytes = reinterpret_cast<const uint8_t*>(samples.data());
    for (size_t i = 0; i < samples.size(); ++i) {
      uint16_t value = static_cast<uint16_t>(bytes[i * 2]) |
                       (static_cast<uint16_t>(bytes[i * 2 + 1]) << 8);
      samples[i] = static_cast<int16_t>(value);
    }
  }
  std::string error;
  if (!model->PushPcm16(samples.data(), samples.size(), &error)) return nullptr;
  return LatestArray(env, model, true);
}

JNIEXPORT jboolean JNICALL
Java_com_psyche_kelivo_voice_DuplexTurnNative_nativeReset(JNIEnv* /*env*/, jobject /*thiz*/, jlong handle) {
  auto* model = FromHandle(handle);
  if (model == nullptr) return JNI_FALSE;
  std::string error;
  return model->Reset(&error) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jlong JNICALL
Java_com_psyche_kelivo_voice_DuplexTurnNative_nativeTicks(JNIEnv* /*env*/, jobject /*thiz*/, jlong handle) {
  auto* model = FromHandle(handle);
  if (model == nullptr) return 0;
  return static_cast<jlong>(model->ticks());
}

JNIEXPORT jstring JNICALL
Java_com_psyche_kelivo_voice_DuplexTurnNative_nativeModelInfo(JNIEnv* env, jobject /*thiz*/) {
  std::string info = std::string(duplexturn::ModelId());
  info += "|license=";
  info += duplexturn::ModelLicense();
  info += "|bytes=";
  info += std::to_string(duplexturn::ModelBytes());
  return env->NewStringUTF(info.c_str());
}

JNIEXPORT void JNICALL
Java_com_psyche_kelivo_voice_DuplexTurnNative_nativeDestroy(JNIEnv* /*env*/, jobject /*thiz*/, jlong handle) {
  delete FromHandle(handle);
}

}  // extern "C"
