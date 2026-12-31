import 'dart:async';

// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'full_duplex_audio_bridge.dart';
import 'full_duplex_voice_engine.dart';
import 'voice_call_command.dart';
import 'voice_foreground_service.dart';
import 'voice_visual_signal.dart';

/// Call lifecycle state owned by [VoiceSessionController].
///
/// Mirrors the engine's [FullDuplexVoiceState] and adds the controller-only
/// paused state. Exposed as a stream so the UI, notification, and future
/// telemetry plane all observe one authoritative view.
enum VoiceCallState {
  idle,
  starting,
  listening,
  transcribing,
  thinking,
  speaking,
  paused,
  error,
}

class VoiceTranscriptEvent {
  const VoiceTranscriptEvent({
    required this.text,
    required this.isFinal,
    required this.at,
  });

  final String text;
  final bool isFinal;
  final DateTime at;
}

/// Allowlisted observable activity labels. No raw tool arguments, prompts, or
/// hidden reasoning may cross this boundary: [VoiceSessionController] accepts
/// only one of [allowedKeys] and maps it to a fixed human-readable label.
class VoiceActivityEvent {
  const VoiceActivityEvent({
    required this.key,
    required this.label,
    required this.at,
  });

  final String key;
  final String label;
  final DateTime at;

  static const Map<String, String> labels = <String, String>{
    'starting': 'Starting call',
    'listening': 'Listening',
    'transcribing': 'Transcribing speech',
    'thinking': 'Working',
    'speaking': 'Speaking',
    'paused': 'Call paused',
    'interrupted': 'Interrupted by your voice',
    'muted': 'Microphone muted',
    'unmuted': 'Microphone unmuted',
    'speaker_on': 'Speaker on',
    'speaker_off': 'Speaker off',
    'calling_tool': 'Calling tool',
    'waiting_for_tool': 'Waiting for tool',
    'reading': 'Reading',
    'correcting': 'Correcting',
    'searching': 'Searching',
    'acting': 'Acting on device',
    'error': 'Needs attention',
    'ended': 'Call ended',
  };

  static Set<String> get allowedKeys => labels.keys.toSet();
}

class DurationRange {
  const DurationRange({required this.min, required this.max});
  final Duration min;
  final Duration max;
}

class VoiceTimingSnapshot {
  const VoiceTimingSnapshot({
    required this.elapsed,
    required this.stateElapsed,
    required this.measured,
    required this.completedTurns,
    required this.remainingRange,
    required this.currentState,
    required this.at,
  });

  final Duration elapsed;
  final Duration stateElapsed;

  /// Measured cumulative time per observable phase key.
  final Map<String, Duration> measured;
  final int completedTurns;

  /// Estimated remaining range from locally observed comparable turns. Null
  /// while there are fewer than three samples ("estimating"), never a made-up
  /// percentage.
  final DurationRange? remainingRange;
  final String currentState;
  final DateTime at;
}

/// Owns the lifecycle and observable streams of a full-duplex voice call.
///
/// Responsibilities:
/// - start/stop the engine and Android foreground service together;
/// - expose state, transcript, turn/activity, and timing streams;
/// - route notification actions (hang-up, mute, speaker) to the engine/bridge;
/// - sanitize activity events to an allowlist.
///
/// The engine's independent barge-in path is untouched: this controller only
/// observes the engine's speech epoch and publishes an "interrupted" activity.
class VoiceSessionController extends ChangeNotifier {
  VoiceSessionController({
    required FullDuplexVoiceEngine engine,
    required FullDuplexAudioBridge bridge,
    VoiceForegroundServiceHost? foregroundService,
    DateTime Function()? clock,
    Duration timingInterval = const Duration(milliseconds: 250),
    this.minTurnSamplesForEstimate = 3,
  }) : _engine = engine,
       _bridge = bridge,
       _service = foregroundService ?? NoopVoiceForegroundServiceHost(),
       _clock = clock ?? DateTime.now,
       _timingInterval = timingInterval {
    _engine.onVoiceCommand = _handleVoiceCommand;
  }

  /// Minimum locally measured turns before a remaining-time range is shown.
  final int minTurnSamplesForEstimate;

