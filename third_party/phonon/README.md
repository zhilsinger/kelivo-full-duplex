# Phonon CPU streaming TTS for Kelivo Full Duplex

On-device, streaming text-to-speech for the full-duplex voice call. Assistant
speech is synthesized by Phonon on the CPU, resampled from 24 kHz mono float to
the audio session's rate as mono PCM16, and pushed through
`FullDuplexAudioBridge.enqueuePlayback` into the **same native `AudioTrack`
session** as the `AudioRecord` device (`VOICE_COMMUNICATION` +
`AcousticEchoCanceler`). That restores AEC correlation for assistant speech and
lets sentence N+1 synthesize while sentence N is still playing.

Only the CPU library is used. The QNN AAR (`libptts_qnn.so`) is Snapdragon
HTP-only with no CPU fallback and does not apply to the Pixel 9 Pro XL
(Tensor G4).

## Components

| Piece | Location | License |
|---|---|---|
| `libptts_ffi.so` (Android arm64-v8a) | `android/app/src/main/jniLibs/arm64-v8a/libptts_ffi.so` | MIT OR Apache-2.0 (xn-ptts runtime; `xn-ptts-LICENSE-MIT`, `xn-ptts-LICENSE-APACHE` here) |
| `phonon-31m-en` checkpoint (q8 GGUF) | `android/app/src/main/assets/phonon/phonon-31m-en/` | Apache-2.0 (`LICENSE` + `README.md` in that folder and copied here) |
| Kotlin wrapper + bridge | `android/app/src/main/kotlin/com/psyche/kelivo/phonon/` | part of this app (AGPL-3.0) |
| JNA `net.java.dev.jna:jna:5.17.0@aar` | Gradle dependency | LGPL-2.1-or-later / Apache-2.0 (JNA) |
| Dart adapter | `lib/core/services/voice/phonon_tts_host.dart`, `streaming_tts_adapter.dart` | part of this app |

The Phonon runtime source is NOT vendored here; it is pinned by commit and
built by `build_android_libptts_ffi.sh`:

- Repository: <https://github.com/gradium-ai/xn-ptts>
- Commit: `cdb38dbc8326dc97b3ed44130bd3ded40b43c482` (workspace version 0.10.2)
- Upstream Android guide: `android/README.md`, wrapper: `android/PhononTTS.kt`
  (copied to `com.psyche.kelivo.phonon.PhononTTS` with only the package changed)

## Build evidence — `libptts_ffi.so`

- Compiler: `rustc 1.97.1 (8bab26f4f 2026-07-14)`, `cargo 1.97.1`
- NDK: Android NDK r28c `28.2.13676358`, linker `aarch64-linux-android24-clang`
- Target: `aarch64-linux-android` (API 24, whole-program generic ARMv8 +
  `+dotprod,+fp16`; matches upstream `android/build.sh`)
- Flags: `-C strip=symbols -C link-arg=-Wl,-z,max-page-size=16384`
- Output: `9,752,776` bytes
- SHA-256: `24e716abffef9a3ffa612d449b77badf3ef4e0efa7f15748b0957e5745c77b23`
- ELF: 64-bit ARM aarch64 shared object, for Android 24, stripped
- LOAD segments aligned to `0x4000` (16 KB) — Android 15+ 16 KB page compatible
- Exports: `ptts_new`, `ptts_speak`, `ptts_voices`, `ptts_set_voice`,
  `ptts_add_voice`, `ptts_languages`, `ptts_set_language`,
  `ptts_set_temperature`, `ptts_set_seed`, `ptts_last_error`, `ptts_free`
  (plus Graphon STT `ptts_stt_*` symbols, unused here)
- Only `arm64-v8a` is built. On other ABIs the Dart adapter degrades to the
  existing non-streaming TTS provider (JNA `UnsatisfiedLinkError` is caught).

### Host verification of the same C ABI

