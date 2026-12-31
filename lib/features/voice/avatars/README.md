# Full-duplex voice avatars

Self-contained avatar subsystem for the full-duplex voice UI. It owns:

- the nine owner-approved avatar identities and their exact approved GIF
  assets (`assets/avatars/`, registered in `pubspec.yaml`) **plus the original
  tenth robot avatar**, drawn procedurally in code (no bundled asset);
- the shared `VoiceAvatarView` widget used by both the full-screen call page
  and the minimized call bar;
- freeze / resume / activity playback driven only by verified session state;
- signal-driven live modulation (`VoiceAvatarDynamics`, thinking depth, voice
  level, barge-in acknowledgment) on top of the exact approved artwork;
- persisted selection shared by both layouts (default **Kelivo**);
- an optional picker grid and a verified activity/dynamics resolver.

Everything lives under `lib/features/voice/avatars/`; the only file outside
that folder touched by this subsystem is `pubspec.yaml` (asset directory) plus
documents under `docs/voice/avatars/`.

## Public API

```dart
enum VoiceAvatarId {
  kelivo,
  deepseek,
  lavenderLotus,
  coralBlossom,
  earth,
  sun,
  galaxy,
  plasmaGlobe,
  lavaLamp,
  robot,                         // original procedural tenth option
}

enum VoiceAvatarThinkingLevel { none, quick, deep, extreme }

class VoiceAvatarDynamics {
  const VoiceAvatarDynamics({
    this.voiceLevel = 0.0,       // verified 0..1 mic / assistant voice level
    this.thinkingLevel = VoiceAvatarThinkingLevel.none,
    this.interruptPulse = 0.0,   // 0..1 barge-in acknowledge trigger
  });
}

class VoiceAvatarView extends StatefulWidget {
  const VoiceAvatarView({
    super.key,
    required this.avatar,          // VoiceAvatarId
    required this.active,          // confirmed session activity
    this.activity = 0.0,           // verified 0..1 workload
    this.size,                     // matched square slot; lava artwork stays 2/3 wide inside
    this.fit = BoxFit.contain,
    this.borderRadius,
    this.semanticsLabel,
    this.dynamics,                 // optional VoiceAvatarDynamics (additive)
    this.voiceLevel,               // optional per-field overrides
    this.thinkingLevel,
    this.interruptPulse,
  });
}
```

Import the barrel:

```dart
import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
```

### Selection state (full-screen **and** minimized)

`VoiceAvatarStore` is a `ChangeNotifier` that holds the selected avatar,
defaults to `VoiceAvatarId.kelivo`, and persists the choice in
`SharedPreferences` under `voice_avatar_v1` (as `VoiceAvatarId.name`).
Invalid/missing/unreadable values fall back to Kelivo. Storage is pluggable
through `VoiceAvatarSelectionStorage`.

> **Merge note:** the UI branch stores the same `voice_avatar_v1` key through
> `SettingsProvider` / `BusinessPreferences` (SQLite-backed), not
> `SharedPreferences`. Either keep `SettingsProvider` as the single source of
> truth after merge or inject a `VoiceAvatarSelectionStorage` adapter over
> `BusinessPreferences` so both layouts read and write the same value. Do not
> let two independent stores share the key name.

Register **one** store above both call layouts, either with the existing
Provider setup or with `VoiceAvatarScope`:

```dart
// main.dart MultiProvider (or around FullDuplexVoicePage):
ChangeNotifierProvider<VoiceAvatarStore>(
  create: (_) => VoiceAvatarStore()..load(),
  child: const KelivoApp(),
),

// ...or without Provider:
VoiceAvatarScope(
  store: myStore,
  child: const FullDuplexVoicePage(...),
),
```

Read it in either layout:

```dart
// Provider style
final avatar = context.select<VoiceAvatarStore, VoiceAvatarId>((s) => s.selected);
// Scope style (rebuilds on selection change)
final avatar = VoiceAvatarScope.of(context).selected;
```

Change it from settings or an avatar sheet:

```dart
await store.select(VoiceAvatarId.galaxy); // notifies + persists
```

`VoiceAvatarScope` throws a descriptive `FlutterError` if `of(context)` is
called without a scope; `maybeOf(context)` returns `null` for optional use.