  final FullDuplexVoiceEngine _engine;
  final FullDuplexAudioBridge _bridge;
  final VoiceForegroundServiceHost _service;
  final DateTime Function() _clock;
  final Duration _timingInterval;

  final StreamController<VoiceCallState> _stateController =
      StreamController<VoiceCallState>.broadcast();
  final StreamController<VoiceTranscriptEvent> _transcriptController =
      StreamController<VoiceTranscriptEvent>.broadcast();
  final StreamController<VoiceActivityEvent> _activityController =
      StreamController<VoiceActivityEvent>.broadcast();
  final StreamController<VoiceTimingSnapshot> _timingController =
      StreamController<VoiceTimingSnapshot>.broadcast();

  Stream<VoiceCallState> get stateStream => _stateController.stream;
  Stream<VoiceTranscriptEvent> get transcriptStream =>
      _transcriptController.stream;
  Stream<VoiceActivityEvent> get activityStream => _activityController.stream;
  Stream<VoiceTimingSnapshot> get timingStream => _timingController.stream;

  final List<VoiceActivityEvent> _activities = <VoiceActivityEvent>[];
  final List<VoiceTranscriptEvent> _transcriptHistory =
      <VoiceTranscriptEvent>[];
  final Map<String, Duration> _measured = <String, Duration>{};
  final List<Duration> _completedTurnSamples = <Duration>[];

  VoiceCallState _state = VoiceCallState.idle;
  bool _started = false;
  bool _disposed = false;
  bool _paused = false;
  bool _muted = false;
  bool _speakerMuted = false;
  String _partialTranscript = '';
  String _finalTranscript = '';
  String? _error;
  int _lastEpoch = 0;
  VoiceCallCommandMatch? _lastVoiceCommand;

  DateTime? _sessionStartedAt;
  DateTime? _stateEnteredAt;
  DateTime? _turnStartedAt;
  Timer? _timingTimer;
  Timer? _serviceThrottle;
  int _lastServiceElapsedSecond = -1;
  VoiceTimingSnapshot? _timing;

  VoiceCallState get state => _state;
  bool get isPaused => _paused;
  bool get isMuted => _muted;
  bool get isSpeakerMuted => _speakerMuted;
  String get partialTranscript => _partialTranscript;
  String get finalTranscript => _finalTranscript;

  /// Most recent explicit end-call voice command handled by this session.
  VoiceCallCommandMatch? get lastVoiceCommand => _lastVoiceCommand;
  String? get error => _error;
  String get displayTranscript =>
      _partialTranscript.isNotEmpty ? _partialTranscript : _finalTranscript;
  List<VoiceActivityEvent> get activities => List.unmodifiable(_activities);

  /// Finalized user utterances for this session, oldest first. Partial
  /// transcripts stay on [partialTranscript] until the engine finalizes them.
  List<VoiceTranscriptEvent> get transcriptHistory =>
      List.unmodifiable(_transcriptHistory);

  /// Native echo-cancellation status forwarded from the engine.
  FullDuplexAecStatus? get aecStatus => _engine.aecStatus;
  VoiceTimingSnapshot? get timing => _timing;
  bool get serviceSupported => _service.isSupported;

  /// Smoothed, throttled visual signal for the wave line and avatar dynamics
  /// (mic/assistant levels, phase, deterministic thinking depth, and real
  /// interruption pulses). Forwarded from the engine that owns it.
  ValueListenable<VoiceVisualSignal> get visualSignal => _engine.visualSignal;

  /// Adaptive turn-taking diagnostics forwarded from the engine (feature flag
  /// state, active model, or deterministic-fallback reason).
  bool get adaptiveTurnTakingActive => _engine.adaptiveTurnTakingActive;
  String get adaptiveTurnStatusLabel => _engine.adaptiveTurnStatusLabel;

  /// Active TTS adapter diagnostics forwarded from the engine. `true` means
  /// Phonon CPU streams PCM into the native AEC bridge; `false` means the
  /// existing provider TTS path plays (and drives the TtsFloatingPlayer
  /// playback state).
  bool get ttsAdapterIsStreaming => _engine.ttsAdapterIsStreaming;
  String? get ttsAdapterName => _engine.ttsAdapterName;

