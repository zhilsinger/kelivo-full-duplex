import 'package:flutter/foundation.dart';

import 'voice_avatar_assets.dart';
import 'voice_avatar_dynamics.dart';
import 'voice_avatar_id.dart';

/// How an avatar's approved GIF frames are sequenced.
enum VoiceAvatarMotionKind {
  /// Play the approved loop in order, scaling the playback rate with verified
  /// workload (never reversing).
  loop,

  /// Play a frame window of the approved lava-lamp cycle selected by the
  /// current activity band; each window ping-pongs so wax blobs keep slowly
  /// merging and separating while the color is held.
  lavaLamp,

  /// Play a filament-density frame window of the approved plasma-globe cycle
  /// selected by the current activity band.
  plasmaGlobe,
}

/// One activity band backed by an inclusive frame window of the approved GIF.
@immutable
class VoiceAvatarBand {
  const VoiceAvatarBand({
    required this.label,
    required this.startFrame,
    required this.endFrame,
    required this.rate,
    required this.pingPong,
    this.enterAbove,
    this.exitBelow,
  }) : assert(startFrame >= 0),
       assert(endFrame >= startFrame);

  final String label;

  /// Inclusive first / last source frame from the approved GIF cycle.
  final int startFrame;
  final int endFrame;

  /// Playback speed multiplier relative to the approved GIF timing.
  final double rate;

  /// When true the window plays forward then backward (blob merge/separate);
  /// when false it loops forward and wraps (electrical filament boil).
  final bool pingPong;

  /// Intensity at which the previous (lower) band upgrades into this band.
  final double? enterAbove;

  /// Intensity below which this band downgrades into the previous band.
  /// Must be lower than [enterAbove] to provide hysteresis (color hold).
  final double? exitBelow;

  int get frameCount => endFrame - startFrame + 1;

  /// Maps a monotonic phase (in source frames) to a frame in this window.
  int frameAt(double phaseFrames) {
    final span = frameCount - 1;
    if (span <= 0) return startFrame;
    if (pingPong) {
      final period = 2.0 * span;
      var t = phaseFrames % period;
      if (t < 0) t += period;
      final offset = t <= span ? t : period - t;
      return startFrame + offset.floor().clamp(0, span);
    }
    final len = frameCount;
    var t = phaseFrames % len;
    if (t < 0) t += len;
    return startFrame + t.floor().clamp(0, len - 1);
  }
}

/// Playback behavior for one avatar.
@immutable
class VoiceAvatarPlaybackProfile {
  const VoiceAvatarPlaybackProfile.loop({
    required this.minRate,
    required this.maxRate,
  }) : kind = VoiceAvatarMotionKind.loop,
       bands = const <VoiceAvatarBand>[],
       assert(minRate > 0),
       assert(maxRate >= minRate);

  const VoiceAvatarPlaybackProfile.banded({
    required this.kind,
    required this.bands,
  }) : minRate = 1.0,
       maxRate = 1.0,
       assert(kind != VoiceAvatarMotionKind.loop);

  final VoiceAvatarMotionKind kind;
  final double minRate;
  final double maxRate;
  final List<VoiceAvatarBand> bands;

  bool get isLoop => kind == VoiceAvatarMotionKind.loop;

  /// Linear rate mapping for loop avatars. Intensity 0 keeps the exact
  /// approved timing (1x); intensity 1 reaches [maxRate].
  double rateAt(double intensity) {
    final clamped = intensity.isFinite ? intensity.clamp(0.0, 1.0) : 0.0;
    return minRate + (maxRate - minRate) * clamped;
  }
}

