import 'dart:async';
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Actions produced by the DuplexTurn family (two-stage trigger over the EoU
/// and optional duplex heads).
///
/// [AdaptiveTurnTakingModel] only affects *turn taking* (when the user's pause
/// ends the turn). It never drives the engine's barge-in path: barge-in stays
/// on its own independent level-threshold detection and is not gated by any of
/// these actions.
enum AdaptiveTurnAction {
  wait,
  prefill,
  commit,
  bargeIn,
  backchannel,
  cancelPrefill,
}

/// One trigger decision produced from the latest model probabilities.
class AdaptiveTurnDecision {
  const AdaptiveTurnDecision({
    required this.action,
    required this.pComplete,
    required this.pIncompleteHold,
    required this.pFillerHesitation,
    this.pNoUser = 0,
    this.pBackchannel = 0,
    this.pTrueInterrupt = 0,
  });

  final AdaptiveTurnAction action;
  final double pComplete;
  final double pIncompleteHold;
  final double pFillerHesitation;
  final double pNoUser;
  final double pBackchannel;
  final double pTrueInterrupt;

  @override
  String toString() =>
      'AdaptiveTurnDecision(${action.name}, complete=${pComplete.toStringAsFixed(3)}, '
      'hold=${pIncompleteHold.toStringAsFixed(3)}, '
      'filler=${pFillerHesitation.toStringAsFixed(3)})';
}

/// Boundary for an adaptive (model-backed) turn-taking detector.
///
/// Implementations feed audio chunks into a stateful streaming model and
/// expose the latest trigger decision. When unavailable or failing, callers
/// fall back to the deterministic [TurnTakingPolicy] path.
abstract interface class AdaptiveTurnTakingModel {
  String get modelId;
  String get license;
  int get modelBytes;
  bool get isReady;
  String? get lastError;

  /// Loads the model. Must never throw; returns false on failure so the
  /// deterministic fallback stays active.
  Future<bool> initialize();

  /// Feeds little-endian mono PCM16 at 16 kHz. Safe to call while not ready
  /// (chunks are ignored).
  void pushAudioChunk(Uint8List pcm16);

  /// Evaluates the latest trigger state. Returns null while no prediction is
  /// available (initializing, failed, or no 40 ms tick yet).
  AdaptiveTurnDecision? evaluate({
    required bool agentSpeaking,
    required bool hasUserSpeech,
  });

  /// Resets per-turn trigger latches (PREFILL/COMMIT) without discarding the
  /// streaming model state.
  void resetTurn();

  /// Resets streaming model state (new call/barge-in).
  Future<void> reset();

  Future<void> dispose();
}

/// Rule-based two-stage trigger ported from DuplexTurn's `TwoStageTrigger`
/// (duplexturn/core.py). Defaults: PREFILL >= 0.65, COMMIT >= 0.88 (0.95 while
/// filler >= 0.45), CANCEL_PREFILL <= 0.35; duplex BARGE_IN/BACKCHANNEL gating
/// uses a 320 ms warm-up and 3-tick confirmation.
class DuplexTurnTwoStageTrigger {
  DuplexTurnTwoStageTrigger({
    this.prefillThr = 0.65,
    this.commitThr = 0.88,
    this.cancelThr = 0.35,
    this.fillerExtendThr = 0.45,
    this.interruptThr = 0.75,
    this.backchannelThr = 0.50,
    this.bargeinConfirmTicks = 3,
    this.bargeinWarmupMs = 320.0,
    this.requireIntGtBackchannel = true,
    this.tickMs = 40.0,
  });

  final double prefillThr;
  final double commitThr;
  final double cancelThr;
  final double fillerExtendThr;
  final double interruptThr;
  final double backchannelThr;
  final int bargeinConfirmTicks;
  final double bargeinWarmupMs;
  final bool requireIntGtBackchannel;
  final double tickMs;

  bool prefillFired = false;
  bool committed = false;
  int _bargeinStreak = 0;
  double _agentElapsedMs = 0;

  void reset() {
    prefillFired = false;
    committed = false;
    _bargeinStreak = 0;
    _agentElapsedMs = 0;
  }

  AdaptiveTurnDecision step({
    required List<double> eouProbs,
    List<double> bargeinProbs = const <double>[1, 0, 0],
    required bool agentSpeaking,
    required bool hasUserSpeech,
  }) {
    final pComplete = eouProbs.isNotEmpty ? eouProbs[0] : 0.0;
    final pHold = eouProbs.length > 1 ? eouProbs[1] : 1.0;
    final pFiller = eouProbs.length > 2 ? eouProbs[2] : 0.0;
    final pNoUser = bargeinProbs.isNotEmpty ? bargeinProbs[0] : 1.0;
    final pBackchannel = bargeinProbs.length > 1 ? bargeinProbs[1] : 0.0;
    final pTrueInterrupt = bargeinProbs.length > 2 ? bargeinProbs[2] : 0.0;

    AdaptiveTurnAction action;
    if (agentSpeaking) {
      _agentElapsedMs += tickMs;
      if (_agentElapsedMs + 1e-6 < bargeinWarmupMs) {
        _bargeinStreak = 0;
        action = AdaptiveTurnAction.wait;
      } else {
        final isInterrupt =
            pTrueInterrupt >= interruptThr &&
            (!requireIntGtBackchannel || pTrueInterrupt > pBackchannel);
        if (isInterrupt) {
          _bargeinStreak++;
          if (_bargeinStreak >= bargeinConfirmTicks) {
            action = AdaptiveTurnAction.bargeIn;
            reset();
          } else {
            action = AdaptiveTurnAction.wait;
          }
        } else {
          _bargeinStreak = 0;
          action = pBackchannel >= backchannelThr
              ? AdaptiveTurnAction.backchannel
              : AdaptiveTurnAction.wait;
        }
      }
    } else if (!hasUserSpeech) {
      _bargeinStreak = 0;
      _agentElapsedMs = 0;
      action = AdaptiveTurnAction.wait;
    } else {
      _bargeinStreak = 0;
      _agentElapsedMs = 0;
      final effectiveCommit = pFiller >= fillerExtendThr ? 0.95 : commitThr;
      if (!committed && pComplete >= effectiveCommit) {
        committed = true;
        action = AdaptiveTurnAction.commit;
      } else if (!prefillFired && !committed && pComplete >= prefillThr) {
        prefillFired = true;
        action = AdaptiveTurnAction.prefill;
      } else if (prefillFired && !committed && pComplete <= cancelThr) {
        prefillFired = false;
        action = AdaptiveTurnAction.cancelPrefill;
      } else {
        action = AdaptiveTurnAction.wait;
      }
    }
    return AdaptiveTurnDecision(
      action: action,
      pComplete: pComplete,
      pIncompleteHold: pHold,
      pFillerHesitation: pFiller,
      pNoUser: pNoUser,
      pBackchannel: pBackchannel,
      pTrueInterrupt: pTrueInterrupt,
    );
  }
}

/// Platform-backed DuplexTurn-Nano v2.1 CPU ONNX model (Android).
///
/// Channel `com.psyche.kelivo/duplex_turn` is implemented in
/// `android/app/src/main/kotlin/com/psyche/kelivo/voice/DuplexTurnChannel.kt`
/// and runs inference on `libduplexturn_jni.so` using sherpa_onnx_android's
/// existing `libonnxruntime.so`. Every failure path returns false / null so
/// the engine's deterministic turn-taking policy takes over.
class DuplexTurnNanoModel implements AdaptiveTurnTakingModel {
  DuplexTurnNanoModel({
    MethodChannel? channel,
    this.threads = 4,
    this.predictInterval = const Duration(milliseconds: 160),
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.psyche.kelivo/duplex_turn';
  static const String stableModelId = 'duplexturn-nano-v21-eou-int8';
  static const String stableLicense = 'Apache-2.0';
  static const int stableModelBytes = 21047374;

  final MethodChannel _channel;
  final int threads;
  final Duration predictInterval;

  bool _ready = false;
  String? _lastError;
  List<double>? _eouProbs;
  List<double>? _bargeinProbs;
  bool _hasPrediction = false;
  final DuplexTurnTwoStageTrigger _trigger = DuplexTurnTwoStageTrigger();
  bool _prefillLatched = false;
  bool _commitLatched = false;
  int _pushSeq = 0;
  int _appliedSeq = 0;
  bool _disposed = false;

  @override
  String get modelId => stableModelId;

  @override
  String get license => stableLicense;

  @override
  int get modelBytes => stableModelBytes;

  @override
  bool get isReady => _ready;

  @override
  String? get lastError => _lastError;

  bool get hasPrediction => _hasPrediction;

  @override
  Future<bool> initialize() async {
    if (_disposed) return false;
    if (_ready) return true;
    try {
      final result = await _channel.invokeMethod<Object?>('initialize', {
        'threads': threads,
      });
      if (result is Map && result['ready'] == true) {
        _ready = true;
        _lastError = null;
        _resetState();
        return true;
      }
      _lastError = result is Map
          ? result['error']?.toString()
          : 'unexpected response';
    } catch (error) {
      _lastError = error.toString();
    }
    _ready = false;
    return false;
  }

  @override
  void pushAudioChunk(Uint8List pcm16) {
    if (!_ready || _disposed || pcm16.isEmpty) return;
    final seq = ++_pushSeq;
    unawaited(
      _channel
          .invokeMethod<Object?>('pushPcm', {'bytes': pcm16})
          .then((value) {
            if (_disposed || seq < _appliedSeq) return;
            if (value is List && value.length >= 4) {
              _appliedSeq = seq;
              _eouProbs = <double>[
                (value[0] as num).toDouble(),
                (value[1] as num).toDouble(),
                (value[2] as num).toDouble(),
              ];
              _bargeinProbs = const <double>[1, 0, 0];
              _hasPrediction = (value[3] as num).toDouble() >= 0.5;
            }
          })
          .catchError((Object error) {
            // Inference failure: keep deterministic fallback active.
            _lastError = error.toString();
            _hasPrediction = false;
          }),
    );
  }

  @override
  AdaptiveTurnDecision? evaluate({
    required bool agentSpeaking,
    required bool hasUserSpeech,
  }) {
    if (!_ready || !_hasPrediction || _eouProbs == null) return null;
    final decision = _trigger.step(
      eouProbs: _eouProbs!,
      bargeinProbs: _bargeinProbs ?? const <double>[1, 0, 0],
      agentSpeaking: agentSpeaking,
      hasUserSpeech: hasUserSpeech,
    );
    // Keep the per-turn PREFILL/COMMIT latch observable across polling ticks.
    switch (decision.action) {
      case AdaptiveTurnAction.commit:
        _commitLatched = true;
        _prefillLatched = false;
      case AdaptiveTurnAction.prefill:
        _prefillLatched = true;
      case AdaptiveTurnAction.cancelPrefill:
        _prefillLatched = false;
      case AdaptiveTurnAction.wait:
      case AdaptiveTurnAction.bargeIn:
      case AdaptiveTurnAction.backchannel:
        break;
    }
    final latchedAction = _commitLatched
        ? AdaptiveTurnAction.commit
        : _prefillLatched && decision.action != AdaptiveTurnAction.cancelPrefill
        ? AdaptiveTurnAction.prefill
        : decision.action;
    if (latchedAction == decision.action) return decision;
    return AdaptiveTurnDecision(
      action: latchedAction,
      pComplete: decision.pComplete,
      pIncompleteHold: decision.pIncompleteHold,
      pFillerHesitation: decision.pFillerHesitation,
      pNoUser: decision.pNoUser,
      pBackchannel: decision.pBackchannel,
      pTrueInterrupt: decision.pTrueInterrupt,
    );
  }

  @override
  void resetTurn() {
    _trigger.reset();
    _prefillLatched = false;
    _commitLatched = false;
  }

  @override
  Future<void> reset() async {
    _resetState();
    if (!_ready || _disposed) return;
    try {
      await _channel.invokeMethod<Object?>('reset');
    } catch (error) {
      _lastError = error.toString();
    }
  }

  void _resetState() {
    _trigger.reset();
    _prefillLatched = false;
    _commitLatched = false;
    _eouProbs = null;
    _bargeinProbs = null;
    _hasPrediction = false;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _ready = false;
    try {
      await _channel.invokeMethod<Object?>('release');
    } catch (_) {
      // Best effort: process teardown releases the native handle too.
    }
  }
}

/// Returns the adaptive model available on this platform, or null when the
/// platform has no native model (deterministic fallback stays active).
AdaptiveTurnTakingModel? createPlatformAdaptiveTurnTakingModel() {
  if (kIsWeb) return null;
  if (defaultTargetPlatform != TargetPlatform.android) return null;
  return DuplexTurnNanoModel();
}