  /// Stops the current assistant utterance/playback without ending the call.
  Future<void> stopSpeaking() => _engine.stopSpeaking();
  Duration get elapsed => _sessionStartedAt == null
      ? Duration.zero
      : _clock().difference(_sessionStartedAt!);

  static String stateLabel(VoiceCallState state) => switch (state) {
    VoiceCallState.idle => 'Idle',
    VoiceCallState.starting => 'Starting…',
    VoiceCallState.listening => 'Listening',
    VoiceCallState.transcribing => 'Transcribing…',
    VoiceCallState.thinking => 'Working',
    VoiceCallState.speaking => 'Speaking',
    VoiceCallState.paused => 'Paused',
    VoiceCallState.error => 'Unavailable',
  };

  VoiceCallState _mapEngineState(FullDuplexVoiceState state) => switch (state) {
    FullDuplexVoiceState.idle => VoiceCallState.idle,
    FullDuplexVoiceState.starting => VoiceCallState.starting,
    FullDuplexVoiceState.listening => VoiceCallState.listening,
    FullDuplexVoiceState.transcribing => VoiceCallState.transcribing,
    FullDuplexVoiceState.thinking => VoiceCallState.thinking,
    FullDuplexVoiceState.speaking => VoiceCallState.speaking,
    FullDuplexVoiceState.error => VoiceCallState.error,
  };

  /// Starts the session and, on Android, the microphone|mediaPlayback
  /// foreground service. Must be called while the call screen is visible.
  Future<void> start() async {
    if (_disposed || _started) return;
    _started = true;
    _error = null;
    _sessionStartedAt = _clock();
    _stateEnteredAt = _sessionStartedAt;
    _measured.clear();
    _completedTurnSamples.clear();
    _activities.clear();
    _transcriptHistory.clear();
    _partialTranscript = '';
    _finalTranscript = '';
    _paused = false;
    _lastEpoch = _engine.speechEpoch;

    _engine.addListener(_onEngineChanged);
    _service.setActionHandler(_onNativeAction);

    _setState(VoiceCallState.starting);
    _recordActivity('starting');

    // Ask for POST_NOTIFICATIONS where required (Android 13+) so the call
    // notification is not silently blocked. Best effort and never awaited:
    // the permission prompt must not delay or break call start.
    unawaited(_requestNotificationPermission());

    // Start the foreground service first so microphone ownership stays inside
    // an active call notification from the beginning (Android 14+ requires the
    // app to be visible when starting a microphone FGS; the call screen is).
    await _service.start(_notificationState());
    _timingTimer = Timer.periodic(_timingInterval, (_) => _emitTiming());

    await _engine.start();
    if (_disposed) return;
    if (_engine.state == FullDuplexVoiceState.error) {
      _error = _engine.error;
      _timingTimer?.cancel();
      _timingTimer = null;
      await _service.stop();
      _setState(VoiceCallState.error);
      _recordActivity('error');
    }
  }

  /// Ends the call, releases audio ownership, and stops the foreground service.
  Future<void> stop() async {
    if (_disposed) return;
    _timingTimer?.cancel();
    _timingTimer = null;
    _serviceThrottle?.cancel();
    _serviceThrottle = null;
    _engine.removeListener(_onEngineChanged);
    try {
      await _engine.stop();
    } catch (_) {}
    await _service.stop();
    _service.setActionHandler(null);
    _paused = false;
    _recordActivity('ended');
    _setState(VoiceCallState.idle);
    _started = false;
  }

  Future<void> _requestNotificationPermission() async {
    try {
      await _service.requestNotificationPermission();
    } catch (_) {
      // Permission prompts are best effort and must never break call start.
    }
  }

  /// Handles an explicit end-call voice command: ends the voice session
  /// through the normal hang-up teardown (engine, FGS, notification) while
  /// leaving the active chat/tool loop alone. The engine already stopped any
  /// assistant speech and never cancels the reply on the command path.
  Future<void> _handleVoiceCommand(VoiceCallCommandMatch match) async {
    if (_disposed) return;
    _lastVoiceCommand = match;
    notifyListeners();
    if (!_started) return;
    await hangUp();
  }

