import 'dart:async';
import 'dart:typed_data';

import '../asr/asr_audio_capture.dart';
import 'full_duplex_audio_bridge.dart';

// ignore_for_file: prefer_initializing_formals

/// [AsrAudioCapture] that consumes the post-AEC PCM stream of a running
/// [FullDuplexAudioBridge] instead of opening a second microphone recorder.
///
/// The bridge owns the microphone for the whole full-duplex session, so
/// stopping a recognition session only closes this session's view of the
/// stream; the bridge keeps capturing for barge-in detection and the next
/// utterance.
final class PluginAsrAudioCapture implements AsrAudioCapture {
  PluginAsrAudioCapture({required FullDuplexAudioBridge bridge})
    : _bridge = bridge;

  final FullDuplexAudioBridge _bridge;
  StreamController<Uint8List>? _controller;
  StreamSubscription<Uint8List>? _bridgeSubscription;
  bool _disposed = false;

  @override
  Future<bool> hasPermission() async {
    _ensureNotDisposed();
    if (_bridge.isRunning) return true;
    return _bridge.start();
  }

  @override
  Future<Stream<Uint8List>> start({required int sampleRate}) async {
    _ensureNotDisposed();
    if (!_bridge.isRunning) {
      final started = await _bridge.start(sampleRate: sampleRate);
      if (!started) {
        throw StateError('The full-duplex audio engine could not start.');
      }
    }
    await _detach();
    final controller = StreamController<Uint8List>();
    _controller = controller;
    _bridgeSubscription = _bridge.captureStream.listen(
      (chunk) {
        if (!controller.isClosed) controller.add(chunk);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!controller.isClosed) controller.addError(error, stackTrace);
      },
    );
    return controller.stream;
  }

  @override
  Future<void> stop() => _detach();

  @override
  Future<void> cancel() => _detach();

  Future<void> _detach() async {
    await _bridgeSubscription?.cancel();
    _bridgeSubscription = null;
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await _detach();
    _disposed = true;
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('The full-duplex capture has been disposed.');
    }
  }
}
