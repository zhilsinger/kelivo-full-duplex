// DuplexTurn-Nano v2.1 (40 ms KV-cached Hybrid Whisper) CPU ONNX runtime.
//
// Port of the reference streaming path from rittim/DuplexTurn
// (duplexturn/nano.py: DuplexTurnNanoONNX._run_stream_tick_eou +
// causal_peak_mel_chunk) onto ONNX Runtime's C API. The ORT shared library is
// the one already packaged by sherpa_onnx_android (libonnxruntime.so, 1.17.1);
// it is resolved at runtime with dlopen so no secondORT copy is bundled.
#include "duplexturn_core.h"

#include <dlfcn.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "onnxruntime_c_api.h"

namespace duplexturn {
namespace {

constexpr int kSampleRate = 16000;
constexpr int kNFft = 400;
constexpr int kHop = 160;
constexpr int kNMels = 80;
constexpr int kTickSamples = 640;   // 40 ms @ 16 kHz
constexpr int kTickMel = 4;
constexpr int kTickTok = 2;
constexpr int kLookbehind = kNFft - kHop;  // 240 samples
constexpr int kRingLen = 149;
constexpr int kPosMax = 300;
constexpr int kNumHeads = 8;
constexpr int kHeadDim = 64;
constexpr int kNumLayers = 4;
constexpr int kFmaxRing = 600;
constexpr int kMelCtxFrames = 6;

constexpr const char* kModelId = "duplexturn-nano-v21-eou-int8";
constexpr const char* kModelLicense = "Apache-2.0";
constexpr int kModelBytes = 21047374;

// Whisper log-mel filterbank and Hann window, computed exactly as in
// duplexturn/nano.py (_whisper_mel_filters / _WHISPER_HANN).
struct MelTables {
  float fb[kNMels * (kNFft / 2 + 1)];
  float hann[kNFft];
  // Precomputed real-DFT twiddles: cos/sin(2*pi*k*n/400) for k=0..200, n=0..399.
  double cos_flat[(kNFft / 2 + 1) * kNFft];
  double sin_flat[(kNFft / 2 + 1) * kNFft];
};

double HzToMel(double hz) {
  const double f_sp = 200.0 / 3.0;
  const double min_log_hz = 1000.0;
  const double min_log_mel = min_log_hz / f_sp;
  const double logstep = std::log(6.4) / 27.0;
  if (hz >= min_log_hz) {
    return min_log_mel + std::log(std::max(hz, 1e-10) / min_log_hz) / logstep;
  }
  return hz / f_sp;
}

double MelToHz(double mel) {
  const double f_sp = 200.0 / 3.0;
  const double min_log_hz = 1000.0;
  const double min_log_mel = min_log_hz / f_sp;
  const double logstep = std::log(6.4) / 27.0;
  if (mel >= min_log_mel) {
    return min_log_hz * std::exp(logstep * (mel - min_log_mel));
  }
  return f_sp * mel;
}

MelTables BuildMelTables() {
  MelTables t{};
  const int kBins = kNFft / 2 + 1;
  const double kPi = std::acos(-1.0);
  double mels[kNMels + 2];
  const double mel_lo = HzToMel(0.0);
  const double mel_hi = HzToMel(kSampleRate / 2.0);
  for (int i = 0; i < kNMels + 2; ++i) {
    mels[i] = mel_lo + (mel_hi - mel_lo) * static_cast<double>(i) / (kNMels + 1);
  }
  double freqs[kNMels + 2];
  for (int i = 0; i < kNMels + 2; ++i) freqs[i] = MelToHz(mels[i]);
  double fdiff[kNMels + 1];
  for (int i = 0; i < kNMels + 1; ++i) fdiff[i] = freqs[i + 1] - freqs[i];
  for (int m = 0; m < kNMels; ++m) {
    const double enorm = 2.0 / (freqs[m + 2] - freqs[m]);
    for (int k = 0; k < kBins; ++k) {
      const double fft_freq = 0.0 + (kSampleRate / 2.0) * static_cast<double>(k) / (kBins - 1);
      const double lower = -(freqs[m] - fft_freq) / fdiff[m];
      const double upper = (freqs[m + 2] - fft_freq) / fdiff[m + 1];
      float w = static_cast<float>(std::max(0.0, std::min(lower, upper)) * enorm);
      t.fb[m * kBins + k] = w;
    }
  }
  // np.hanning(401)[:-1] == 0.5 - 0.5*cos(2*pi*n/400), n = 0..399.
  for (int n = 0; n < kNFft; ++n) {
    t.hann[n] = static_cast<float>(0.5 - 0.5 * std::cos(2.0 * kPi * n / kNFft));
  }
  for (int k = 0; k < kBins; ++k) {
    for (int n = 0; n < kNFft; ++n) {
      const double angle = 2.0 * kPi * k * n / kNFft;
      t.cos_flat[k * kNFft + n] = std::cos(angle);
      t.sin_flat[k * kNFft + n] = std::sin(angle);
    }
  }
  return t;
}

const MelTables& Tables() {
  static const MelTables tables = BuildMelTables();
  return tables;
}

using OrtGetApiBaseFn = const OrtApiBase* (*)();

const OrtApi* ResolveOrtApi(std::string* error) {
  static const OrtApi* cached = nullptr;
  if (cached != nullptr) return cached;
  void* handle = dlopen("libonnxruntime.so", RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) {
    const char* override_path = std::getenv("DUPLEXTURN_ORT_LIB");
    if (override_path != nullptr && override_path[0] != '\0') {
      handle = dlopen(override_path, RTLD_NOW | RTLD_LOCAL);
    }
  }
  if (handle == nullptr) {
    if (error != nullptr) {
      const char* dl_err = dlerror();
      *error = std::string("libonnxruntime.so unavailable: ") + (dl_err != nullptr ? dl_err : "unknown");
    }
    return nullptr;
  }
  auto get_api_base = reinterpret_cast<OrtGetApiBaseFn>(dlsym(handle, "OrtGetApiBase"));
  if (get_api_base == nullptr) {
    if (error != nullptr) *error = "OrtGetApiBase symbol missing from libonnxruntime.so";
    return nullptr;
  }
  const OrtApiBase* base = get_api_base();
  const OrtApi* api = base != nullptr ? base->GetApi(ORT_API_VERSION) : nullptr;
  if (api == nullptr) {
    if (error != nullptr) *error = "ONNX Runtime rejected API version";
    return nullptr;
  }
  cached = api;
  return api;
}

bool CheckStatus(const OrtApi* api, OrtStatus* status, std::string* error) {
  if (status == nullptr) return true;
  if (error != nullptr) {
    const char* msg = api->GetErrorMessage(status);
    *error = msg != nullptr ? msg : "onnxruntime error";
  }
  api->ReleaseStatus(status);
  return false;
}

void Softmax3(const float* logits, float out[3]) {
  const float m = std::max({logits[0], logits[1], logits[2]});
  float e0 = std::exp(logits[0] - m);
  float e1 = std::exp(logits[1] - m);
  float e2 = std::exp(logits[2] - m);
  const float sum = e0 + e1 + e2;
  if (!(sum > 0.0f) || !std::isfinite(sum)) {
    out[0] = 0.0f;
    out[1] = 1.0f;
    out[2] = 0.0f;
    return;
  }
  out[0] = e0 / sum;
  out[1] = e1 / sum;
  out[2] = e2 / sum;
}

}  // namespace

struct NanoStreamingModel::Impl {
  const OrtApi* api = nullptr;
  OrtEnv* env = nullptr;
  OrtSessionOptions* options = nullptr;
  OrtSession* session = nullptr;
  OrtMemoryInfo* memory_info = nullptr;
  OrtValue* input_tensors[6] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
  bool loaded = false;
  std::string model_path;
  std::string error;

