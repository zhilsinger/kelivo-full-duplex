import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Visual phase of a full-duplex voice session.
///
/// Mirrors the engine/controller states with only the distinctions the voice
/// visual layer (wave line, avatar dynamics) needs; it deliberately lives in
/// this file so the signal layer has no import cycle with the engine or the
/// session controller.
enum VoiceVisualPhase {
  idle,
  starting,
  listening,
  transcribing,
  thinking,
  speaking,
  paused,
  error,
}

/// Deterministic thinking-depth bucket derived from verified app signals.
///
/// This is a qualitative bucket, never a fabricated percentage:
/// - [none]: the assistant is not working (idle, listening, speaking, paused).
/// - [quick]: working without reasoning, tool calls or long duration.
/// - [deep]: reasoning ("Deep Thinking") active, a tool call/activity, or
///   working for at least [VoiceThinkingLevelPolicy.deepDurationThreshold].
/// - [extreme]: multi-step tool work (>= [VoiceThinkingLevelPolicy.extremeToolCalls]
///   tool calls), reasoning lasting at least
///   [VoiceThinkingLevelPolicy.deepReasoningThreshold], tool work lasting at
///   least [VoiceThinkingLevelPolicy.toolWorkExtremeThreshold], or working for
///   at least [VoiceThinkingLevelPolicy.extremeDurationThreshold].
enum VoiceThinkingLevel { none, quick, deep, extreme }

/// Verified inputs used to classify the current thinking depth.
///
/// Every field is observed from the live session or the streaming chat
/// snapshot; nothing is estimated. All durations are clamped to non-negative
/// values and tool counts to non-negative integers before classification.
@immutable
class VoiceThinkingInput {
  const VoiceThinkingInput({
    this.working = false,
    this.reasoningActive = false,
    this.reasoningElapsed = Duration.zero,
    this.toolCalls = 0,
    this.workingElapsed = Duration.zero,
  });

  const VoiceThinkingInput.none()
    : working = false,
      reasoningActive = false,
      reasoningElapsed = Duration.zero,
      toolCalls = 0,
      workingElapsed = Duration.zero;

  /// Whether the assistant is currently in its working/thinking phase.
  final bool working;

  /// Whether a reasoning ("Deep Thinking") block is actively streaming.
  final bool reasoningActive;

  /// How long the active reasoning block has been streaming.
  final Duration reasoningElapsed;

  /// Observed tool-call parts in the active reply snapshot.
  final int toolCalls;

  /// How long the assistant has been working on the current turn.
  final Duration workingElapsed;

  @override
  String toString() =>
      'VoiceThinkingInput(working: $working, reasoningActive: '
      '$reasoningActive, reasoningElapsed: $reasoningElapsed, toolCalls: '
      '$toolCalls, workingElapsed: $workingElapsed)';
}

/// Reply probe snapshot supplied by the host chat layer for thinking depth.
///
/// The chat page maps its streaming message snapshot (reasoning text/timers,
/// tool-call parts) to this small immutable value; the voice layer never
/// reaches into chat state itself.
@immutable
class VoiceReplyActivity {
  const VoiceReplyActivity({
    this.reasoningActive = false,
    this.reasoningElapsed = Duration.zero,
    this.toolCalls = 0,
  });

  static const VoiceReplyActivity none = VoiceReplyActivity();

  final bool reasoningActive;
  final Duration reasoningElapsed;
  final int toolCalls;
}

/// Pure, deterministic mapping from [VoiceThinkingInput] to a
/// [VoiceThinkingLevel]. Kept as a standalone policy so the mapping is
/// documented in one place and unit-testable without timers.
abstract final class VoiceThinkingLevelPolicy {
  /// Working with no reasoning/tool activity for this long counts as deep.
  static const Duration deepDurationThreshold = Duration(seconds: 4);

  /// Working for this long counts as extreme even without observed steps.
  static const Duration extremeDurationThreshold = Duration(seconds: 20);

  /// Active reasoning lasting this long counts as extreme.
  static const Duration deepReasoningThreshold = Duration(seconds: 8);

  /// Tool work lasting this long counts as extreme.
  static const Duration toolWorkExtremeThreshold = Duration(seconds: 8);

  /// Observed tool-call parts at or above this count mean multi-step work.
  static const int extremeToolCalls = 2;