`VoiceAvatarPicker` is a ready-made selection grid with **live animated
previews** for visible tiles (stable cell width so the narrow lava lamp does
not shift the grid). Real thumbnails run the approved animation
(`active: true`, `previewActivity` default `VoiceAvatarActivity.low`) while
the tile is on screen, and freeze when:
- the tile is scrolled out of the viewport (`VisibilityDetector`),
- its route is not current (dialog covered), or `TickerMode` is disabled,
- the platform requests reduced motion (`MediaQuery.disableAnimations`), or
- `animatePreviews: false` is passed.

Preview tickers dispose cleanly when tiles leave the tree, and the shared
`VoiceAvatarPositionStore` keeps playback position continuous between a
picker preview and the live call surfaces. Selection default (Kelivo),
shared store persistence and tap semantics are unchanged.

```dart
VoiceAvatarPicker(store: store)                 // or rely on VoiceAvatarScope
VoiceAvatarPicker(selected: current, onSelected: (id) => store.select(id))
VoiceAvatarPicker(store: store, animatePreviews: false) // frozen thumbnails
```

### Activity signal (verified only)

The widget never invents progress. It accepts:

- `active`: `true` only while the call is in a confirmed live state.
- `activity`: verified workload intensity `0.0..1.0`.

`VoiceAvatarActivityResolver` derives that pair from the existing
`VoiceSessionController`:

```dart
const resolver = VoiceAvatarActivityResolver();

// Inside the page's existing ListenableBuilder(listenable: controller):
final signal = resolver.fromController(controller);
// controller == null  -> unknown signal (hold)
// idle/paused/error   -> inactive (freeze)
// live call states    -> active + base intensity from verified state
// recent tool events  -> recency-weighted boost (allowlisted keys only)
```

Mapping (documented in `voice_avatar_activity.dart`):

| Verified state | Active | Base intensity |
| --- | --- | --- |
| `idle`, `paused`, `error`, or `isPaused` | no (freeze) | 0.0 |
| `starting` | yes | 0.0 |
| `listening` | yes | 0.0 |
| `transcribing` | yes | 1/3 |
| `thinking` | yes | 1/3 |
| `speaking` | yes | 1.0 |

The named `VoiceAvatarActivity` bands mirror these levels: `idle` and `low`
are `0.0` (approved light-work timing: Kelivo 4.8 s orbit, Earth 128 s
revolution, lava blue, plasma sparse), `moderate` is `1/3` (Kelivo 2.4 s,
lava green, plasma medium), and `high` is `1.0` (Kelivo 1.2 s, lava red,
plasma dense, Galaxy 2× shooting-star density). `VoiceAvatarActivity` is a
`double` extension type, so it can be passed directly as `activity:` or
combined with the resolver's continuous intensity.

Recent allowlisted tool activities from `controller.activities` add a
recency-weighted boost (window 20 s, total cap 0.45):
`calling_tool` 0.30, `acting` 0.30, `searching` 0.22, `correcting` 0.14,
`reading` 0.08, `waiting_for_tool` 0.04. Other keys are ignored.

Pass the signal straight through:

```dart
VoiceAvatarView(
  avatar: selected,
  active: signal.shouldAnimate,
  activity: signal.intensity,
  size: 72,                       // full-screen: upper-right per approved mockup
  borderRadius: BorderRadius.circular(18),
)

// Minimized call bar (replaces the robot in the approved bar):
VoiceAvatarView(
  avatar: selected,
  active: signal.shouldAnimate,
  activity: signal.intensity,
  size: 40,
  borderRadius: BorderRadius.circular(12),
)
```

If the activity value is missing or uncertain (`NaN`, infinite, or negative)
the widget holds the current frame even when `active` is `true`; if
`active` is `false` it freezes at the exact current frame. Resuming continues
from the same fractional position. There are no timers and no animation while
the signal is holding.


## Live dynamics (responsive avatars)

The nine approved GIFs still render their exact approved artwork and baseline
rates, and the tenth robot is drawn in code. On top of that, verified session
signals animate **all layers** so the avatars feel timed to the conversation
instead of looping independently.

