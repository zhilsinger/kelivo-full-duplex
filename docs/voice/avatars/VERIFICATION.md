# Avatar subsystem verification and merge handoff

Branch: `feat/full-duplex-voice-v2-avatars`  
Worktree: `/home/zeke/kelivo-fullduplex-v2-avatars`  
Base commit: `a910325` (all avatar work is in the follow-up commit on this branch)

This note records the checks run on the exact committed bytes and the
integration points for merging with the UI/session/controls branch
(`feat/full-duplex-voice-v2-ui`). It does not replace the owner's real-device
review.

## 1. Approved assets

Nine exact owner-approved GIFs were copied byte-for-byte from
`/run/media/zeke/New Development/Kelivo-approved-handoff-20261229/avatars/`
into `assets/avatars/` and registered in `pubspec.yaml` (`- assets/avatars/`).
SHA-256 comparison against both the source files and
`reference/handoff_ASSET-MANIFEST.json` matches for every file:

| `VoiceAvatarId` | Repo asset | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `kelivo` | `assets/avatars/kelivo_iris.gif` | 4,652,494 | `da9f38298e57d8c1c619e7e21e3da842b39638452c9c81a15b55fc3855cb5394` |
| `deepseek` | `assets/avatars/deepseek_whale.gif` | 1,181,543 | `2f6d41d02b222dafb9813d827f808e1358a7e2b118fc007701db42a6ea3457cf` |
| `lavenderLotus` | `assets/avatars/lavender_lotus.gif` | 1,677,397 | `2175ea113db12f2d22121e3b804514fd27cff9603f972d88f69522d4d551ddd2` |
| `coralBlossom` | `assets/avatars/coral_blossom.gif` | 2,452,609 | `8b198ef08dbd3a644520037c640ffd9444a835ac49effeb545ee91675e0396af` |
| `earth` | `assets/avatars/earth.gif` | 16,837,901 | `c21b3655a3e87a657a55ecfb55e52c2bb0928c825ff281a7a8410e38bc70100f` |
| `sun` | `assets/avatars/sun.gif` | 4,439,960 | `ee33ea30800147a483d294030f6569b1a6cf1af47c7eec0246a00ecb7a7baef8` |
| `galaxy` | `assets/avatars/galaxy.gif` | 4,705,497 | `79b7d511dce8a2d03dfb88481be706f74a453a689e047ed890af7a5130852129` |
| `plasmaGlobe` | `assets/avatars/plasma_globe.gif` | 4,416,621 | `ab727fab927e95f1ed6274e1a5304dd27a9aeb361f93ffff00096a8c682f92a9` |
| `lavaLamp` | `assets/avatars/lava_lamp.gif` | 3,612,375 | `ae945bf1bed39a060ac356a6ea5e0798788b83dfcbc523350a31b9829f99086c` |

Total bundled avatar bytes: 43,976,397 (no LFS; ordinary blobs).  
`docs/voice/avatars/ASSET-MANIFEST.json` was re-validated with a script: all
nine GIF entries match the handoff manifest (`sha256`, `size_bytes`,
`dimensions`, `frames`) and the four copied reference files under
`docs/voice/avatars/reference/` match their manifest digests. The reference
folder is not bundled. The manifest also records the full 21-file handoff
inspection.

## 2. Checks run on the final bytes

Environment: Flutter 3.47.0 / Dart 3.13.0. The shell `PATH` puts
`/usr/lib64/ccache` before `/usr/bin` (its `clang` is a ccache symlink), which
makes the pre-existing `native/workspace_file.c` hook resolve the compiler to
`ccache -fPIC ...` and fail. Running with the real compiler overrides avoids
that pre-existing environment quirk:

```sh
export CC=/usr/bin/clang CXX=/usr/bin/clang++
```