The same `ptts-ffi` source built for Linux x86-64 (`x86-64-v3`, matching the
upstream release target) and driven through `ptts_new`/`ptts_speak` with
`RAYON_NUM_THREADS=4` against `phonon-31m-en`:

- `ptts_new` load: ~0.1–4 s depending on page cache
- Streaming: 5.68 s of audio delivered as 6–8 callback chunks; TTFA 260 ms cold,
  16–49 ms warm; 5.7–9.0× real time
- Early cancel: returning `false` from the callback after the first chunk stops
  generation immediately (0.08 s delivered, 208 ms total, `ok=1`)
- These are host CPU numbers only; Tensor G4 / GrapheneOS numbers require Pixel
  validation.

## Model — `phonon-31m-en`

- Source: <https://huggingface.co/gradium/phonon-31m-en>
- Pinned revision: `a924866d9e6e2ad91fc3c797d3ef28587f021026`
- License: Apache-2.0 (weights, tokenizer, voices; commercial use allowed)
- Output: mono 24 kHz float; 31M parameters excluding Mimi codec; English
- Bundled files (65,062,446 bytes total ≈ 63 MiB in the APK):

| File | Bytes | SHA-256 |
|---|---:|---|
| `model.q8.gguf` | 64,512,352 | `a7d9aad2cd6dc66473f24a08bc6d2939030ef4d751ef82349361fbef3272dbae` |
| `tokenizer.json` | 277,967 | `691a00068fa7b989f2f3e5ae5daa2d1a5bb319f2d5360deafcfb19a8bb6e7936` |
| `default-voice.safetensors` | 256,136 | `dc537478eaadc1a5257fcda2e3501ab81e14c111a5d95a5838f350db2afd0f1a` |
| `config.json` | 4,634 | `b5d0f88353638370d94035b7d73d7d6577c0554d78f8d7ecfd40490aae39ae85` |

`model.q8.gguf` and `default-voice.safetensors` hashes match the Hugging Face
LFS object IDs at the pinned revision. `LICENSE` (11,357 B) and `README.md`
(10,480 B) from the same revision are bundled beside the checkpoint.

At runtime `PhononTtsEngine` extracts the assets once to
`filesDir/phonon/phonon-31m-en/` (verifying size and SHA-256 of every file) and
writes a `.model-version` marker. Subsequent launches reuse the extracted files.
The model directory is loaded once with `ptts_new(dir, PTTS_UNIT_CPU, "en")` and
the `default` voice is selected.

## Android integration

- `android/system/Os.setenv("RAYON_NUM_THREADS", "4", true)` is called on the
  Phonon worker thread before the first `ptts_new`. Rayon's default (one thread
  per core) is wrong on big.LITTLE phones; 4 is the starting point from the
  design notes and should be tuned on the Pixel.
- `PhononTtsEngine` (in `com.psyche.kelivo.phonon`) owns:
  - model extraction + single-flight loading on one worker thread;
  - `PhononTTS.speak(text) { floats -> ... }` streaming on that worker;
  - `PhononResampler`: stateful **49-tap Kaiser-windowed sinc** (beta 7.0,
    cutoff `0.93 * min(1, targetRate/24000)`, 128-phase precomputed polyphase
    table, per-phase unit DC gain) converting 24 kHz float chunks to
    little-endian PCM16 at the session rate (typically 16 kHz; ASR providers
    may use 24 kHz). Equal-rate sessions are a zero-latency direct PCM16
    passthrough. `PhononConfig` holds the shared constants (rates, voice,
    `OUTPUT_GAIN = 1.5`, `LIMITER_KNEE = 0.9`, resampler taps/beta/cutoff/
    phases) and the engine reports them in `status()`;
  - cancellation via a monotonic generation counter — the Phonon callback
    returns `false` on the next chunk, which stops generation (same mechanism
    verified on the host above);
  - MethodChannel `com.psyche.kelivo/phonon_tts`:
    `status`, `prepare`, `synthesize`, `cancel`, `shutdown` outward and
    `onChunk`/`onDone` inward (chunks are posted to the main looper in order).