`VoiceAvatarView` keeps every existing caller working: all dynamics inputs are
optional and default to `VoiceAvatarDynamics.idle` (`voiceLevel: 0`,
`thinkingLevel: none`, `interruptPulse: 0`). With the defaults, effective
activity equals the sanitized `activity` exactly, so every approved baseline
speed/band documented below is unchanged.

```dart
const dynamicsResolver = VoiceAvatarDynamicsResolver();

// Inside the page's ListenableBuilder(listenable: controller):
final dynamics = dynamicsResolver.fromController(
  controller,
  voiceLevel: verifiedVoiceLevel,   // 0..1 from the audio pipeline; NaN if unavailable
  reasoningActive: reasoningActive, // verified Deep Thinking / reasoning indicator
);

VoiceAvatarView(
  avatar: selected,
  active: signal.shouldAnimate,
  activity: signal.intensity,
  dynamics: dynamics,
  size: 72,
)
// Per-field overrides are also accepted (combined with `dynamics`):
VoiceAvatarView(
  avatar: selected,
  active: signal.shouldAnimate,
  activity: signal.intensity,
  voiceLevel: verifiedVoiceLevel,
  thinkingLevel: VoiceAvatarThinkingLevel.deep,
  interruptPulse: bargeInPulse,
  size: 40,
  borderRadius: BorderRadius.circular(12),
)
```

### Thinking depth (`VoiceAvatarThinkingLevel`)

`VoiceAvatarDynamicsResolver` derives the thinking band only from verified app
signals (never random, never a timer of its own):

| Band | Verified evidence |
| --- | --- |
| `none` | Not in `VoiceCallState.thinking`, paused, idle, or unavailable. |
| `quick` | `thinking` state with no extra work signals. |
| `deep` | Deep Thinking / `reasoningActive`, at least one recent allowlisted tool event, or thinking for ≥ 8 s (configurable `deepThinkingAfter`). |
| `extreme` | Reasoning plus a tool call, ≥ 3 recent tool events, ≥ 2 distinct tool keys, or thinking for ≥ 20 s (`extremeThinkingAfter`). |

Tool evidence uses the same sanitized allowlist as `VoiceAvatarActivityResolver`
(`calling_tool`, `acting`, `searching`, `correcting`, `reading`,
`waiting_for_tool`), counted within a rolling 20 s window; the latest
`thinking`/`transcribing` activity event supplies elapsed thinking time when a
caller does not pass `thinkingElapsed`.

### Interruption acknowledgment

When the session reports a real barge-in (`interrupted` allowlisted event),
`VoiceAvatarDynamicsResolver` emits a decaying `interruptPulse` for 750 ms. The
first rising edge starts one short (~700 ms), non-angry acknowledgment:

- all GIF avatars get a brief cool blue/cyan glow plus two expanding ripple
  rings and a small pulse boost;
- the robot widens its friendly eyes, perks its antenna, opens its arms, smiles
  and does a tiny hop.

Holding a steady `interruptPulse` does not retrigger; a new real edge does.

### Per-avatar modulation

Everything is deterministic (pure functions of the verified signals and the UI
clock; no `Random`). All layers share the same snapshot, and when the avatar
holds every modulation value freezes exactly as-is.

| Avatar | Live response |
| --- | --- |
| **Sun** | Breathing pulse 2–6 % (reads as the round sphere growing/shrinking), diffuse halo, short breaking sunflares whose count (2–10) and speed (0.55×–3.2×+) scale with workload, thinking depth and voice level — calmer/fewer at low work, faster/more numerous with harder thinking. |
| **Lavender Lotus / Coral Blossom** | Petal bloom intensity 0.3–1, pollen/sparkle count 5–10 drifting and orbiting faster with voice/talking, stronger colour pop (saturation/brightness) and glow. |
| **Earth** | Subtle breathing pulse and cool rim glow; approved 128 s one-way rotation and 1×–1.4× baseline untouched (never reverses). |
| **Galaxy** | Extra shooting stars 1–8 scaling with work/voice, breathing pulse. |
| **Plasma Globe** | Additional electric filament arcs and glow boost scaling with activity/voice; approved sparse/medium/dense windows preserved. |
| **Lava Lamp** | Heat glow lerping cool blue → warm orange plus rising bubbles scaling with work/voice; approved blue/green/yellow/red bands preserved. |
| **DeepSeek** | Gentle bubble particles, small pulse and colour pop scaling with voice/work. |
| **Kelivo** | Orbital speed/glow boost (approved 4.8 s loop and 1×–4× cap preserved), pulse and colour pop. |
| **Robot** | Voice-driven LED mouth equalizer, expressive eyes/antenna/arms; varied beat-selected dances while talking; distinct quick/deep/extreme thinking choreography; static idle with subtle glow; friendly barge-in acknowledgment. |