| Check | Command | Result |
| --- | --- | --- |
| Format | `dart format --output=none --set-exit-if-changed lib/features/voice/avatars test/features/voice/avatars` | 19 files, 0 changed (exit 0) |
| Analyze (full project) | `flutter analyze --fatal-infos lib test integration_test` | **No issues found!** (exit 0) |
| Avatar tests | `flutter test test/features/voice/avatars` | **86 passed, 0 failed** (exit 0) |
| Voice caller test | `flutter test test/features/voice/call_playback_overlay_test.dart` | **6 passed, 0 failed** (exit 0) |
| Merged UI + avatar analyze | temporary copy of UI worktree `lib/` + this branch's `lib/features/voice/avatars/`, `voice_avatar_ref.dart` → `export 'voice_avatar.dart';`, placeholder deleted, `flutter analyze --no-pub --fatal-infos lib` | **No issues found!** (exit 0) |

The avatar tests exercise real approved GIF bytes (SHA-256, GIF headers,
engine decoding of every frame on all nine avatars, uniform delays, infinite
loops, lava color/blob pixel measurements, plasma filament pixel counts, and a
real `VoiceAvatarView` render of the Kelivo and lava-lamp assets), not only
fakes.

## 3. Requirement checklist

| Owner requirement | Implementation | Evidence |
| --- | --- | --- |
| Nine exact approved designs, GIFs, footprints | `assets/avatars/*.gif`, `VoiceAvatarSpec` registry, `VoiceAvatarView` | `voice_avatar_assets_test.dart`: SHA-256 vs handoff manifest, dimensions, frame counts, delays, infinite loop, frame decode; `voice_avatar_widget_test.dart` square footprint for all nine; `voice_avatar_real_asset_test.dart` real render |
| Lava lamp slim rectangular frame | 240×360 approved GIF painted 2/3 width centered inside the matched square slot (`artworkSizeFor`); real render of 120 slot paints 80×120 | `voice_avatar_assets_test.dart` footprint test; `voice_avatar_real_asset_test.dart` pixel count `80*120 ± 40` |
| Default avatar is Kelivo | `VoiceAvatarStore.defaultAvatar = kelivo`, `VoiceAvatarId.fromStorage` fallback, `_profiles` | `voice_avatar_store_test.dart` defaults/fallback; `voice_avatar_assets_test.dart` `fromStorage` |
| Same selected avatar in full-screen + minimized layouts | One `VoiceAvatarStore` / `VoiceAvatarScope` shared above both layouts; picker writes it and notifies both | `voice_avatar_store_test.dart` "full-screen and minimized layouts share one selected avatar"; `voice_avatar_widget_test.dart` picker test |
| Selection store API + picker | `VoiceAvatarStore`, pluggable `VoiceAvatarSelectionStorage`, `VoiceAvatarScope`, `VoiceAvatarPicker` | `voice_avatar_store_test.dart` persistence/race/error tests; widget picker tests |
| Freeze exactly at current frame when inactive | Playback model only advances when `active && certain`; ticker stopped; pending decodes cancelled; exact frame never replaced while holding | `voice_avatar_playback_test.dart` freeze tests; `voice_avatar_animator_test.dart` freeze + mid-decode cancellation; `voice_avatar_widget_test.dart` ticker freeze; `voice_avatar_real_asset_test.dart` real decode freeze/resume |
| Hold on missing/uncertain activity | `NaN`, ±infinity and negative activity treated as uncertain → holding; `VoiceAvatarActivitySignal.unknown()` is inactive | `voice_avatar_playback_test.dart` uncertain tests; `voice_avatar_animator_test.dart`; `voice_avatar_activity_test.dart` unknown signal |
| Resume same frame on verified activity | Fractional loop position/band phase retained while holding; `VoiceAvatarPositionStore.shared` resumes across widget mounts | `voice_avatar_playback_test.dart` resume + snapshot; `voice_avatar_animator_test.dart` position-store resume; `voice_avatar_real_asset_test.dart` frames 3→3→4 |
| Kelivo breathing iris + orbiting light, speed by workload | Exact 96-frame approved GIF; loop rate 1×–4× matching three-speed reference (4.8 s / 2.4 s / 1.2 s) | `voice_avatar_playback_test.dart` three-speed test; `voice_avatar_activity_test.dart` band timing |
| DeepSeek / Lotus / Coral / Sun approved motion, speed by activity | Exact approved loops; monotonic rates 1×–1.8× | `voice_avatar_playback_test.dart` monotonic bounded rate test; real GIF decode test |
| Earth 128 s one-way rotation, mist, city lights, shadow | Exact 640-frame approved GIF played forward only; 128 s at light work, 1×–1.4×; never reverses | `voice_avatar_playback_test.dart` Earth 640-step forward test + wrap-only check |
| Galaxy shooting-star density tracks workload | Exact approved loop; rate 1×–2× doubles shooting-star density per second at peak | `voice_avatar_playback_test.dart` Galaxy test |
| Plasma filaments / rim / red core, more filaments with activity | Exact approved frames; sparse/medium/dense approved windows selected by activity with hysteresis; verified pixel filament density ordering | `voice_avatar_assets_test.dart` plasma pixel test (sparse < medium < dense, dense > 1.5× sparse); `voice_avatar_playback_test.dart` plasma band/hysteresis/window tests |
| Lava blue/green/yellow/red hold, blobs, red larger/faster | Approved colour windows selected by activity with hysteresis; ping-pong blobs; red 1.25× and ≥1.1× blob pixel area vs blue | `voice_avatar_assets_test.dart` lava color/pixel/blob-motion test; `voice_avatar_playback_test.dart` lava bands/hysteresis/red tests |
| Activity driven by verified session state/workload only | `VoiceAvatarActivityResolver` maps verified `VoiceCallState` + paused flag + recency-weighted allowlisted tool events; never invents progress | `voice_avatar_activity_test.dart` (state table, decay, cap, allowlist, unknown) |