/// Approved lava-lamp activity bands.
///
/// Frame windows were selected from the approved 180-frame (36 s) adaptive
/// cycle, whose color walks blue (0-20) -> green (25-46) -> yellow (48-58) ->
/// red (64-116) -> yellow -> green -> blue:
/// - blue   [0..18]   mellow blue liquid, slow top blob / bottom pool.
/// - green  [28..46]  green, blob descending, merging and separating.
/// - yellow [48..59]  yellow, large slow blobs.
/// - red    [70..112] red heavy-work window with large merging blobs and a
///   modestly faster rate (1.25x).
///
/// Thresholds have a dead band (hysteresis) so a sustained workload holds its
/// color instead of flapping at a boundary.
const List<VoiceAvatarBand> lavaLampBands = <VoiceAvatarBand>[
  VoiceAvatarBand(
    label: 'blue',
    startFrame: 0,
    endFrame: 18,
    rate: 1.0,
    pingPong: true,
  ),
  VoiceAvatarBand(
    label: 'green',
    startFrame: 28,
    endFrame: 46,
    rate: 1.05,
    pingPong: true,
    enterAbove: 0.32,
    exitBelow: 0.24,
  ),
  VoiceAvatarBand(
    label: 'yellow',
    startFrame: 48,
    endFrame: 59,
    rate: 1.10,
    pingPong: true,
    enterAbove: 0.54,
    exitBelow: 0.46,
  ),
  VoiceAvatarBand(
    label: 'red',
    startFrame: 70,
    endFrame: 112,
    rate: 1.25,
    pingPong: true,
    enterAbove: 0.74,
    exitBelow: 0.66,
  ),
];

/// Approved plasma-globe filament windows.
///
/// Filament pixel counts measured across the approved 80-frame loop:
/// frames 56-79 average ~1437 bright filament pixels (sparse), the full loop
/// averages ~2018, and frames 8-47 average ~2385 (dense). Selecting the
/// window from verified activity therefore shows progressively more
/// independent filaments as workload rises while using exact approved frames.
const List<VoiceAvatarBand> plasmaGlobeBands = <VoiceAvatarBand>[
  VoiceAvatarBand(
    label: 'sparse',
    startFrame: 56,
    endFrame: 79,
    rate: 1.0,
    pingPong: false,
  ),
  VoiceAvatarBand(
    label: 'medium',
    startFrame: 0,
    endFrame: 79,
    rate: 1.10,
    pingPong: false,
    enterAbove: 0.30,
    exitBelow: 0.24,
  ),
  VoiceAvatarBand(
    label: 'dense',
    startFrame: 8,
    endFrame: 47,
    rate: 1.25,
    pingPong: false,
    enterAbove: 0.67,
    exitBelow: 0.60,
  ),
];

/// Playback profile per avatar.
///
/// Loop max rates are modest, verified-workload speed-ups of the approved GIF:
/// - Kelivo: 1.0x-4.0x matches the approved three-speed combined iris
///   reference (4.8 s orbit at light work / intensity 0, 2.4 s at intensity
///   1/3, 1.2 s at intensity 1).
/// - Earth: 1.0x-1.4x keeps the approved 128 s one-way rotation at light
///   activity and never reverses.
/// - Galaxy: 1.0x-2.0x doubles the temporal shooting-star density at peak
///   workload.
const Map<VoiceAvatarId, VoiceAvatarPlaybackProfile> _profiles =
    <VoiceAvatarId, VoiceAvatarPlaybackProfile>{
      VoiceAvatarId.kelivo: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 4.0,
      ),
      VoiceAvatarId.deepseek: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 1.8,
      ),
      VoiceAvatarId.lavenderLotus: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 1.8,
      ),
      VoiceAvatarId.coralBlossom: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 1.8,
      ),
      VoiceAvatarId.earth: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 1.4,
      ),
      VoiceAvatarId.sun: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 1.8,
      ),
      VoiceAvatarId.galaxy: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 2.0,
      ),
      VoiceAvatarId.plasmaGlobe: VoiceAvatarPlaybackProfile.banded(
        kind: VoiceAvatarMotionKind.plasmaGlobe,
        bands: plasmaGlobeBands,
      ),
      VoiceAvatarId.lavaLamp: VoiceAvatarPlaybackProfile.banded(
        kind: VoiceAvatarMotionKind.lavaLamp,
        bands: lavaLampBands,
      ),
      // Procedural robot: no GIF frames; the modulation clock drives its
      // movement. The loop profile keeps the shared API shape and lets the
      // effective workload scale its animation clock the same way.
      VoiceAvatarId.robot: VoiceAvatarPlaybackProfile.loop(
        minRate: 1.0,
        maxRate: 2.0,
      ),
    };

/// Returns the playback profile for [id].
VoiceAvatarPlaybackProfile voiceAvatarPlaybackProfile(VoiceAvatarId id) {
  final profile = _profiles[id];
  assert(profile != null, 'Missing VoiceAvatarPlaybackProfile for $id');
  return profile!;
}