  // Streaming state (matching duplexturn.nano.NanoStreamState for v2.1 EoU).
  float u_tail[kLookbehind] = {};
  float fmax_u[kFmaxRing];
  float up2[kNMels * 2] = {};
  float c1_hist[512] = {};
  std::vector<float> slot_ring;
  std::vector<float> k_cache;
  std::vector<float> v_cache;
  int64_t pos_eou = 0;
  std::vector<int16_t> pending;
  float last_eou[3] = {0.0f, 1.0f, 0.0f};
  bool has_prediction = false;
  size_t tick_count = 0;

  // Scratch space for one tick.
  float audio_seg[kLookbehind + kTickSamples] = {};
  float frame[kNFft] = {};
  float mag2[kNFft / 2 + 1] = {};
  float log_spec[kNMels * kTickMel] = {};
  float mu[kNMels * kTickMel] = {};
  float mel_ctx[kNMels * kMelCtxFrames] = {};
  float fmax_all[kFmaxRing + kTickMel] = {};
  int64_t pos_value[1] = {0};
  float out_eou[3] = {};
  float out_nc1[512] = {};
  float out_nsr[kRingLen * 512] = {};
  float out_nkc[kNumLayers * kNumHeads * kPosMax * kHeadDim] = {};
  float out_nvc[kNumLayers * kNumHeads * kPosMax * kHeadDim] = {};