### Merge notes for the live signal worker

The parallel `VoiceVisualSignal` work maps cleanly onto this API:

- `active` ← verified session active (`signal.shouldAnimate`); `activity` ←
  `signal.intensity` (existing resolver);
- `voiceLevel` ← verified mic/assistant voice level `0..1`; pass `NaN` when
  unavailable so the avatar holds instead of inventing a level;
- `thinkingLevel` / `interruptPulse` ← `VoiceAvatarDynamicsResolver.resolve`
  (or `.fromController(controller, voiceLevel: ..., reasoningActive: ...)`),
  passing the verified reasoning indicator and the sanitized
  `controller.activities`; do not synthesize fake tool events or barge-in
  pulses;
- either pass the combined `voiceLevel`/`thinkingLevel`/`interruptPulse`
  through `dynamics: VoiceAvatarDynamics(...)` or use the three per-field
  overrides directly — do not pass conflicting values in both unless the
  override is intentional (overrides win).

No existing call site (`full_duplex_voice_page.dart`, `voice_call_body.dart`,
`voice_call_avatar_button.dart`, `voice_minimized_call_bar.dart`,
`voice_call_settings_section.dart`, `voice_call_overlay.dart`) needs changes
to keep compiling; wiring live dynamics is additive.

**Merge status (visuals branch):** `VoiceAvatarView` now reads the nearest
`VoiceAvatarVisualScope` when neither `dynamics` nor a per-field override is
passed and maps the live `VoiceVisualSignal` frame through
`VoiceAvatarVisualFrame.toDynamics()`: `energy` → `voiceLevel`,
`VoiceThinkingLevel` → `VoiceAvatarThinkingLevel`, and each monotonic
`interruptPulse` counter increment → a one-frame `1..0` rising edge so repeated
real barge-ins each trigger once. `VoiceCallBody` and `VoiceMinimizedCallBar`
already mount the scope, so full-screen, expanded and minimized avatars respond
to the real signal. Picker/settings previews have no live call signal and keep
their baseline preview behavior; explicit `dynamics`/overrides still win.

## Asset mapping

Exact bytes copied from the owner handoff
(`/run/media/zeke/New Development/Kelivo-approved-handoff-20261229/avatars/`),
verified by SHA-256 in tests against the handoff manifest. Filenames are
normalized for asset bundles; artwork is untouched. All nine GIFs are
**GIF89a**, **infinite loop** (NETSCAPE2.0 loop count `0`), full-canvas RGB
(no transparency), with a single uniform frame delay per GIF.

| `VoiceAvatarId` | Repo asset | Handoff file | Dimensions | Frames | Frame delay | Loop duration | Authored background |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `kelivo` | `assets/avatars/kelivo_iris.gif` | `Kelivo default iris matched size.gif` | 320×320 | 96 | 50 ms | 4.80 s | white |
| `deepseek` | `assets/avatars/deepseek_whale.gif` | `Kelivo DeepSeek whale matched size.gif` | 320×320 | 64 | 70 ms | 4.48 s | white |
| `lavenderLotus` | `assets/avatars/lavender_lotus.gif` | `Kelivo lavender lotus matched size.gif` | 320×320 | 60 | 90 ms | 5.40 s | white |
| `coralBlossom` | `assets/avatars/coral_blossom.gif` | `Kelivo coral blossom matched size.gif` | 320×320 | 72 | 70 ms | 5.04 s | white |
| `earth` | `assets/avatars/earth.gif` | `Kelivo Earth distinct city lights.gif` | 256×256 | 640 | 200 ms | 128.00 s | white |
| `sun` | `assets/avatars/sun.gif` | `Kelivo Sun diffuse glow lower breaking flares.gif` | 360×360 | 64 | 60 ms | 3.84 s | white |
| `galaxy` | `assets/avatars/galaxy.gif` | `Kelivo tilted galaxy slow pulse.gif` | 320×320 | 128 | 180 ms | 23.04 s | white |
| `plasmaGlobe` | `assets/avatars/plasma_globe.gif` | `Kelivo plasma globe rim glow and core pulse.gif` | 330×330 | 80 | 80 ms | 6.40 s | white |
| `lavaLamp` | `assets/avatars/lava_lamp.gif` | `Kelivo lava lamp adaptive slim frame.gif` | 240×360 | 180 | 200 ms | 36.00 s | black |
| `robot` | none — original code-drawn (`isProcedural: true`) | n/a | 320×320 nominal (vector) | 1 | 1000 ms clock | n/a | light blue gradient tile |