  void _onEngineChanged() {
    if (_disposed || !_started) return;
    final engineState = _engine.state;
    final mapped = _paused
        ? VoiceCallState.paused
        : _mapEngineState(engineState);
    final previous = _state;
    if (mapped != previous) {
      _accumulateStateTime(previous);
      _maybeFinishTurn(previous, mapped);
      _setState(mapped);
      if (!_paused) _recordStateActivity(mapped);
    }
    if (_engine.error != null && _engine.error != _error) {
      _error = _engine.error;
      _recordActivity('error');
    }
    final partial = _engine.partialTranscript;
    if (partial != _partialTranscript) {
      _partialTranscript = partial;
      _emitTranscript(partial, isFinal: false);
    }
    if (previous == VoiceCallState.transcribing &&
        mapped != VoiceCallState.transcribing &&
        mapped != VoiceCallState.error) {
      final text = _engine.lastUtterance.trim();
      if (text.isNotEmpty) {
        _finalTranscript = text;
        _partialTranscript = '';
        _emitTranscript(text, isFinal: true);
        _transcriptHistory.add(
          VoiceTranscriptEvent(text: text, isFinal: true, at: _clock()),
        );
        if (_transcriptHistory.length > 50) _transcriptHistory.removeAt(0);
      }
    }
    final epoch = _engine.speechEpoch;
    if (epoch != _lastEpoch) {
      _lastEpoch = epoch;
      if (_engine.state != FullDuplexVoiceState.idle &&
          _engine.state != FullDuplexVoiceState.error) {
        _recordActivity('interrupted');
      }
    }
    _scheduleServiceUpdate();
    if (!_disposed) notifyListeners();
  }

  void _recordStateActivity(VoiceCallState state) {
    switch (state) {
      case VoiceCallState.starting:
        _recordActivity('starting');
      case VoiceCallState.listening:
        _recordActivity('listening');
      case VoiceCallState.transcribing:
        _recordActivity('transcribing');
      case VoiceCallState.thinking:
        _recordActivity('thinking');
      case VoiceCallState.speaking:
        _recordActivity('speaking');
      case VoiceCallState.paused:
        _recordActivity('paused');
      case VoiceCallState.error:
        _recordActivity('error');
      case VoiceCallState.idle:
        break;
    }
  }

  void _accumulateStateTime(VoiceCallState previous) {
    final entered = _stateEnteredAt;
    final now = _clock();
    if (entered != null) {
      final delta = now.difference(entered);
      if (!delta.isNegative) {
        final key = previous.name;
        _measured[key] = (_measured[key] ?? Duration.zero) + delta;
      }
    }
    _stateEnteredAt = now;
  }

  void _maybeFinishTurn(VoiceCallState previous, VoiceCallState next) {
    // A turn starts when we begin thinking about a user utterance and ends
    // when we return to listening (either after speaking or after cancel).
    if (previous == VoiceCallState.transcribing &&
        (next == VoiceCallState.thinking || next == VoiceCallState.speaking)) {
      _turnStartedAt = _clock();
    }
    if (_turnStartedAt != null &&
        next == VoiceCallState.listening &&
        previous != VoiceCallState.listening) {
      final total = _clock().difference(_turnStartedAt!);
      _turnStartedAt = null;
      if (!total.isNegative && total > Duration.zero) {
        _completedTurnSamples.add(total);
        if (_completedTurnSamples.length > 20) {
          _completedTurnSamples.removeAt(0);
        }
      }
    }
  }

  /// Public, sanitized entry point for observable tool activity from other
  /// app layers. Unknown keys are ignored; no detail/arguments are accepted.
  void reportToolActivity(String key) {
    if (!_allowlistedToolActivities.contains(key)) return;
    _engine.visualSignal.noteToolActivity(key);
    _recordActivity(key);
  }

  static const Set<String> _allowlistedToolActivities = <String>{
    'calling_tool',
    'waiting_for_tool',
    'reading',
    'correcting',
    'searching',
    'acting',
  };

  void _recordActivity(String key) {
    final label = VoiceActivityEvent.labels[key];
    if (label == null) return;
    final event = VoiceActivityEvent(key: key, label: label, at: _clock());
    _activities.add(event);
    if (_activities.length > 24) _activities.removeAt(0);
    if (!_activityController.isClosed) _activityController.add(event);
    _scheduleServiceUpdate();
    if (!_disposed) notifyListeners();
  }