- The Dart `MethodChannelPhononTtsHost` exposes `synthesize(text)` as a stream
  and records per-utterance `PhononSynthStats` (chunks, samples, TTFA, total).
- `PhononStreamingTtsAdapter` implements `StreamingTtsAdapter`:
  - `isStreaming == true` while Phonon is usable; chunks are enqueued by
    `FullDuplexVoiceEngine` through `bridge.enqueuePlayback()`;
  - if `prepare()` fails (missing library/model, load error) or synthesis fails
    before any audio, it degrades to Kelivo's existing provider `speak()`
    path and reports `isStreaming == false`; the call continues normally;
  - the call screen warms the model (`prepare()`) when the call opens, while
    the engine starts listening, so the first reply does not pay the full load
    cost.
- `FullDuplexVoiceEngine` changes:
  - streaming chunks are enqueued as they arrive and the pump immediately moves
    to the next phrase chunk, so synthesis of chunk N+1 overlaps playback of N;
  - playback completion tracking: an estimated playback timeline
    (`_queuedUntil`, extended per enqueued PCM16 byte using the session's real
    playback sample rate) is drained after the speech queue empties, plus a
    configurable `playbackTailGuard` (default **200 ms**) to cover the native
    jitter prebuffer (up to 120 ms before the first frame plays) plus the
    AudioTrack write-ahead, before listening resumes;
  - barge-in/hangup preserve epoch cancellation, `adapter.cancel()`,
    `_stopSpeech()`, and `bridge.clearPlayback()`.

## Audio quality fixes (2026-12-30)

Owner report: full-duplex assistant speech sounded rough/hard to understand.
Root causes found in the bridge (Phonon model output itself measured clean:
peak 0.518-0.58 FS, RMS -22.5 dBFS, 0 clipped samples, DC ~0, speech-band
energy intact):

1. **Weak resampler** — 9-tap Hann sinc with cutoff `target/source` (= 8 kHz
   at 24k->16k) drooped inside the speech band and barely rejected aliases
   (measured steady-state response: -0.25 dB @ 4 kHz, -0.83 @ 5 kHz,
   -1.89 @ 6 kHz, -3.57 @ 7 kHz, -6.0 @ 8 kHz, only -9.4 @ 9 kHz, -14.1 @
   10 kHz, -20.7 @ 11 kHz). Replaced by 49-tap Kaiser (beta 7.0) with cutoff
   factor 0.93 and per-phase DC normalization: 0 dB to 6 kHz, -1.4 dB @ 7 kHz,
   -21.1 dB @ 8 kHz, -73 dB @ 9 kHz, -88 dB @ 10 kHz, -83 dB @ 11 kHz.
2. **Low output level** — Phonon's default level peaks around 0.58 FS / RMS
   -22.5 dBFS. Fixed `OUTPUT_GAIN = 1.5` (peaks ~0.87 FS) with a smooth tanh
   soft limiter above 0.9 FS; louder takes cannot hard-clip.
3. **No playback jitter buffer / uneven writes** — `AudioEngine` polled a
   `ConcurrentLinkedQueue` every 5 ms and wrote whole variable-size chunks
   (Phonon chunks are 80 ms first, then 80 ms-1.28 s). The AudioTrack was
   started empty (`play()` in `start()`), so the first 80 ms chunk could start
   starved. New pure-Kotlin `PlaybackBuffer` (in the
   `flutter_auto_echo_cancellation_websocket` plugin) adds:
   - prebuffer gate: 120 ms target, or 80 ms timeout after first bytes arrive
     so slow synthesis does not stall the reply;
   - fixed 20 ms frame reads (640 B at 16 kHz) and a blocking write-all loop
     (`WRITE_BLOCKING`) in `AudioEngine`, no 5 ms polling;
   - odd-byte carry for PCM16 alignment; dynamic ring growth (handles 1+ s
     chunks); partial-tail emission after the starvation grace;
   - condition-variable waits, idle detection + prebuffer re-arm;
   - `AudioTrack` started only when the first prebuffered frame is ready;
   - AudioTrack buffer set to `max(2 * minBufferSize, 250 ms)` (8 kB at 16 kHz).