The robot is the original tenth option. It is painted procedurally in
`voice_avatar_robot_painter.dart` from the pose model in
`voice_avatar_robot.dart`, has no bundled GIF (empty `assetPath`), and is
listed under `proceduralAvatars` in `docs/voice/avatars/ASSET-MANIFEST.json`.
It shares the same matched square footprint and picker slot as the other
avatars and paints a self-contained rounded light-blue tile.

SHA-256 values, byte sizes, and the full 21-asset handoff inspection record are
in `docs/voice/avatars/ASSET-MANIFEST.json`. The two Kelivo references
(`kelivo_original_icon.png`, three-speed `kelivo_combined_iris_3speed.gif`) and
the two approved mockups are copied under `docs/voice/avatars/reference/`
(not bundled) for provenance.

### License

All nine GIF avatars (and the Kelivo icon / combined iris reference) are
original owner-approved Kelivo artwork delivered in the
`Kelivo-approved-handoff-20261229` handoff. They are project-proprietary with
no third-party license or attribution requirement. No external/public assets
were downloaded.

The tenth avatar (`robot`) is original Kelivo artwork drawn entirely in code
on this branch (2026-12-30): a friendly compact robot with blue/cyan glow and
multicolour LED accents. It contains no third-party character, asset, or
license and is project-proprietary like the rest.

## Footprints

Every avatar occupies the same matched **square** footprint slot, so layout
never shifts horizontally or vertically when switching avatars:

- all ten avatars (nine GIFs plus the robot) reserve `size × size`
  (`VoiceAvatarSpec.footprintFor`);
- the lava lamp paints its approved slim 240×360 frame (2/3 width) centered
  inside that slot (`VoiceAvatarSpec.artworkSizeFor(size)` = `2/3 size × size`),
  so its narrow rectangular frame is preserved without changing the slot;
- `size == null`: the widget uses a square `AspectRatio(1.0)` inside its
  constraints, and `BoxFit` centers the artwork inside the box.

