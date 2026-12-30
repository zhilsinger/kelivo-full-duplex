# DuplexTurn-Nano v2.1 adaptive turn-taking model

Bundled CPU ONNX model used by the optional adaptive turn-taking path in
full-duplex voice. It is **off by default** behind the
`KELIVO_ADAPTIVE_TURN_TAKING` compile-time flag; when disabled, missing,
unloadable, or failing at runtime the deterministic VAD + configurable
silence + partial-transcript phrase policy stays active.

## Artifact

| Field | Value |
| --- | --- |
| File | `assets/models/duplexturn/duplexturn_nano_v21_eou_int8.onnx` |
| Size | 21,047,374 bytes (~21.05 MB) |
| SHA-256 | `c0d57d7ed227ec49001a395ed6bf7702d363c32004f94464c723d950fd54917b` |
| MD5 | `d5dafd5cc755bf8a7f106862bad925d7` |
| Source | Hugging Face `neilonix88/DuplexTurn`, revision `6a27d9c27e9a06edd3d9828b8773257bd5d91732`, path `weights/duplexturn-nano/onnx/duplexturn_nano_v21_eou_int8.onnx` |
| Reference repo | https://github.com/rittim/DuplexTurn (Apache-2.0) |
| License | Apache-2.0 (see `LICENSE` in this directory) |
| Model | DuplexTurn-Nano v2.1 (= v2.0/v2; audited v2.1 weights), 40 ms strictly-causal KV-cached Hybrid 4-Causal + 2-Bidirectional Whisper-base EoU head, 23.9M params, INT8 |
| Inputs | `mel_ctx` [1,80,6], `c1_hist` [1,512,1], `slot_ring` [1,149,512], `k_cache` [4,1,8,300,64], `v_cache` [4,1,8,300,64], `pos` int64 [1] |
| Outputs | `eou` [1,3] (COMPLETE / INCOMPLETE_HOLD / FILLER_HESITATION), state updates `nc1`, `nsr`, `nkc`, `nvc` |

## Runtime

No new native runtime dependency is added. The ONNX graph is executed by the
`libonnxruntime.so` (ONNX Runtime 1.17.1) that is already packaged by the
existing `sherpa_onnx_android` plugin. A small JNI library
(`android/app/src/main/cpp/duplexturn_jni.cpp` + `duplexturn_core.cpp`,
`libduplexturn_jni.so`) resolves `OrtGetApiBase` from that library via
`dlopen`, ports the reference 40 ms streaming path (`causal_peak_mel_chunk` +
KV-cache state progression), and exposes it through the Kotlin
`DuplexTurnNative` / `DuplexTurnChannel` method channel
(`com.psyche.kelivo/duplex_turn`). The ONNX Runtime C API header is vendored as
`android/app/src/main/cpp/onnxruntime_c_api.h` (MIT, see
`ONNXRUNTIME_LICENSE`).

## Action mapping

DuplexTurn's two-stage trigger (`TwoStageTrigger`) is ported in
`lib/core/services/voice/adaptive_turn_taking.dart`:

- `COMMIT` (p_complete >= 0.88, or >= 0.95 while filler >= 0.45): finish the
  user's turn immediately.
- `PREFILL` (p_complete >= 0.65): likely finished; keep the normal silence
  window.
- `WAIT` / `CANCEL_PREFILL`: extend the endpoint window to the configured
  extended silence so the user can finish thinking aloud.
- `BARGE_IN` / `BACKCHANNEL`: part of the model family's action vocabulary and
  emitted only by the 2-channel duplex graph (not this 21 MB EoU artifact).
  **Barge-in remains driven solely by the engine's existing independent
  level-threshold path**; adaptive turn-taking never gates, delays, or
  suppresses barge-in.

Phase detection falls back to deterministic partial-transcript phrases ("hold
on", "give me a second", "I'm not finished", "let me think", ...) whenever the
model is unavailable, still initializing, or produced no tick.

## Activation

Feature flag (default off, per design doc "measure on Tensor G4 before making
it default"):

```
flutter build apk --dart-define=KELIVO_ADAPTIVE_TURN_TAKING=true
```

`FullDuplexVoiceConfig.adaptiveTurnTaking` also gates the engine path, so
callers can enable it programmatically in tests/diagnostics. Engine exposes
`adaptiveTurnTakingActive` and `adaptiveTurnStatusLabel` for the UI.