4. **No AudioTrack flush on clear** — `clearPlaybackBuffer()` only cleared the
   Java queue, so queued audio kept playing after barge-in. The buffer now
   increments a flush epoch on `clear` (and on speaker mute, which also drops
   enqueues); the playback thread wakes, pauses and flushes the AudioTrack
   before accepting new-epoch audio.
5. **Tight playback tail guard** — streaming completion tracking under-guessed
   the prebuffer hold; default `playbackTailGuard` raised 100 ms -> 200 ms so
   the last words are not cut off when listening resumes.
6. **`getAudioInfo()` diagnostics** — now reports prebuffer/frame/track buffer
   configuration plus `playbackBufferedBytes`, `playbackEnqueuedBytes`,
   `playbackDeliveredBytes`, `playbackFrames`, `playbackUnderruns`,
   `playbackIdleEvents`, `playbackFlushes`, `playbackPlayCalls`,
   `playbackWriteErrors`, `playbackDroppedBytes`, `playbackFlushEpoch`.

AEC compatibility: output stays `USAGE_VOICE_COMMUNICATION` /
`CONTENT_TYPE_SPEECH` on the same session ID as the `VOICE_COMMUNICATION`
`AudioRecord`. Platform AEC does not cancel app playback routed as media, so
switching to `USAGE_MEDIA` was rejected. System TTS defaults were verified not
to be the bug (the read-aloud sliders at 44% rate / 33% pitch are the normal
0.5 / 1.0 defaults; system read-aloud is 24 kHz media outside the call AEC
session).

Fallback/provider tradeoff: Phonon streaming stays the default voice-mode TTS
because it is the only path that produces PCM inside the AEC playback session
while overlapping sentence N+1 synthesis with N playback. A system/network TTS
provider plays outside the session (self-barge-in/echo risk) unless its output
is routed through `synthesizeToFile` -> resample -> bridge, which is deferred.
The existing provider fallback is unchanged for missing library/model or
pre-audio synthesis failure.

Tests: `PhononResamplerTest` (passband 1-6 kHz flatness, 7 kHz transition,
>60 dB stopband at 9-11 kHz, DC/gain, soft limiter, unity passthrough, chunk
independence, 48k->16k), `PhononConfigTest`, `PlaybackBufferTest` (prebuffer
threshold + timeout, fixed frames/partial tail/idle, odd byte carry, clear/
flush epoch, close wake, re-arm, large chunk growth, streaming underrun-free)
and Dart `phonon_streaming_tts_test.dart` (status quality config, tail guard
default, adapter precedence, existing streaming/fallback tests).

## Size and licensing notes

- APK size grows by ~63 MiB (model) + ~9.3 MiB (libptts_ffi.so) + ~0.5 MiB
  (JNA AAR) ≈ +73 MiB.
- Model weights/tokenizer/default voice: Apache-2.0. Retain `LICENSE` and
  `README.md` notices with redistributions.
- xn-ptts runtime: dual MIT OR Apache-2.0; both license texts are kept in this
  directory.
- JNA: LGPL-2.1-or-later or Apache-2.0 (chosen Apache-2.0-compatible usage as a
  dynamically linked runtime dependency).
- Phonon model card responsible-use note: do not use it to impersonate real
  people or clone voices without consent; synthetic speech disclosure where it
  matters.

## What is not validated yet

- No on-device run: physical Pixel 9 Pro XL / GrapheneOS validation is blocked
  while the owner uses the device. Pending measurements: Tensor G4 TTFA/RTF,
  `RAYON_NUM_THREADS` tuning, first-run extraction time, peak RSS on device,
  AEC effectiveness with playback through the bridge AudioTrack, audible quality
  at 16 kHz resample, interruption latency, and 16 kHz vs 24 kHz session rates.
- No long-run thermal/battery measurement.