/// Serializable playback position so the full-screen and minimized layouts
/// (separate widget mounts) resume the same approved frame and position.
@immutable
class VoiceAvatarPlaybackSnapshot {
  const VoiceAvatarPlaybackSnapshot({
    required this.loopPositionUs,
    required this.bandIndex,
    required this.bandPhaseFrames,
  });

  final double loopPositionUs;
  final int bandIndex;
  final double bandPhaseFrames;
}

/// Pure, deterministic playback clock for one avatar.
///
/// It only moves when the widget signal is both active and certain:
/// - `active == false` -> freeze at the exact current frame;
/// - non-finite or negative `activity` -> uncertain signal -> hold the frame;
/// - while holding, fractional position is retained so resuming continues
///   from the same position (never restarts, never skips ahead).
///
/// The model is intentionally independent of Flutter's image decoding and
/// audio pipeline so it can be unit-tested and driven from the UI vsync
/// ticker only.
class VoiceAvatarPlaybackModel {
  VoiceAvatarPlaybackModel({required this.avatar})
    : spec = voiceAvatarSpec(avatar),
      profile = voiceAvatarPlaybackProfile(avatar) {
    _frameIndex = _computeFrame();
  }

  final VoiceAvatarId avatar;
  final VoiceAvatarSpec spec;
  final VoiceAvatarPlaybackProfile profile;

  double _positionUs = 0;
  int _bandIndex = 0;
  double _bandPhaseFrames = 0;
  int _frameIndex = 0;
  bool _active = false;
  bool _certain = false;
  double _intensity = 0;
  VoiceAvatarDynamics _dynamics = VoiceAvatarDynamics.idle;

  /// Currently presented source frame index in the approved GIF.
  int get frameIndex => _frameIndex;

  /// Loop-mode position inside one approved cycle (microseconds).
  double get loopPositionUs => _positionUs;

  /// Current band index for banded avatars (0 for loop avatars).
  int get bandIndex => _bandIndex;

  /// Monotonic phase in source frames for banded avatars.
  double get bandPhaseFrames => _bandPhaseFrames;

  /// True while the animation must hold its current frame.
  bool get isHolding => !(_active && _certain);

  bool get isActive => _active;
  bool get isCertain => _certain;

  /// Last accepted effective workload intensity in 0..1 (verified activity
  /// plus any optional voice/thinking dynamics).
  double get intensity => _intensity;

  /// Last accepted dynamics input (defaults to [VoiceAvatarDynamics.idle]).
  VoiceAvatarDynamics get dynamics => _dynamics;

  /// Current band for banded avatars, `null` for loop avatars.
  VoiceAvatarBand? get currentBand =>
      profile.bands.isEmpty ? null : profile.bands[_bandIndex];

  /// Effective playback rate multiplier (0 while holding).
  double get rate {
    if (isHolding) return 0;
    if (profile.isLoop) return profile.rateAt(_intensity);
    return currentBand!.rate;
  }

  /// Applies a widget signal plus optional verified dynamics.
  ///
  /// Returns true when the visible frame changed immediately (a lava/plasma
  /// band switch). Uncertain signals (`NaN`, infinite, negative activity or
  /// non-finite/negative dynamics) hold the current frame without changing
  /// band or position; `active == false` freezes at the current frame.
  ///
  /// With the default [VoiceAvatarDynamics.idle] the effective intensity is
  /// exactly the sanitized `activity`, preserving every approved baseline
  /// speed/band.
  bool applySignal({
    required bool active,
    double activity = 0.0,
    VoiceAvatarDynamics dynamics = VoiceAvatarDynamics.idle,
  }) {
    final sanitized = sanitizeVoiceAvatarActivity(activity);
    final certain = !sanitized.isNaN && dynamics.isCertain;
    _active = active;
    _certain = certain;
    if (!certain || !active) return false;

    _dynamics = dynamics;
    _intensity = effectiveVoiceAvatarActivity(
      avatar: avatar,
      activity: sanitized,
      dynamics: dynamics,
    );
    if (profile.bands.isEmpty) return false;

    final next = _resolveBand(_intensity, _bandIndex);
    if (next == _bandIndex) return false;
    final previousFrame = _frameIndex;
    _enterBand(next, movingUp: next > _bandIndex);
    _frameIndex = _computeFrame();
    return _frameIndex != previousFrame;
  }

