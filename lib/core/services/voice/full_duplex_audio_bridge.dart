import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_auto_echo_cancellation_websocket/flutter_auto_echo_cancellation_websocket.dart';

/// Native audio-status snapshot reported by the full-duplex audio engine.
class FullDuplexAecStatus {
  const FullDuplexAecStatus({
    required this.enabled,
    required this.supported,
    this.type,
  });

  final bool enabled;
  final bool supported;
  final String? type;
}

/// Native full-duplex audio boundary with acoustic echo cancellation.
///
/// Capture chunks are little-endian mono PCM16. Playback PCM16 is queued into
/// the same native audio session so Android's AcousticEchoCanceler can cancel
/// it from the capture signal.
abstract interface class FullDuplexAudioBridge {
  Stream<Uint8List> get captureStream;
  Stream<double> get inputLevels;
  Stream<FullDuplexAecStatus> get aecStatus;

  bool get isRunning;
  FullDuplexAecStatus? get currentStatus;

  Future<bool> checkAecAvailability();

  Future<bool> start({
    int sampleRate = 16000,
    bool enableNoiseSuppression = true,
    bool enableAutoGainControl = true,
  });

  Future<void> stop();

  Future<void> enqueuePlayback(Uint8List pcm16);

  Future<void> clearPlayback();

  Future<void> setMicrophoneMuted(bool muted);

  Future<void> setSpeakerMuted(bool muted);

  Future<void> dispose();
}

/// Optional capability for bridges that also report the assistant playback
/// energy actually written to the native AudioTrack.
///
/// Kept separate from [FullDuplexAudioBridge] so existing test fakes and
/// non-native bridges keep compiling; the engine subscribes when the bridge
/// implements this interface and falls back to PCM-chunk RMS otherwise.
abstract interface class FullDuplexPlaybackLevelSource {
  /// Normalized `0..1` playback RMS for frames written to the output track.
  Stream<double> get playbackLevels;
}

/// [FullDuplexAudioBridge] backed by the vendored
/// `flutter_auto_echo_cancellation_websocket` plugin in local duplex mode.
///
/// The plugin's public WebSocket agent API is not used here: local duplex mode
/// reuses only its native [AudioEngine] (VOICE_COMMUNICATION AudioRecord +
/// AcousticEchoCanceler + same-session AudioTrack) and bridges PCM to Dart.
class PluginFullDuplexAudioBridge
    implements FullDuplexAudioBridge, FullDuplexPlaybackLevelSource {
  PluginFullDuplexAudioBridge({VoicePlugin? plugin})
    : _plugin = plugin ?? VoicePlugin() {
    _subscription = _plugin.eventStream.listen(_handleEvent);
  }

  final VoicePlugin _plugin;
  late final StreamSubscription<VoicePluginEvent> _subscription;

  final StreamController<Uint8List> _captureController =
      StreamController<Uint8List>.broadcast();
  final StreamController<double> _levelController =
      StreamController<double>.broadcast();
  final StreamController<double> _playbackLevelController =
      StreamController<double>.broadcast();
  final StreamController<FullDuplexAecStatus> _statusController =
      StreamController<FullDuplexAecStatus>.broadcast();

  bool _running = false;
  bool _disposed = false;
  int _sampleRate = 16000;
  FullDuplexAecStatus? _status;

  @override
  Stream<Uint8List> get captureStream => _captureController.stream;

  @override
  Stream<double> get inputLevels => _levelController.stream;

  @override
  Stream<double> get playbackLevels => _playbackLevelController.stream;

  @override
  Stream<FullDuplexAecStatus> get aecStatus => _statusController.stream;

  @override
  bool get isRunning => _running;

  @override
  FullDuplexAecStatus? get currentStatus => _status;

  int get sampleRate => _sampleRate;

  void _handleEvent(VoicePluginEvent event) {
    if (_disposed) return;
    if (event is PcmCapturedEvent) {
      if (!_captureController.isClosed) _captureController.add(event.data);
    } else if (event is AudioLevelEvent) {
      // Native AudioEngine emits input RMS from captured frames (isInput) and
      // output RMS from frames actually written to the playback AudioTrack.
      if (event.isInput) {
        if (!_levelController.isClosed) _levelController.add(event.level);
      } else if (!_playbackLevelController.isClosed) {
        _playbackLevelController.add(event.level);
      }
    } else if (event is AECStatusEvent) {
      final status = FullDuplexAecStatus(
        enabled: event.isEnabled,
        supported: event.isSupported,
        type: event.aecType,
      );
      _status = status;
      if (!_statusController.isClosed) _statusController.add(status);
    }
  }

  @override
  Future<bool> checkAecAvailability() => _plugin.checkAECAvailability();

  @override
  Future<bool> start({
    int sampleRate = 16000,
    bool enableNoiseSuppression = true,
    bool enableAutoGainControl = true,
  }) async {
    if (_disposed) throw StateError('The audio bridge has been disposed.');
    if (_running) {
      if (_sampleRate != sampleRate) {
        throw StateError(
          'Full-duplex audio is already running at $_sampleRate Hz; '
          'cannot switch to $sampleRate Hz without stopping.',
        );
      }
      return true;
    }
    _sampleRate = sampleRate;
    final started = await _plugin.startLocalDuplex(
      sampleRate: sampleRate,
      enableNoiseSuppression: enableNoiseSuppression,
      enableAutoGainControl: enableAutoGainControl,
    );
    _running = started;
    return started;
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    await _plugin.stopLocalDuplex();
  }

  @override
  Future<void> enqueuePlayback(Uint8List pcm16) {
    if (pcm16.isEmpty) return Future<void>.value();
    return _plugin.enqueuePlayback(pcm16);
  }

  @override
  Future<void> clearPlayback() => _plugin.clearPlaybackBuffer();

  @override
  Future<void> setMicrophoneMuted(bool muted) =>
      _plugin.setMicrophoneMuted(muted);

  @override
  Future<void> setSpeakerMuted(bool muted) => _plugin.setSpeakerMuted(muted);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    await _subscription.cancel();
    _plugin.dispose();
    await _captureController.close();
    await _levelController.close();
    await _playbackLevelController.close();
    await _statusController.close();
  }
}