  Impl() {
    slot_ring.assign(kRingLen * 512, 0.0f);
    k_cache.assign(static_cast<size_t>(kNumLayers) * kNumHeads * kPosMax * kHeadDim, 0.0f);
    v_cache.assign(static_cast<size_t>(kNumLayers) * kNumHeads * kPosMax * kHeadDim, 0.0f);
    ResetState();
  }

  void ResetState() {
    std::fill(std::begin(u_tail), std::end(u_tail), 0.0f);
    std::fill(std::begin(fmax_u), std::end(fmax_u), -10.0f);
    std::fill(std::begin(up2), std::end(up2), 0.0f);
    std::fill(std::begin(c1_hist), std::end(c1_hist), 0.0f);
    std::fill(slot_ring.begin(), slot_ring.end(), 0.0f);
    std::fill(k_cache.begin(), k_cache.end(), 0.0f);
    std::fill(v_cache.begin(), v_cache.end(), 0.0f);
    pos_eou = 0;
    pending.clear();
    last_eou[0] = 0.0f;
    last_eou[1] = 1.0f;
    last_eou[2] = 0.0f;
    has_prediction = false;
    tick_count = 0;
  }

  ~Impl() { Release(); }

  void Release() {
    if (api == nullptr) return;
    for (auto*& value : input_tensors) {
      if (value != nullptr) {
        api->ReleaseValue(value);
        value = nullptr;
      }
    }
    if (memory_info != nullptr) {
      api->ReleaseMemoryInfo(memory_info);
      memory_info = nullptr;
    }
    if (session != nullptr) {
      api->ReleaseSession(session);
      session = nullptr;
    }
    if (options != nullptr) {
      api->ReleaseSessionOptions(options);
      options = nullptr;
    }
    if (env != nullptr) {
      api->ReleaseEnv(env);
      env = nullptr;
    }
    loaded = false;
  }

  bool CreateInputTensor(const int64_t* dims, size_t rank, void* data, size_t bytes,
                         ONNXTensorElementDataType type, OrtValue** out) {
    return CheckStatus(
        api,
        api->CreateTensorWithDataAsOrtValue(memory_info, data, bytes, dims, rank, type, out),
        &error);
  }