  static VoiceThinkingLevel resolve(
    VoiceThinkingInput input, {
    required bool toolActivityActive,
  }) {
    if (!input.working) return VoiceThinkingLevel.none;
    final reasoningElapsed = input.reasoningElapsed.isNegative
        ? Duration.zero
        : input.reasoningElapsed;
    final workingElapsed = input.workingElapsed.isNegative
        ? Duration.zero
        : input.workingElapsed;
    final toolCalls = input.toolCalls < 0 ? 0 : input.toolCalls;
    final extreme =
        toolCalls >= extremeToolCalls ||
        (input.reasoningActive && reasoningElapsed >= deepReasoningThreshold) ||
        (toolCalls >= 1 && workingElapsed >= toolWorkExtremeThreshold) ||
        workingElapsed >= extremeDurationThreshold;
    if (extreme) return VoiceThinkingLevel.extreme;
    final deep =
        input.reasoningActive ||
        toolCalls >= 1 ||
        toolActivityActive ||
        workingElapsed >= deepDurationThreshold;
    if (deep) return VoiceThinkingLevel.deep;
    return VoiceThinkingLevel.quick;
  }
}

/// Immutable snapshot of the verified voice-visual signal.
///
/// Levels are normalized `0..1` and smoothed by
/// [VoiceVisualSignalController]. `micLevelCertain` /
/// `assistantLevelCertain` report whether a live source sample arrived within
/// the hold window; missing or uncertain sources hold the last value and then
/// decay to calm, never inventing motion.
@immutable
class VoiceVisualSignal {
  const VoiceVisualSignal({
    required this.phase,
    required this.micLevel,
    required this.assistantLevel,
    required this.micLevelCertain,
    required this.assistantLevelCertain,
    required this.thinkingLevel,
    required this.interruptPulse,
  });

  /// Silent/idle baseline: calm line, no waves, no interrupt.
  const VoiceVisualSignal.silent()
    : phase = VoiceVisualPhase.idle,
      micLevel = 0,
      assistantLevel = 0,
      micLevelCertain = false,
      assistantLevelCertain = false,
      thinkingLevel = VoiceThinkingLevel.none,
      interruptPulse = 0;

  final VoiceVisualPhase phase;

  /// Smoothed user microphone energy (`0..1`, from real capture RMS).
  final double micLevel;

  /// Smoothed assistant playback energy (`0..1`, from real output PCM RMS).
  final double assistantLevel;

  /// True while live user-level samples are arriving for an active call.
  final bool micLevelCertain;

  /// True while live assistant playback-level samples are arriving.
  final bool assistantLevelCertain;

  /// Deterministic thinking-depth bucket for avatar rendering.
  final VoiceThinkingLevel thinkingLevel;

  /// Monotonic counter incremented on every real user interruption
  /// (barge-in or stopping assistant speech). Widgets react to changes.
  final int interruptPulse;

  bool get idle => phase == VoiceVisualPhase.idle;

  bool get active => switch (phase) {
    VoiceVisualPhase.starting ||
    VoiceVisualPhase.listening ||
    VoiceVisualPhase.transcribing ||
    VoiceVisualPhase.thinking ||
    VoiceVisualPhase.speaking => true,
    VoiceVisualPhase.idle ||
    VoiceVisualPhase.paused ||
    VoiceVisualPhase.error => false,
  };

  bool get listening => phase == VoiceVisualPhase.listening;
  bool get speaking => phase == VoiceVisualPhase.speaking;
  bool get thinking => phase == VoiceVisualPhase.thinking;

  /// Assistant work in flight: generating/thinking or speaking.
  bool get working =>
      phase == VoiceVisualPhase.thinking || phase == VoiceVisualPhase.speaking;

  bool get paused => phase == VoiceVisualPhase.paused;