  void _emitTranscript(String text, {required bool isFinal}) {
    if (!_transcriptController.isClosed) {
      _transcriptController.add(
        VoiceTranscriptEvent(text: text, isFinal: isFinal, at: _clock()),
      );
    }
  }

  void _emitTiming() {
    if (_disposed) return;
    final now = _clock();
    final started = _sessionStartedAt ?? now;
    final entered = _stateEnteredAt ?? now;
    DurationRange? remaining;
    if (_completedTurnSamples.length >= minTurnSamplesForEstimate) {
      final sorted = List<Duration>.of(_completedTurnSamples)..sort();
      remaining = DurationRange(min: sorted.first, max: sorted.last);
    }
    final snapshot = VoiceTimingSnapshot(
      elapsed: now.difference(started),
      stateElapsed: now.difference(entered),
      measured: Map<String, Duration>.unmodifiable(_measured),
      completedTurns: _completedTurnSamples.length,
      remainingRange: remaining,
      currentState: _state.name,
      at: now,
    );
    _timing = snapshot;
    if (!_timingController.isClosed) _timingController.add(snapshot);
    // Notification chronometer is native; refresh only when the whole-second
    // elapsed value changes while the notification is visible.
    final sec = snapshot.elapsed.inSeconds;
    if (sec != _lastServiceElapsedSecond) {
      _lastServiceElapsedSecond = sec;
      _scheduleServiceUpdate();
    }
    if (!_disposed) notifyListeners();
  }

  VoiceCallNotificationState _notificationState() {
    final detail = displayTranscript.trim();
    return VoiceCallNotificationState(
      stateLabel: stateLabel(_state),
      detail: detail.length > 80 ? '${detail.substring(0, 80)}…' : detail,
      muted: _muted,
      speakerMuted: _speakerMuted,
      elapsed: elapsed,
    );
  }

  void _scheduleServiceUpdate() {
    if (!_started || !_service.isSupported) return;
    if (_serviceThrottle?.isActive == true) return;
    _serviceThrottle = Timer(const Duration(milliseconds: 300), () {
      _serviceThrottle = null;
      if (!_started || _disposed) return;
      unawaited(_service.update(_notificationState()));
    });
  }

  Future<void> _onNativeAction(String action) async {
    switch (action) {
      case 'hangup':
        await hangUp();
      case 'mute':
        await toggleMute();
      case 'speaker':
        await toggleSpeaker();
    }
  }

  Future<void> toggleMute() async {
    _muted = !_muted;
    _recordActivity(_muted ? 'muted' : 'unmuted');
    try {
      await _bridge.setMicrophoneMuted(_muted || _paused);
    } catch (_) {}
    await _service.update(_notificationState());
    if (!_disposed) notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    _speakerMuted = !_speakerMuted;
    _recordActivity(_speakerMuted ? 'speaker_off' : 'speaker_on');
    try {
      await _bridge.setSpeakerMuted(_speakerMuted);
    } catch (_) {}
    await _service.update(_notificationState());
    if (!_disposed) notifyListeners();
  }

  Future<void> togglePause() async {
    if (!_started) return;
    _paused = !_paused;
    _engine.visualSignal.setPaused(_paused);
    try {
      await _bridge.setMicrophoneMuted(_paused || _muted);
    } catch (_) {}
    if (_paused) {
      _setState(VoiceCallState.paused);
      _recordActivity('paused');
    } else {
      _setState(_mapEngineState(_engine.state));
      _recordStateActivity(_state);
    }
    await _service.update(_notificationState());
    if (!_disposed) notifyListeners();
  }

  Future<void> hangUp() async {
    await stop();
  }

  void _setState(VoiceCallState next) {
    if (_state == next || _disposed) return;
    _state = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timingTimer?.cancel();
    _timingTimer = null;
    _serviceThrottle?.cancel();
    _serviceThrottle = null;
    _engine.onVoiceCommand = null;
    _engine.removeListener(_onEngineChanged);
    _service.setActionHandler(null);
    unawaited(_stateController.close());
    unawaited(_transcriptController.close());
    unawaited(_activityController.close());
    unawaited(_timingController.close());
    super.dispose();
  }
}