  /// Advances the playback clock by [delta]. Does nothing while holding or
  /// for non-positive deltas. Returns true when the frame index changed.
  bool advance(Duration delta) {
    if (delta <= Duration.zero || isHolding) return false;
    final previousFrame = _frameIndex;
    final dtUs = delta.inMicroseconds.toDouble();

    if (profile.isLoop) {
      final totalUs =
          spec.frameDurationMs * 1000.0 * spec.frameCount.toDouble();
      final next = _positionUs + dtUs * profile.rateAt(_intensity);
      _positionUs = next % totalUs;
      if (_positionUs < 0) _positionUs += totalUs;
    } else {
      final band = currentBand!;
      final frameUs = spec.frameDurationMs * 1000.0;
      _bandPhaseFrames += dtUs * band.rate / frameUs;
      final period = band.pingPong
          ? 2.0 * (band.frameCount - 1)
          : band.frameCount.toDouble();
      if (period > 0) {
        _bandPhaseFrames = _bandPhaseFrames % period;
        if (_bandPhaseFrames < 0) _bandPhaseFrames += period;
      }
    }

    _frameIndex = _computeFrame();
    return _frameIndex != previousFrame;
  }

  /// Captures the exact position for cross-layout resume.
  VoiceAvatarPlaybackSnapshot snapshot() => VoiceAvatarPlaybackSnapshot(
    loopPositionUs: _positionUs,
    bandIndex: _bandIndex,
    bandPhaseFrames: _bandPhaseFrames,
  );

  /// Restores a snapshot while keeping the signal holding until the next
  /// [applySignal].
  void restore(VoiceAvatarPlaybackSnapshot snapshot) {
    if (!snapshot.loopPositionUs.isFinite ||
        !snapshot.bandPhaseFrames.isFinite) {
      return;
    }
    final totalUs = spec.frameDurationMs * 1000.0 * spec.frameCount;
    var loop = snapshot.loopPositionUs % totalUs;
    if (loop < 0) loop += totalUs;
    _positionUs = loop;

    if (profile.bands.isNotEmpty) {
      final index = snapshot.bandIndex.clamp(0, profile.bands.length - 1);
      _bandIndex = index;
      final band = profile.bands[index];
      final period = band.pingPong
          ? 2.0 * (band.frameCount - 1)
          : band.frameCount.toDouble();
      var phase = snapshot.bandPhaseFrames;
      if (phase < 0) phase = 0;
      _bandPhaseFrames = period > 0 ? phase % period : 0;
    }
    _frameIndex = _computeFrame();
  }

  int _computeFrame() {
    if (profile.isLoop) {
      final frameUs = spec.frameDurationMs * 1000.0;
      final raw = (_positionUs / frameUs).floor() % spec.frameCount;
      return raw < 0 ? raw + spec.frameCount : raw;
    }
    final band = profile.bands[_bandIndex];
    return band.frameAt(_bandPhaseFrames);
  }

  int _resolveBand(double intensity, int current) {
    final bands = profile.bands;
    var band = current.clamp(0, bands.length - 1);
    while (band < bands.length - 1 &&
        intensity >= bands[band + 1].enterAbove!) {
      band++;
    }
    while (band > 0 && intensity < bands[band].exitBelow!) {
      band--;
    }
    return band;
  }

  void _enterBand(int next, {required bool movingUp}) {
    _bandIndex = next;
    final band = profile.bands[next];
    if (!movingUp && band.pingPong && band.frameCount > 1) {
      // Entering on a lower workload: start at the window's high-work edge and
      // travel back down ("move up or down as the actual activity changes").
      _bandPhaseFrames = (band.frameCount - 1).toDouble();
    } else {
      _bandPhaseFrames = 0.0;
    }
  }
}

/// Clamps a valid activity value to `0..1`; returns `NaN` for an uncertain
/// signal (non-finite or negative).
double sanitizeVoiceAvatarActivity(double activity) {
  if (!activity.isFinite || activity < 0) return double.nan;
  return activity.clamp(0.0, 1.0).toDouble();
}