  VoiceVisualSignal copyWith({
    VoiceVisualPhase? phase,
    double? micLevel,
    double? assistantLevel,
    bool? micLevelCertain,
    bool? assistantLevelCertain,
    VoiceThinkingLevel? thinkingLevel,
    int? interruptPulse,
  }) {
    return VoiceVisualSignal(
      phase: phase ?? this.phase,
      micLevel: micLevel ?? this.micLevel,
      assistantLevel: assistantLevel ?? this.assistantLevel,
      micLevelCertain: micLevelCertain ?? this.micLevelCertain,
      assistantLevelCertain:
          assistantLevelCertain ?? this.assistantLevelCertain,
      thinkingLevel: thinkingLevel ?? this.thinkingLevel,
      interruptPulse: interruptPulse ?? this.interruptPulse,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is VoiceVisualSignal &&
      other.phase == phase &&
      other.micLevel == micLevel &&
      other.assistantLevel == assistantLevel &&
      other.micLevelCertain == micLevelCertain &&
      other.assistantLevelCertain == assistantLevelCertain &&
      other.thinkingLevel == thinkingLevel &&
      other.interruptPulse == interruptPulse;

  @override
  int get hashCode => Object.hash(
    phase,
    micLevel,
    assistantLevel,
    micLevelCertain,
    assistantLevelCertain,
    thinkingLevel,
    interruptPulse,
  );

  @override
  String toString() =>
      'VoiceVisualSignal(phase: ${phase.name}, '
      'mic: ${micLevel.toStringAsFixed(3)}$micLevelCertain, '
      'assistant: ${assistantLevel.toStringAsFixed(3)}$assistantLevelCertain, '
      'thinking: ${thinkingLevel.name}, pulse: $interruptPulse)';
}

/// Tunables for [VoiceVisualSignalController] smoothing/throttling.
@immutable
class VoiceVisualSignalConfig {
  const VoiceVisualSignalConfig({
    this.tickInterval = const Duration(milliseconds: 33),
    this.levelHoldTimeout = const Duration(milliseconds: 300),
    this.micAttackTau = const Duration(milliseconds: 40),
    this.micReleaseTau = const Duration(milliseconds: 180),
    this.assistantAttackTau = const Duration(milliseconds: 90),
    this.assistantReleaseTau = const Duration(milliseconds: 220),
    this.toolActivityWindow = const Duration(seconds: 20),
  });

  /// Smoothing/emission cadence (~30 fps). Bursts of level events update the
  /// target only; the UI receives at most one value per tick.
  final Duration tickInterval;

  /// How long a last verified sample is held before the target decays to calm
  /// (covers normal packet gaps without injecting motion).
  final Duration levelHoldTimeout;

  /// Envelope attack/release time constants for user microphone energy.
  final Duration micAttackTau;
  final Duration micReleaseTau;

  /// Gentler envelope for assistant playback energy.
  final Duration assistantAttackTau;
  final Duration assistantReleaseTau;

  /// Recency window for allowlisted tool activity driving [thinkingLevel].
  final Duration toolActivityWindow;
}

/// Owns the smoothed, throttled [VoiceVisualSignal] for one voice session.
///
/// Data sources (all verified):
/// - user microphone RMS from the audio bridge (`setMicLevel`);
/// - assistant playback RMS from the native output level stream or from the
///   actual PCM chunks enqueued for playback (`setAssistantLevel` / PCM util);
/// - real interruption events (`pulseInterrupt` from barge-in / stop-speaking);
/// - session phase and pause from the engine/controller;
/// - deterministic thinking inputs + allowlisted tool activity.
///
/// Missing/uncertain input holds the last verified level through the hold
/// window, then eases to calm; invalid samples (NaN, infinite, negative) are
/// ignored rather than turned into motion. Interrupt pulses bypass smoothing
/// and emit immediately.
class VoiceVisualSignalController extends ValueNotifier<VoiceVisualSignal> {
  VoiceVisualSignalController({
    this.config = const VoiceVisualSignalConfig(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       super(const VoiceVisualSignal.silent());

  /// Allowlisted tool-activity keys that count as verified assistant work.
  static const Set<String> toolActivityKeys = <String>{
    'calling_tool',
    'waiting_for_tool',
    'reading',
    'correcting',
    'searching',
    'acting',
  };

  /// Smoothing/emission tunables (read-only after construction).
  final VoiceVisualSignalConfig config;
  final DateTime Function() _clock;

  VoiceVisualPhase _basePhase = VoiceVisualPhase.idle;
  bool _paused = false;

  double _micTarget = 0;
  double _micLevel = 0;
  double _assistantTarget = 0;
  double _assistantLevel = 0;
  DateTime? _lastMicAt;
  DateTime? _lastAssistantAt;
  bool _micObserved = false;
  bool _assistantObserved = false;

  DateTime? _lastToolActivityAt;
  VoiceThinkingInput _thinkingInput = const VoiceThinkingInput.none();
  VoiceThinkingLevel _thinkingLevel = VoiceThinkingLevel.none;
  int _interruptPulse = 0;

  Timer? _ticker;
  DateTime? _lastTickAt;
  bool _disposed = false;

  VoiceVisualPhase get _effectivePhase =>
      _paused ? VoiceVisualPhase.paused : _basePhase;

  /// Whether the current/test clock has recent verified source data.
  bool get _isSettled =>
      _micTarget == 0 &&
      _assistantTarget == 0 &&
      _micLevel == 0 &&
      _assistantLevel == 0;

  static bool _isValidLevel(double level) =>
      level.isFinite && !level.isNegative;

  static double _clampLevel(double level) =>
      level.isFinite ? level.clamp(0.0, 1.0).toDouble() : 0.0;

  /// Normalized `0..1` playback level for a little-endian mono PCM16 chunk.
  ///
  /// Uses the same scale as the native bridge's input level
  /// (`rms / 32768 * 10`, clamped), so assistant energy computed from actual
  /// enqueued PCM chunks is directly comparable to microphone energy.
  static double pcm16Level(Uint8List pcm16) {
    final samples = pcm16.length ~/ 2;
    if (samples <= 0) return 0;
    final data = ByteData.sublistView(pcm16);
    var sum = 0.0;
    for (var i = 0; i < samples; i++) {
      final sample = data.getInt16(i * 2, Endian.little).toDouble();
      sum += sample * sample;
    }
    final rms = math.sqrt(sum / samples);
    return _clampLevel(rms / 32768.0 * 10.0);
  }

  static bool _within(DateTime now, DateTime? at, Duration window) {
    if (at == null) return false;
    final age = now.difference(at);
    return !age.isNegative && age <= window;
  }

  /// Updates the engine-reported phase. Pause overrides it until cleared.
  void setEnginePhase(VoiceVisualPhase phase) {
    if (_disposed || phase == _basePhase) return;
    _basePhase = phase;
    if (phase == VoiceVisualPhase.idle) _paused = false;
    _onPhaseChanged();
  }

  /// Pause is a controller-only state layered over the engine phase.
  void setPaused(bool paused) {
    if (_disposed || paused == _paused) return;
    _paused = paused;
    if (paused) {
      _micTarget = 0;
      _assistantTarget = 0;
    }
    _onPhaseChanged();
  }

  void _onPhaseChanged() {
    _recomputeThinking(_clock(), emit: false);
    _emit();
    final active = _isActivePhase(_effectivePhase);
    if (!active) {
      _micTarget = 0;
      _assistantTarget = 0;
      _lastMicAt = null;
      _lastAssistantAt = null;
    }
    if (!_isSettled) _ensureTicker();
  }

  static bool _isActivePhase(VoiceVisualPhase phase) => switch (phase) {
    VoiceVisualPhase.starting ||
    VoiceVisualPhase.listening ||
    VoiceVisualPhase.transcribing ||
    VoiceVisualPhase.thinking ||
    VoiceVisualPhase.speaking => true,
    VoiceVisualPhase.idle ||
    VoiceVisualPhase.paused ||
    VoiceVisualPhase.error => false,
  };

  /// Feeds one verified user microphone RMS sample (`0..1`).
  ///
  /// Invalid samples (NaN, infinite, negative) are ignored and do not refresh
  /// the hold timer, so the last verified level holds and then calms.
  void setMicLevel(double level) {
    if (_disposed || !_isValidLevel(level)) return;
    final phase = _effectivePhase;
    if (!_isActivePhase(phase)) return;
    final now = _clock();
    final target = _clampLevel(level);
    _micTarget = target;
    final wasCertain =
        _micObserved && _within(now, _lastMicAt, config.levelHoldTimeout);
    _lastMicAt = now;
    _micObserved = true;
    if (!wasCertain) {
      // First real sample after silence: prime immediately so the UI reacts to
      // the true level without waiting for a smoothing tick. Subsequent
      // changes are smoothed and throttled by the ticker.
      _micLevel = target;
      _lastTickAt ??= now;
      _emit();
    }
    if (!_isSettled) _ensureTicker();
  }

  /// Feeds one verified assistant playback RMS sample (`0..1`).
  void setAssistantLevel(double level) {
    if (_disposed || !_isValidLevel(level)) return;
    final phase = _effectivePhase;
    if (!_isActivePhase(phase)) return;
    final now = _clock();
    final target = _clampLevel(level);
    _assistantTarget = target;
    final wasCertain =
        _assistantObserved &&
        _within(now, _lastAssistantAt, config.levelHoldTimeout);
    _lastAssistantAt = now;
    _assistantObserved = true;
    if (!wasCertain) {
      _assistantLevel = target;
      _lastTickAt ??= now;
      _emit();
    }
    if (!_isSettled) _ensureTicker();
  }

  /// Records an allowlisted tool activity event, boosting thinking depth.
  void noteToolActivity(String key) {
    if (_disposed || !toolActivityKeys.contains(key)) return;
    _lastToolActivityAt = _clock();
    _recomputeThinking(_lastToolActivityAt!, emit: true);
  }

  /// Updates the deterministic thinking inputs from the engine.
  void updateThinking(VoiceThinkingInput input) {
    if (_disposed) return;
    _thinkingInput = input;
    _recomputeThinking(_clock(), emit: true);
  }

  void _recomputeThinking(DateTime now, {required bool emit}) {
    final effective = _effectivePhase;
    final input = effective == VoiceVisualPhase.thinking
        ? _thinkingInput
        : const VoiceThinkingInput.none();
    final toolActive = _within(
      now,
      _lastToolActivityAt,
      config.toolActivityWindow,
    );
    final next = VoiceThinkingLevelPolicy.resolve(
      input,
      toolActivityActive: toolActive,
    );
    if (next == _thinkingLevel) return;
    _thinkingLevel = next;
    if (emit) _emit();
  }

  /// Emits a real user interruption (barge-in or stopping assistant speech)
  /// immediately, bypassing level smoothing/throttling.
  void pulseInterrupt() {
    if (_disposed) return;
    _interruptPulse++;
    _emit();
  }

  /// Returns to the silent idle baseline and releases the ticker.
  void reset() {
    if (_disposed) return;
    _stopTicker();
    _basePhase = VoiceVisualPhase.idle;
    _paused = false;
    _micTarget = 0;
    _micLevel = 0;
    _assistantTarget = 0;
    _assistantLevel = 0;
    _lastMicAt = null;
    _lastAssistantAt = null;
    _micObserved = false;
    _assistantObserved = false;
    _lastToolActivityAt = null;
    _thinkingInput = const VoiceThinkingInput.none();
    _thinkingLevel = VoiceThinkingLevel.none;
    _interruptPulse = 0;
    const silent = VoiceVisualSignal.silent();
    if (value != silent) value = silent;
  }

  /// Advances smoothing by one tick. Exposed so unit tests can drive
  /// deterministic time without real timers.
  @visibleForTesting
  void debugStep() => _step();

  void _ensureTicker() {
    if (_disposed || _ticker != null) return;
    _lastTickAt ??= _clock();
    _ticker = Timer.periodic(config.tickInterval, (_) => _step());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _lastTickAt = null;
  }

  void _step() {
    if (_disposed) return;
    final now = _clock();
    final last = _lastTickAt ?? now;
    var dt = now.difference(last);
    if (dt.isNegative) dt = Duration.zero;
    _lastTickAt = now;

    final active = _isActivePhase(_effectivePhase);
    if (!active) {
      _micTarget = 0;
      _assistantTarget = 0;
    } else {
      if (_lastMicAt != null &&
          now.difference(_lastMicAt!) > config.levelHoldTimeout) {
        _micTarget = 0;
      }
      if (_lastAssistantAt != null &&
          now.difference(_lastAssistantAt!) > config.levelHoldTimeout) {
        _assistantTarget = 0;
      }
    }

    final dtMs = dt.inMicroseconds / 1000.0;
    if (dtMs > 0) {
      _micLevel = _approach(
        _micLevel,
        _micTarget,
        dtMs,
        config.micAttackTau,
        config.micReleaseTau,
      );
      _assistantLevel = _approach(
        _assistantLevel,
        _assistantTarget,
        dtMs,
        config.assistantAttackTau,
        config.assistantReleaseTau,
      );
    }
    _recomputeThinking(now, emit: false);
    _emit();
    if (_isSettled) _stopTicker();
  }

  static double _approach(
    double current,
    double target,
    double dtMs,
    Duration attackTau,
    Duration releaseTau,
  ) {
    final tauMs =
        (target > current ? attackTau : releaseTau).inMicroseconds / 1000.0;
    if (tauMs <= 0) return target;
    final alpha = 1.0 - math.exp(-dtMs / tauMs);
    final next = current + (target - current) * alpha;
    if ((next - target).abs() <= 0.0005) return target;
    return next.clamp(0.0, 1.0).toDouble();
  }

  VoiceVisualSignal _buildSignal() {
    final now = _clock();
    final phase = _effectivePhase;
    final active = _isActivePhase(phase);
    return VoiceVisualSignal(
      phase: phase,
      micLevel: _micLevel.clamp(0.0, 1.0).toDouble(),
      assistantLevel: _assistantLevel.clamp(0.0, 1.0).toDouble(),
      micLevelCertain:
          active &&
          _micObserved &&
          _within(now, _lastMicAt, config.levelHoldTimeout),
      assistantLevelCertain:
          active &&
          _assistantObserved &&
          _within(now, _lastAssistantAt, config.levelHoldTimeout),
      thinkingLevel: _thinkingLevel,
      interruptPulse: _interruptPulse,
    );
  }

  void _emit() {
    if (_disposed) return;
    final next = _buildSignal();
    if (next != value) value = next;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTicker();
    super.dispose();
  }
}