  bool CreateInputTensors() {
    const int64_t mel_dims[3] = {1, kNMels, kMelCtxFrames};
    const int64_t c1_dims[3] = {1, 512, 1};
    const int64_t ring_dims[3] = {1, kRingLen, 512};
    const int64_t cache_dims[5] = {kNumLayers, 1, kNumHeads, kPosMax, kHeadDim};
    const int64_t pos_dims[1] = {1};
    const size_t cache_elems = static_cast<size_t>(kNumLayers) * kNumHeads * kPosMax * kHeadDim;
    return CreateInputTensor(mel_dims, 3, mel_ctx, sizeof(mel_ctx), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,
                             &input_tensors[0]) &&
           CreateInputTensor(c1_dims, 3, c1_hist, sizeof(c1_hist), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,
                             &input_tensors[1]) &&
           CreateInputTensor(ring_dims, 3, slot_ring.data(), slot_ring.size() * sizeof(float),
                             ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input_tensors[2]) &&
           CreateInputTensor(cache_dims, 5, k_cache.data(), cache_elems * sizeof(float),
                             ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input_tensors[3]) &&
           CreateInputTensor(cache_dims, 5, v_cache.data(), cache_elems * sizeof(float),
                             ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input_tensors[4]) &&
           CreateInputTensor(pos_dims, 1, pos_value, sizeof(pos_value), ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64,
                             &input_tensors[5]);
  }

  void ComputeCausalMel(const int16_t* chunk) {
    for (int i = 0; i < kLookbehind; ++i) audio_seg[i] = u_tail[i];
    for (int i = 0; i < kTickSamples; ++i) {
      audio_seg[kLookbehind + i] = static_cast<float>(chunk[i]) / 32768.0f;
    }
    const MelTables& t = Tables();
    const int kBins = kNFft / 2 + 1;
    float log_spec_local[kNMels * kTickMel];

    for (int f = 0; f < kTickMel; ++f) {
      const int start = f * kHop;
      for (int n = 0; n < kNFft; ++n) {
        frame[n] = audio_seg[start + n] * t.hann[n];
      }
      // Real DFT of the 400-sample frame; matches np.fft.rfft(frame) (which
      // computes in float64). Accumulate in double for parity with the
      // reference INT8 graph; precomputed twiddles keep this vectorizable.
      double frame_d[kNFft];
      for (int n = 0; n < kNFft; ++n) frame_d[n] = static_cast<double>(frame[n]);
      for (int k = 0; k < kBins; ++k) {
        const double* c = &t.cos_flat[k * kNFft];
        const double* s = &t.sin_flat[k * kNFft];
        double re = 0.0;
        double im = 0.0;
        for (int n = 0; n < kNFft; ++n) {
          re += frame_d[n] * c[n];
          im -= frame_d[n] * s[n];
        }
        mag2[k] = static_cast<float>(re * re + im * im);
      }
      for (int m = 0; m < kNMels; ++m) {
        float sum = 0.0f;
        const float* row = &t.fb[m * kBins];
        for (int k = 0; k < kBins; ++k) sum += row[k] * mag2[k];
        float logv = std::log10(std::max(sum, 1e-10f));
        log_spec_local[m * kTickMel + f] = logv;
      }
    }

    // Per-frame max over the 80 mel bins, 600-frame causal ring (init -10).
    float fmax_new[kTickMel];
    for (int f = 0; f < kTickMel; ++f) {
      float mx = -1e30f;
      for (int m = 0; m < kNMels; ++m) mx = std::max(mx, log_spec_local[m * kTickMel + f]);
      fmax_new[f] = mx;
    }
    std::memcpy(fmax_all, fmax_u, sizeof(fmax_u));
    std::memcpy(&fmax_all[kFmaxRing], fmax_new, sizeof(fmax_new));

    float mx[kTickMel];
    for (int f = 0; f < kTickMel; ++f) {
      float m = -1e30f;
      // ring[f+1 : f+601] -> 601 values starting at offset f+1.
      for (int j = f + 1; j <= f + kFmaxRing; ++j) m = std::max(m, fmax_all[j]);
      mx[f] = std::max(m, -2.0f);
    }
    for (int m = 0; m < kNMels; ++m) {
      for (int f = 0; f < kTickMel; ++f) {
        float v = std::max(log_spec_local[m * kTickMel + f], mx[f] - 8.0f);
        mu[m * kTickMel + f] = (v + 4.0f) * 0.25f;
      }
    }
    // Update causal ring to the last 600 entries.
    std::memmove(fmax_u, &fmax_all[kTickMel], kFmaxRing * sizeof(float));

    // mel_ctx = concat(up2, mu) along frame axis (1, 80, 6); up2 = last 2.
    for (int m = 0; m < kNMels; ++m) {
      mel_ctx[m * kMelCtxFrames + 0] = up2[m * 2 + 0];
      mel_ctx[m * kMelCtxFrames + 1] = up2[m * 2 + 1];
      for (int f = 0; f < kTickMel; ++f) {
        mel_ctx[m * kMelCtxFrames + 2 + f] = mu[m * kTickMel + f];
      }
      up2[m * 2 + 0] = mu[m * kTickMel + 2];
      up2[m * 2 + 1] = mu[m * kTickMel + 3];
    }
    // u_tail = last 240 samples of this 640-sample chunk.
    for (int i = 0; i < kLookbehind; ++i) {
      u_tail[i] = static_cast<float>(chunk[kTickSamples - kLookbehind + i]) / 32768.0f;
    }
  }

