import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'voice_avatar_assets.dart';
import 'voice_avatar_id.dart';

/// Source of exact approved GIF frames for one avatar.
///
/// Implementations present at most one [currentImage] at a time and expose the
/// index of the presented frame so animation state stays exact while frozen.
abstract class VoiceAvatarFrameSource {
  VoiceAvatarId get avatar;

  /// Number of frames in the approved loop.
  int get frameCount;

  /// Index of the currently presented frame, or `-1` before [load] succeeds.
  int get currentFrameIndex;

  /// Currently presented frame image, or `null` before [load] succeeds.
  ui.Image? get currentImage;

  /// Whether the first frame has been presented.
  bool get isReady;

  /// Loads and presents frame 0.
  Future<void> load();

  /// Moves the presented frame to [target] (0-based index, wrapped by the
  /// caller). Returns `true` when [target] is presented.
  ///
  /// [shouldContinue] is polled between decodes; when it returns `false` the
  /// seek is abandoned without replacing the presented frame, so freezing
  /// always holds the exact frame that was on screen.
  Future<bool> moveToFrame(int target, {bool Function()? shouldContinue});

  void dispose();
}

/// Streaming decoder for the approved animated GIF assets.
///
/// Uses the exact bytes bundled from the owner handoff at native resolution
/// (no re-encoding, no resampling of artwork). Frames are decoded sequentially
/// through [ui.Codec.getNextFrame] and only the presented frame is retained,
/// so even the 640-frame Earth loop keeps memory bounded. Decoding runs on the
/// Flutter engine's image decoder, never on the audio thread.
class GifVoiceAvatarFrameSource implements VoiceAvatarFrameSource {
  GifVoiceAvatarFrameSource({
    required this.avatar,
    Future<ByteData> Function(String key)? assetLoader,
  }) : _assetLoader = assetLoader ?? rootBundle.load;

  @override
  final VoiceAvatarId avatar;

  final Future<ByteData> Function(String key) _assetLoader;

  Object? _loadError;
  Uint8List? _bytes;
  ui.Codec? _codec;
  ui.Image? _currentImage;
  int _currentIndex = -1;
  int _decodedThrough = -1;
  bool _disposed = false;
  final List<ui.Image> _retired = <ui.Image>[];

  /// Last load/decode error, if any (never swallowed silently).
  Object? get lastError => _loadError;

  @override
  int get frameCount => voiceAvatarSpec(avatar).frameCount;

  bool get _procedural => voiceAvatarSpec(avatar).isProcedural;

  @override
  int get currentFrameIndex => _currentIndex;

  @override
  ui.Image? get currentImage => _currentImage;

  @override
  bool get isReady =>
      _currentImage != null || (_procedural && _currentIndex == 0);

  @override
  Future<void> load() async {
    if (_disposed || isReady) return;
    final spec = voiceAvatarSpec(avatar);
    if (spec.isProcedural) {
      // Procedural avatars (the original robot) are painted in code and have
      // no GIF asset to decode. Presenting "frame 0" just marks readiness.
      _currentIndex = 0;
      return;
    }
    try {
      final data = await _assetLoader(spec.assetPath);
      if (_disposed) return;
      _bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final codec = await ui.instantiateImageCodec(_bytes!);
      if (_disposed) {
        codec.dispose();
        return;
      }
      _codec = codec;
      _decodedThrough = -1;
      assert(
        codec.frameCount == spec.frameCount,
        '${spec.assetPath} frame count changed: ${codec.frameCount} != '
        '${spec.frameCount}',
      );
      await moveToFrame(0);
    } catch (error) {
      _loadError = error;
      debugPrint('VoiceAvatar: failed to load ${spec.assetPath}: $error');
    }
  }

  @override
  Future<bool> moveToFrame(
    int target, {
    bool Function()? shouldContinue,
  }) async {
    if (_disposed) return false;
    if (_procedural) {
      if (target != 0) return false;
      if (shouldContinue != null && !shouldContinue()) return false;
      _currentIndex = 0;
      return true;
    }
    if (_bytes == null) return false;
    final count = frameCount;
    if (target < 0 || target >= count) return false;
    if (target == _currentIndex) return true;
    if (shouldContinue != null && !shouldContinue()) return false;

    // Sequential decoding is forward-only. If the requested frame is at or
    // behind the last frame produced by the current codec (loop wrap, resume
    // seek, or a cancelled earlier seek), restart the codec from frame 0.
    if (_codec == null || (_decodedThrough >= 0 && target <= _decodedThrough)) {
      final restarted = await _restartCodec(shouldContinue);
      if (!restarted) return false;
    }

    while (_decodedThrough < target) {
      if (shouldContinue != null && !shouldContinue()) return false;
      final UiFrame frame;
      try {
        frame = await _codec!.getNextFrame();
      } catch (error) {
        _loadError = error;
        debugPrint('VoiceAvatar: decode failed for $avatar: $error');
        return false;
      }
      if (_disposed) {
        frame.image.dispose();
        return false;
      }
      final index = _decodedThrough + 1;
      _decodedThrough = index;
      if (index == target) {
        if (shouldContinue != null && !shouldContinue()) {
          frame.image.dispose();
          return false;
        }
        _present(frame.image, index);
        return true;
      }
      frame.image.dispose();
    }
    return _currentIndex == target;
  }

  Future<bool> _restartCodec(bool Function()? shouldContinue) async {
    if (shouldContinue != null && !shouldContinue()) return false;
    final old = _codec;
    _codec = null;
    old?.dispose();
    _decodedThrough = -1;
    try {
      final codec = await ui.instantiateImageCodec(_bytes!);
      if (_disposed) {
        codec.dispose();
        return false;
      }
      _codec = codec;
      _decodedThrough = -1;
      return true;
    } catch (error) {
      _loadError = error;
      debugPrint('VoiceAvatar: codec restart failed for $avatar: $error');
      return false;
    }
  }

  void _present(ui.Image image, int index) {
    final old = _currentImage;
    _currentImage = image;
    _currentIndex = index;
    if (old != null) {
      _retired.add(old);
      // Keep the two most recently replaced frames so an in-flight rasterized
      // picture can never reference a disposed image; dispose older ones.
      while (_retired.length > 2) {
        _retired.removeAt(0).dispose();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _codec?.dispose();
    _codec = null;
    for (final image in _retired) {
      image.dispose();
    }
    _retired.clear();
    _currentImage?.dispose();
    _currentImage = null;
    _currentIndex = -1;
    _bytes = null;
  }
}

/// Local alias so the frame returned by `ui.Codec.getNextFrame` does not
/// collide with other `FrameInfo` types in the app.
typedef UiFrame = ui.FrameInfo;