## 4. UI-branch API compatibility (placeholder swap)

The UI branch (`/home/zeke/kelivo-fullduplex-v2-ui`) imports only
`lib/features/voice/avatars/voice_avatar_ref.dart`. Swapping its export to
`export 'voice_avatar.dart';` and deleting `voice_avatar_placeholder.dart`
compiles cleanly (full `lib` analyzed with `--fatal-infos`, see table above).

Compatibility details verified against the UI branch call sites:

- `VoiceAvatarId` enum names/order match exactly; `fromStorage`, `storageName`
  and the `displayName` extension getter are exported. The placeholder's
  unused `icon` / `primaryTint` / `secondaryTint` enum fields have no callers.
- `VoiceAvatarActivity` is now a `const` extension type over `double`
  implementing `double`, with `idle`, `low`, `moderate`, `high`, `fromLevel`
  and `level`. Existing UI calls (`activity: state.avatarActivity`,
  `VoiceAvatarActivity.idle`) type-check unchanged. Note `idle` and `low`
  intentionally share intensity `0.0` (approved 1× light-work timing), so
  `low.level` reports `0`; no UI caller reads `.level`.
- `VoiceAvatarView({avatar, active, activity, size})` is accepted with every
  UI call site's named arguments (`size: 34/36/40`, `activity:
  VoiceAvatarActivity.*`); extra optional parameters are additive.
- The UI already uses the same `voice_avatar_v1` key string in
  `VoiceProgressSettings.avatarKey` and reads one `settings.voiceAvatarId` in
  both `/pages/full_duplex_voice_page.dart` and
  `/widgets/voice_call_overlay.dart`, so both layouts share the selection once
  the real widget is swapped in.

## 5. Merge notes / follow-ups for the UI branch

1. **Swap:** merge `lib/features/voice/avatars/` from this branch, replace
   `voice_avatar_ref.dart` with `export 'voice_avatar.dart';`, delete
   `voice_avatar_placeholder.dart`. Do not merge `lib/features/voice/avatars/README.md`
   into a runtime path if unnecessary; it is documentation only.
2. **Single selection source:** the UI branch persists `voice_avatar_v1` in
   `SettingsProvider` / `BusinessPreferences` (SQLite), while
   `VoiceAvatarStore`'s default storage uses `SharedPreferences` with the same
   key. Pick one:
   - keep `SettingsProvider.voiceAvatarId` as the source (matches current UI
     wiring), and either drop `VoiceAvatarStore` from app wiring or add a
     `VoiceAvatarSelectionStorage` adapter over `BusinessPreferences`; or
   - migrate UI to `VoiceAvatarStore`/`VoiceAvatarScope` and pass a storage
     adapter backed by `BusinessPreferences`.
   Do not leave two stores writing the same key name in different backends.
3. **Static thumbnails:** the UI settings row and avatar dialog currently pass
   `active: avatar == selected, activity: idle`. With the real animated widget
   that makes the selected row/thumbnail animate. Pass `active: false` for
   static previews, or use `VoiceAvatarPicker` (it freezes first frames).
4. **Richer workload signal:** the UI branch's `VoiceCallViewState.avatarActivity`
   only maps coarse bands (`low`/`moderate`/`high`) and does not include tool
   events. To exercise the yellow lava band (0.54–0.74) and tool-driven
   intensity, compute the signal with `VoiceAvatarActivityResolver` from the
   live `VoiceSessionController` in the merged tree (the resolver is exported by
   `voice_avatar.dart`). Without that, UI calls still work: listening → blue /
   sparse / 1×, thinking/transcribing → green / medium / 2× Kelivo,
   speaking → red / dense / 4× Kelivo.
5. **Exact approved-frame seeks:** `GifVoiceAvatarFrameSource` uses sequential
   `ui.Codec.getNextFrame` decoding, so restoring a high frame index (notably
   Earth, 640 frames) after a layout swap decodes from frame 0 first. This can
   delay the minimized-bar mount on Earth; measure on device. Normal playback
   advances sequentially and wraps forward without re-encoding.
6. **Memory:** each mounted `GifVoiceAvatarFrameSource` retains that GIF's
   encoded bytes (Earth 16.8 MB); opening a picker with nine live thumbnails
   holds ~44 MB of encoded bytes. If that is too heavy on device, render picker
   thumbnails from cached first-frame PNGs or lazily mount only visible tiles.
7. **Interpretations to confirm with owner:** Earth accelerates modestly to
   1.4× at peak (~91 s/revolution) to honor "speed follows actual activity"
   while never reversing; Galaxy scales shooting-star density by speeding the
   whole approved loop 1×–2×; plasma windows loop forward at their ends
   (47→8, 79→56). Each can be made stricter without touching assets.
8. **Runtime not verified:** no Pixel/device install, mic session, or visual
   playback review was performed on this branch (device intentionally not
   touched). Phonon/JNA extraction, real-device latency, AEC, overlay controls,
   and on-device avatar playback remain for the owner's device window.

## 6. Blockers

None for this subsystem. The only outstanding items are the owner's real-device
visual/performance review and the UI-branch merge decisions above.


## Merge integration (2026-12-30, `feat/full-duplex-voice-v2-ui-avatars`)

The avatars branch was merged with the UI branch (`7949168`) on
`feat/full-duplex-voice-v2-ui-avatars` (worktree `/home/zeke/kelivo-fullduplex-v2-ui-avatars`).

- `voice_avatar_ref.dart` now exports `voice_avatar.dart`; the UI placeholder file was deleted.
- Production selection uses `SettingsProvider.voiceAvatarStore`, a `VoiceAvatarStore` backed
  by `BusinessPreferencesVoiceAvatarSelectionStorage` (`voice_avatar_v1` in the app's
  business-preferences store). The full-screen page, minimized bar and
  `VoiceAvatarPicker` (used by the settings dialog) share that one store.
- `VoiceCallViewState` now derives avatar active/intensity from
  `VoiceAvatarActivityResolver` (verified state base + recency-weighted allowlisted tool
  activity).
- The minimized call bar passes `borderRadius: BorderRadius.circular(12)` for the 40 dp
  avatar slot, per the opaque-authored-background guidance in `README.md`.
- Fix: `VoiceAvatarAnimator.start()` now always notifies listeners once the frame source is
  ready, so a `VoiceAvatarView` mounted before the async GIF decode completes repaints the
  decoded frame (previously inactive avatars could stay blank because `load()` already
  presents frame 0 and `start()` only notified when the target frame differed).
- Integrated checks on the merged branch: `flutter analyze --fatal-infos lib test
  integration_test` no issues; `flutter test test/features/voice
  test/core/providers/settings_provider_voice_test.dart test/core/services/voice
  test/shared/widgets/tts_floating_player_test.dart
  test/core/providers/settings_provider_tts_test.dart` 176 passed (86 in
  `test/features/voice/avatars`).

## Device run reference (2026-12-30)

Pixel avatar behaviour and picker observations: see `docs/voice-ui/device-verification-20261230.md` (sections D24–D32, D55) and `docs/voice-ui/evidence/device/`.

## Responsive avatars + original robot (2026-12-30, `feat/avatar-responsive-robot`)

Worktree `/home/zeke/kelivo-fullduplex-v2-avatar-react`, branch
`feat/avatar-responsive-robot`, based on `07aa1aa`
(`integrate/ui-avatars-fixes-final`). The nine approved GIF files are
byte-for-byte untouched; the tenth robot avatar is original code-drawn artwork
(no new bundled asset, `pubspec.yaml` unchanged).

### What was added

- `voice_avatar_dynamics.dart`: `VoiceAvatarThinkingLevel`
  (`none`/`quick`/`deep`/`extreme`), `VoiceAvatarDynamics` (`voiceLevel`,
  `thinkingLevel`, `interruptPulse`, uncertainty/equality/copyWith), and
  `VoiceAvatarDynamicsResolver` (verified-state thinking depth from reasoning,
  allowlisted tool activity (`calling_tool`, `acting`, `searching`,
  `correcting`, `reading`, `waiting_for_tool`) and elapsed thinking time;
  750 ms decaying barge-in pulse from real `interrupted` events).
  `effectiveVoiceAvatarActivity` adds per-avatar voice/thinking gains and is
  the identity function for the default `VoiceAvatarDynamics.idle`, preserving
  every approved baseline rate/band.
- `voice_avatar_modulation.dart`: pure, deterministic `VoiceAvatarModulation`
  snapshot + `VoiceAvatarModulationModel` clock. Freezes every field when
  inactive or uncertain; rising-edge interrupt trigger; pulse/flare/bloom/
  pollen/star/filament/lava/orbit/colour-pop/glow values; robot pulse-free.
- `voice_avatar_effects.dart`: per-avatar overlays (`paintVoiceAvatarEffects`)
  and `paintVoiceAvatarInterruptAck` (cool glow + two expanding ripple rings),
  plus `voiceAvatarColorPopFilter`.
- `voice_avatar_robot.dart` / `voice_avatar_robot_painter.dart`: original
  friendly compact robot pose model and painter (rounded light-blue tile, dark
  visor eyes, LED equalizer mouth, chest LEDs/core, antenna, ear pods, arms,
  glow). Idle is a static pose with static dim glow indicator; talking uses
  eight beat-selected dance moves plus incommensurate micro-sway and
  deterministic blink; quick/deep/extreme thinking use 1/2/3 orbit rings,
  progressively faster arms/scanning/sparks/glow; barge-in gives wide friendly
  eyes, perked antenna, open arms, smile and a small hop.
- `voice_avatar_assets.dart`: `VoiceAvatarId.robot` spec (`isProcedural`,
  empty asset path, 320×320 nominal, original license note),
  `allGifVoiceAvatarSpecs` (the nine), `allVoiceAvatarSpecs` (ten).
- `voice_avatar_frame_source.dart`: procedural robot readiness/frame 0 with no
  asset load.
- `voice_avatar_animator.dart`: applies dynamics to playback + modulation;
  notifies for continuous modulation without double-notifying on synchronous
  frame seeks (keeps the existing exact notification-count test).
- `voice_avatar_view.dart`: optional `dynamics`, `voiceLevel`,
  `thinkingLevel`, `interruptPulse` (overrides combine over `dynamics`);
  reduced motion (`MediaQuery.disableAnimations`) treated as inactive and never
  engages; robot painted procedurally; engaged GIFs clip/pulse/colour-pop/
  effects/interrupt-ack inside the matched square; never-engaged avatars draw
  the exact approved frame unchanged.
- `voice_avatar_picker.dart`: doc updates only (already iterates all specs;
  robot gets a live preview, `voiceAvatarOption-robot` semantics
  `Select Robot avatar`, and persists `'robot'`). Default remains Kelivo.
- `docs/voice/avatars/ASSET-MANIFEST.json`: `proceduralAvatars` entry for the
  robot; the existing `avatars` array and reference hashes are unchanged.
- `lib/features/voice/avatars/README.md`: dynamics API, per-avatar modulation
  table, robot behavior, merge notes for `VoiceVisualSignal`.

### Checks run

Environment: Flutter 3.47.0 / Dart 3.13.0,
`PATH=/home/zeke/flutter/bin:/usr/bin:$PATH CC=/usr/bin/clang CXX=/usr/bin/clang++`.

| Check | Command | Result |
| --- | --- | --- |
| Format | `dart format lib/features/voice/avatars test/features/voice/avatars test/features/voice/voice_avatar_integration_test.dart` | 32 files, 0 changed |
| Analyze (full project) | `flutter analyze --fatal-infos lib test integration_test` | **No issues found!** (exit 0) |
| Avatar + integration tests | `flutter test test/features/voice/avatars test/features/voice/voice_avatar_integration_test.dart` | **160 passed, 0 failed** |
| Voice + settings + service tests | `flutter test test/features/voice test/core/providers/settings_provider_voice_test.dart test/core/services/voice` | **377 passed, 0 failed** |

New focused test files:

- `test/features/voice/avatars/voice_avatar_dynamics_test.dart`
- `test/features/voice/avatars/voice_avatar_modulation_test.dart`
- `test/features/voice/avatars/voice_avatar_effects_test.dart`
- `test/features/voice/avatars/voice_avatar_robot_test.dart`
- `test/features/voice/avatars/voice_avatar_robot_widget_test.dart`

Updated for the tenth avatar: `voice_avatar_assets_test.dart`,
`voice_avatar_integration_test.dart`,
`test/core/providers/settings_provider_voice_test.dart` (count 10 and picker
scroll includes robot).

### Behavior mapping (summary)

| Requirement | Implementation |
| --- | --- |
| Active motion speed/intensity follows verified signals | Effective activity = verified `activity` + per-avatar voice/thinking gains; playback rates/bands still use the approved tables; modulation clock only advances from the UI ticker while active+certain. |
| Extra breathing/pulse (~few %) on active, stronger with activity | Generic pulse scale 1.2–4 % amplitude (interrupt adds up to 2.8 pp), sun 2–6 %; all artwork and overlays share the same snapshot. |
| Inactive/idle freezes exact current frame incl. all layers; resumes same frame | Playback model and modulation model both hold without mutation; painter uses the frozen snapshot (pulse scale, colour pop, effects, interrupt ack); initial never-active paint is the exact approved frame with no clip/transform/filter/overlay. |
| Uncertain/missing signal holds | `activity` NaN/infinite/negative or non-finite/negative dynamics mark the signal uncertain; no ticker, no state mutation. |
| Sun breathing sphere, halo, breaking flares tied to work/thinking | Sun pulse scale + diffuse halo + 2–10 short breaking flares; count/speed scale with effective activity, thinking depth and voice; no randomness. |
| Lotus/Coral petal bloom/flutter/pop/pollen timed to talking/thinking/voice | Bloom 0.3–1, pollen count 5–10 with drifting orbit/rise speed tied to bloom/voice, colour pop and glow; rendered overlays move with the active clock. |
| Earth/Galaxy/Plasma/Lava/DeepSeek/Kelivo appropriate modulation | Earth rim glow + low pulse (128 s one-way/1×–1.4× intact); Galaxy extra shooting stars 1–8; Plasma filament arcs/boost; Lava heat colour glow + bubbles; DeepSeek bubbles; Kelivo orbit boost/glow/colour pop (4× cap intact). |
| Interruption reaction tied to real barge-in | Resolver emits 750 ms decaying pulse from `interrupted` activity; rising edge triggers one 700 ms cool blue/cyan glow + two ripple rings on GIFs and a wide-eyed friendly hop/open-arms/smile on the robot; sustained input does not retrigger. |
| Thinking levels from verified indicators | `VoiceAvatarThinkingLevel` rules in `VoiceAvatarDynamicsResolver` (state + `reasoningActive` + recent allowlisted tool count/keys + elapsed); exposed via props/resolver for the page. |
| Original robot 10th selectable option, default Kelivo | `VoiceAvatarId.robot`, spec, picker iterates all specs, store persists `'robot'`, default still `kelivo`; all nine GIF ids/bytes retained. |
| Robot LED mouth / expressive animation / varied dances | LED equalizer mouth level = `voiceLevel`; 8 beat-selected moves blended over time with micro-sway/blink; voice changes beat rate/energy. |
| Robot distinct quick/deep/extreme thinking | Orbit counts 1/2/3, sparks 0/0.15/0.9, progressively faster arms/head/scan, processing → scan mouth, glow/antenna/chest steps 0.45→0.70→1.0. |
| Robot idle absolutely still with subtle glow | Static `VoiceAvatarRobotPose.idle` independent of time; static dim chest/antenna/ring glow; rendered idle pixels identical across time. |
| Reduced motion / performance | `MediaQuery.disableAnimations` forces inactive (never engages, ticker stopped; toggling freezes/resumes exact frame); no timers; ticker stops while holding; picker previews freeze out of viewport/covered/reduced motion. |

### Merge notes (dynamics API)

- New optional `VoiceAvatarView` props: `dynamics` (`VoiceAvatarDynamics?`),
  `voiceLevel` (`double?`), `thinkingLevel` (`VoiceAvatarThinkingLevel?`),
  `interruptPulse` (`double?`). Overrides combine over `dynamics`; all default
  to neutral so existing callers compile and render identically.
- Map the parallel `VoiceVisualSignal` into: `active` ← verified session
  active, `activity` ← `signal.intensity`, and `dynamics` ←
  `VoiceAvatarDynamicsResolver.resolve/fromController` (voice level from the
  verified audio pipeline; `NaN` when unavailable; `reasoningActive` from the
  verified Deep Thinking/reasoning indicator; sanitized controller activities).
  Do not synthesize fake tools/interrupts or drive motion from timers/random.
- `VoiceAvatarDynamicsResolver` and `VoiceAvatarDynamics`/modulation/robot
  types are exported from `voice_avatar.dart` (and `voice_avatar_ref.dart` /
  `voice_avatars.dart` via the barrel).
- No existing caller files were touched. `VoiceAvatarStore` still persists
  under `voice_avatar_v1` via `BusinessPreferences` / `SettingsProvider`.

### Blockers / limitations

- No on-device visual review was performed on this branch (Pixel/S22+ and
  other branches were intentionally not touched). Visual tuning of the robot
  and effects is unit/widget/pixel-render verified only.
- Live `VoiceVisualSignal` wiring into the call page remains for the merge
  worker (the parallel signal worker owns that surface).
