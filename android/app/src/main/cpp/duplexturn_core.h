// DuplexTurn-Nano v2.1 (40 ms KV-cached Hybrid Whisper) CPU ONNX runtime.
//
// Pure C++ core (no Android/JNI dependencies) so it can be compiled and
// verified on a host machine against the same ONNX Runtime C API used on
// Android. Inference uses the `libonnxruntime.so` already shipped by the
// existing sherpa_onnx_android plugin (ORT 1.17.1); no extra native runtime
// is bundled.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace duplexturn {

class NanoStreamingModel {
 public:
  NanoStreamingModel();
  ~NanoStreamingModel();
  NanoStreamingModel(const NanoStreamingModel&) = delete;
  NanoStreamingModel& operator=(const NanoStreamingModel&) = delete;

  // Loads the DuplexTurn-Nano v2.1 EoU INT8 ONNX graph. Returns false and sets
  // |error| when libonnxruntime.so is unavailable or the model cannot be loaded.
  bool Load(const std::string& model_path, int num_threads, std::string* error);

  // Zeroes the stream state (KV caches, mel context, pending PCM).
  bool Reset(std::string* error);

  // Feeds little-endian PCM16 mono 16 kHz samples. Every complete 40 ms
  // (640-sample) tick is executed in order. Returns false on inference error.
  bool PushPcm16(const int16_t* samples, size_t count, std::string* error);

  // Latest EoU probabilities [COMPLETE, INCOMPLETE_HOLD, FILLER_HESITATION].
  // Returns false until at least one tick has run since Reset().
  bool LatestEou(float out[3]) const;

  size_t ticks() const;
  size_t pendingSamples() const;

 private:
  struct Impl;
  Impl* impl_;
};

// Identifies the bundled model artifact (path/size/license documented in
// assets/models/duplexturn/README.md).
const char* ModelId();
const char* ModelLicense();
int ModelBytes();

}  // namespace duplexturn