This matches the cross-branch UI contract from the UI branch's former
placeholder shim (removed at merge: "the real lava-lamp keeps its slim 240x360
frame inside this box").

Approved GIFs are opaque on their authored background (white; black for lava
lamp; dark circles for Sun/Galaxy/Plasma). Pass `borderRadius` to clip them
into a rounded tile when composing on dark surfaces such as the minimized bar.

## Behavior per avatar

All GIF motion uses exact approved GIF frames decoded at native resolution
through a streaming `ui.Codec` frame source (only the presented frame is kept
in memory; no re-encoding, no resampling of artwork). The robot is painted
procedurally each frame from its pose model. The playback and modulation clocks
are advanced only from the widget's UI vsync `Ticker` — nothing runs on the
audio thread, and the ticker is stopped whenever the avatar is holding.

| Avatar | Approved animation retained | Activity behavior |
| --- | --- | --- |
| **Kelivo** | Actual Kelivo logo: breathing iris + orbiting light (96 frames, 4.8 s). | Whole approved loop rate `1.0×–4.0×`, matching the three-speed combined iris reference: 4.8 s orbit at light work (intensity 0), 2.4 s at intensity 1/3, 1.2 s at intensity 1. |
| **DeepSeek** | Gentle whale motion, water splashes, tiny blink. | Rate `1.0×–1.8×`. |
| **Lavender Lotus** | Individual petal bloom cycle. | Rate `1.0×–1.8×`. |
| **Coral Blossom** | Hinged petal flutter, color pops, subtle pollen. | Rate `1.0×–1.8×`. |
| **Earth** | Continuous one-way 128 s rotation, independent erratic translucent mist, bright city lights across the smaller softly graded night side, grounded shadow. | Rate `1.0×–1.4×` (128 s per revolution at light work, ~91 s at peak); never reverses. |
| **Sun** | Pulsing sphere, diffuse halo, short breaking flares. | Rate `1.0×–1.8×`. |
| **Galaxy** | Tilted disk, slow breathing and gentle rotation, shooting stars. | Rate `1.0×–2.0×`; shooting-star density per second scales with the rate (2× at peak). |
| **Plasma Globe** | Independent electrical filaments, broad rim glow, pulsing red core. | Approved-cycle window selected by activity band: sparse frames `56..79` (`1.0×`, ~1 437 filament px), full loop `0..79` (`1.1×`, ~2 018 px), dense frames `8..47` (`1.25×`, ~2 385 px). Enter thresholds 0.30 / 0.67 with hysteresis (exit 0.24 / 0.60); windows loop forward. |
| **Lava Lamp** | Large slowly merging/separating wax blobs in the final slim 240×360 frame. | Activity bands with color hold: **blue** frames `0..18` (`1.0×`), **green** `28..46` (`1.05×`), **yellow** `48..59` (`1.10×`), **red** `70..112` (`1.25×`, large blobs). Windows ping-pong (merge/separate) within the band; hysteresis holds color during sustained work (up 0.32/0.54/0.74, down 0.24/0.46/0.66); band changes enter at the up/down edge frame so color moves up or down with real activity. |
| **Robot** | Original friendly compact robot drawn in code: rounded light-blue tile, dark visor with expressive eyes, LED equalizer mouth, chest panel with multicolour LEDs/core, antenna, ear pods, arms with wrist LEDs. | Idle/inactive/uncertain: absolutely still (no idle motion) with a subtle static dim glow/ring indicator. Talking: LED mouth follows `voiceLevel`, varied beat-selected dance from eight hand-authored moves with smooth transitions and deterministic blinking so it does not repeat one loop; beat rate rises with voice. Thinking: `quick` (focused eyes, 1 orbit ring, processing dots), `deep` (scanning eyes, 2 orbit rings, faster arms, small sparks), `extreme` (3 orbit rings, scan mouth, fast scanning, bright sparks/glow). Barge-in: wide friendly eyes, perked antenna, open arms, smile, small hop. |

Why not always play the raw GIF straight through?

- Kelivo's orbital speed must change independently of the approved base timing;
  the approved three-speed reference is the same loop at 1× / 2× / 4×.
- Lava lamp must **hold** blue/green/yellow/red during sustained work and
  change with activity; the raw 36 s GIF cycles through every color on its own.
- Plasma globe must show **more filaments** at higher activity; filament count
  in the raw GIF is periodic, so activity selects approved density windows.

In those three cases the widget still renders **exact approved frames** from
the approved GIF; only the frame selection/rate is activity-driven. All other
avatars play their approved loop in order and only scale playback speed.

## Freeze / resume / uncertain guarantee

- `VoiceAvatarPlaybackModel` advances only when `active == true` and
  `activity` is finite and `>= 0`.
- `active == false`: ticker stops; frame index and fractional position are
  untouched. On resume the next tick continues from that position.
- `activity` is `NaN`, infinite, or negative: treated as uncertain (even with
  `active: true`); ticker stops and the exact presented frame is held.
- Any non-finite or negative dynamics value (`voiceLevel`, `interruptPulse`)
  marks the dynamics uncertain and holds the exact current state just like
  `activity: NaN`.
- While holding, the modulation clock (pulse scale/phase, sun flares, bloom,
  pollen, stars, filament/lava/orbit boosts, interrupt acknowledgment) is
  frozen too, so the avatar freezes on the exact visible frame including all
  layers and resumes from the same point.
- Platform reduced motion (`MediaQuery.disableAnimations`) is treated as
  inactive: a reduced-motion avatar never engages and its ticker is not
  started.
- In-flight frame decodes are cancellation-aware: if the avatar freezes mid
  decode, the pending frame is discarded and the presented frame cannot change
  while frozen.
- `VoiceAvatarPositionStore.shared` records each avatar's exact position, so
  swapping between the full-screen view and the minimized bar (different
  widget mounts) resumes the same frame and position.

## Integration checklist for the voice page

1. Register one `VoiceAvatarStore` above both layouts and start `load()`
   (Provider or `VoiceAvatarScope`).
2. In `_buildFullCall`, compute `final signal = resolver.fromController(controller)`
   inside the existing `ListenableBuilder`, and place
   `VoiceAvatarView(avatar: selected, active: signal.shouldAnimate, activity: signal.intensity, ...)`
   in the upper-right of the full-screen layout.
3. In `_MinimizedCallBar`, use the same selected avatar and signal in place of
   the robot, sized to the bar.
4. Add `VoiceAvatarPicker` (or custom tiles calling `store.select`) to
   settings/avatar selection; default remains Kelivo.
5. Do not drive `active`/`activity` from timers, fake progress, or random
   values; pass the resolver output (or `active: false` when no verified
   controller exists).
6. Pass verified live dynamics (`voiceLevel`, `thinkingLevel`,
   `interruptPulse` from `VoiceAvatarDynamicsResolver`) through the optional
   `dynamics` prop or the per-field overrides; pass `voiceLevel: NaN` when no
   verified voice level is available so the avatar holds. The live signal
   worker wires `VoiceVisualSignal` into these optional props after merge.

## Verification

Focused tests live in `test/features/voice/avatars/` and cover asset mapping /
SHA-256 integrity / GIF dimensions / frame delay / infinite loop / footprint
(ten avatars incl. procedural robot), verified activity mapping, freeze-resume-
frame-hold, Kelivo three-speed orbit, Earth 128 s one-way rotation, Galaxy
density scaling, Lava band color hold / hysteresis / blob motion, Plasma
filament density ordering, animator cancellation and position resume, store
persistence, widget footprint/semantics/picker behavior, plus the responsive
dynamics layer:

- `voice_avatar_dynamics_test.dart`: thinking quick/deep/extreme progression
  (reasoning, tool count/keys, elapsed), barge-in pulse decay/expiry, uncertain
  hold signals, per-avatar activity gains, default baseline preservation;
- `voice_avatar_modulation_test.dart`: sun pulse amplitude/flare count+speed,
  lotus/coral bloom/pollen/colour pop, galaxy stars, plasma/lava/orbit boosts,
  exact idle freeze/resume, interruption rising-edge acknowledgment, robot
  pulse-free modulation, deterministic outputs;
- `voice_avatar_effects_test.dart`: rendered sun flares/halo growth over time,
  lotus/coral pollen timing, every GIF avatar effects layer, cool non-angry
  interrupt ripple, no effects on idle;
- `voice_avatar_robot_test.dart`: robot idle static pose across time, varied
  talking dances/blinks/voice mouth, quick/deep/extreme pose progression,
  friendly interrupt pose, pixel renders for idle stillness/glow, talking
  variation, thinking levels, interrupt acknowledgment, tiny/large sizes;
- `voice_avatar_robot_widget_test.dart`: idle no-ticker, active animation
  stop/restart, optional `dynamics` + per-field override wiring, reduced
  motion never engages/resumes, picker ten options with live robot preview,
  robot selection persistence/restore.

## Known limitations / notes

- Approved GIFs are opaque rectangles (white / black / dark-circle art on
  white); transparency was not re-authored to keep the exact approved artwork.
- Loading the Earth GIF retains its 16.8 MB encoded bytes while an Earth avatar
  or picker thumbnail is mounted (only one decoded frame is held per widget).
- Decoding uses the engine image decoder; no on-device performance profiling
  was performed in this branch (the Pixel was intentionally not touched).
- The `VoiceVisualSignal` worker mounts `VoiceAvatarVisualScope` around the
  call body and minimized bar; `VoiceAvatarView` consumes that scope when no
  explicit dynamics are passed (see merge notes above).
- The robot is procedurally drawn (no bundled raster/GIF); its exact
  appearance is not part of the owner-approved handoff bytes and can be tuned
  in `voice_avatar_robot_painter.dart` without touching the nine GIF assets.