  bool RunTick(const int16_t* chunk) {
    ComputeCausalMel(chunk);
    pos_value[0] = pos_eou;

    const char* input_names[6] = {"mel_ctx", "c1_hist", "slot_ring", "k_cache", "v_cache", "pos"};
    const char* output_names[5] = {"eou", "nc1", "nsr", "nkc", "nvc"};
    OrtValue* outputs[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};

    OrtStatus* status = api->Run(session, nullptr, input_names,
                                 const_cast<const OrtValue* const*>(input_tensors), 6,
                                 output_names, 5, outputs);
    if (!CheckStatus(api, status, &error)) {
      for (auto*& out : outputs) {
        if (out != nullptr) api->ReleaseValue(out);
      }
      return false;
    }

    struct Expected {
      const char* name;
      void* dest;
      size_t elems;
    };
    const Expected expected[5] = {
        {"eou", out_eou, 3},
        {"nc1", out_nc1, 512},
        {"nsr", out_nsr, static_cast<size_t>(kRingLen) * 512},
        {"nkc", out_nkc, static_cast<size_t>(kNumLayers) * kNumHeads * kPosMax * kHeadDim},
        {"nvc", out_nvc, static_cast<size_t>(kNumLayers) * kNumHeads * kPosMax * kHeadDim},
    };
    bool ok = true;
    for (int i = 0; i < 5 && ok; ++i) {
      if (outputs[i] == nullptr) {
        error = std::string("missing output tensor ") + expected[i].name;
        ok = false;
        break;
      }
      OrtTensorTypeAndShapeInfo* info = nullptr;
      if (!CheckStatus(api, api->GetTensorTypeAndShape(outputs[i], &info), &error)) {
        ok = false;
        break;
      }
      size_t count = 0;
      OrtStatus* st = api->GetTensorShapeElementCount(info, &count);
      api->ReleaseTensorTypeAndShapeInfo(info);
      if (!CheckStatus(api, st, &error)) {
        ok = false;
        break;
      }
      if (count != expected[i].elems) {
        error = std::string("unexpected element count for ") + expected[i].name;
        ok = false;
        break;
      }
      float* data = nullptr;
      if (!CheckStatus(api, api->GetTensorMutableData(outputs[i], reinterpret_cast<void**>(&data)), &error)) {
        ok = false;
        break;
      }
      std::memcpy(expected[i].dest, data, expected[i].elems * sizeof(float));
    }
    for (auto*& out : outputs) {
      if (out != nullptr) api->ReleaseValue(out);
    }
    if (!ok) return false;

    Softmax3(out_eou, last_eou);
    std::memcpy(c1_hist, out_nc1, sizeof(c1_hist));
    std::memcpy(slot_ring.data(), out_nsr, slot_ring.size() * sizeof(float));
    std::memcpy(k_cache.data(), out_nkc, k_cache.size() * sizeof(float));
    std::memcpy(v_cache.data(), out_nvc, v_cache.size() * sizeof(float));
    pos_eou += kTickTok;
    has_prediction = true;
    tick_count++;
    return true;
  }
};

NanoStreamingModel::NanoStreamingModel() : impl_(new Impl()) {}

NanoStreamingModel::~NanoStreamingModel() { delete impl_; }

bool NanoStreamingModel::Load(const std::string& model_path, int num_threads, std::string* error) {
  if (impl_->loaded) return true;
  impl_->error.clear();
  impl_->api = ResolveOrtApi(&impl_->error);
  if (impl_->api == nullptr) {
    if (error != nullptr) *error = impl_->error;
    return false;
  }
  const OrtApi* api = impl_->api;
  auto fail = [&](std::string message) {
    if (error != nullptr) *error = message;
    impl_->error = message;
    impl_->Release();
    return false;
  };
  if (!CheckStatus(api, api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "duplexturn", &impl_->env), &impl_->error)) {
    return fail(impl_->error);
  }
  if (!CheckStatus(api, api->CreateSessionOptions(&impl_->options), &impl_->error)) {
    return fail(impl_->error);
  }
  const int threads = num_threads > 0 ? num_threads : 4;
  if (!CheckStatus(api, api->SetIntraOpNumThreads(impl_->options, threads), &impl_->error)) {
    return fail(impl_->error);
  }
  if (!CheckStatus(api, api->SetInterOpNumThreads(impl_->options, 1), &impl_->error)) {
    return fail(impl_->error);
  }
  if (!CheckStatus(api, api->SetSessionGraphOptimizationLevel(impl_->options, ORT_ENABLE_ALL), &impl_->error)) {
    return fail(impl_->error);
  }
  if (!CheckStatus(api, api->CreateSession(impl_->env, model_path.c_str(), impl_->options, &impl_->session),
                   &impl_->error)) {
    return fail(impl_->error);
  }
  if (!CheckStatus(api, api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &impl_->memory_info),
                   &impl_->error)) {
    return fail(impl_->error);
  }
  if (!impl_->CreateInputTensors()) return fail(impl_->error);
  impl_->model_path = model_path;
  impl_->ResetState();
  impl_->loaded = true;
  return true;
}

bool NanoStreamingModel::Reset(std::string* error) {
  if (!impl_->loaded) {
    if (error != nullptr) *error = "model not loaded";
    return false;
  }
  impl_->ResetState();
  return true;
}

bool NanoStreamingModel::PushPcm16(const int16_t* samples, size_t count, std::string* error) {
  if (!impl_->loaded) {
    if (error != nullptr) *error = "model not loaded";
    return false;
  }
  if (samples == nullptr || count == 0) return true;
  impl_->pending.insert(impl_->pending.end(), samples, samples + count);
  size_t offset = 0;
  while (impl_->pending.size() - offset >= static_cast<size_t>(kTickSamples)) {
    if (!impl_->RunTick(impl_->pending.data() + offset)) {
      if (error != nullptr) *error = impl_->error;
      offset = impl_->pending.size();
      impl_->pending.clear();
      return false;
    }
    offset += kTickSamples;
  }
  if (offset > 0) {
    impl_->pending.erase(impl_->pending.begin(), impl_->pending.begin() + static_cast<long>(offset));
  }
  return true;
}

bool NanoStreamingModel::LatestEou(float out[3]) const {
  if (!impl_->has_prediction) return false;
  out[0] = impl_->last_eou[0];
  out[1] = impl_->last_eou[1];
  out[2] = impl_->last_eou[2];
  return true;
}

size_t NanoStreamingModel::ticks() const { return impl_->tick_count; }

size_t NanoStreamingModel::pendingSamples() const { return impl_->pending.size(); }

const char* ModelId() { return kModelId; }
const char* ModelLicense() { return kModelLicense; }
int ModelBytes() { return kModelBytes; }

}  // namespace duplexturn
