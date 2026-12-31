import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'voice_avatar_dynamics.dart';
import 'voice_avatar_frame_source.dart';
import 'voice_avatar_id.dart';
import 'voice_avatar_modulation.dart';
import 'voice_avatar_playback.dart';

/// Remembers each avatar's playback position across widget mounts so the
/// full-screen and minimized layouts resume the same frame and position when
/// the selected avatar is rendered by a different layout.
class VoiceAvatarPositionStore {
  VoiceAvatarPositionStore();

  /// Process-wide store used by [VoiceAvatarView] by default.
  static final VoiceAvatarPositionStore shared = VoiceAvatarPositionStore();

  final Map<VoiceAvatarId, VoiceAvatarPlaybackSnapshot> _snapshots =
      <VoiceAvatarId, VoiceAvatarPlaybackSnapshot>{};

  VoiceAvatarPlaybackSnapshot? read(VoiceAvatarId id) => _snapshots[id];

  void write(VoiceAvatarId id, VoiceAvatarPlaybackSnapshot snapshot) {
    _snapshots[id] = snapshot;
  }

  void clear([VoiceAvatarId? id]) {
    if (id == null) {
      _snapshots.clear();
    } else {
      _snapshots.remove(id);
    }
  }
}

/// Connects a [VoiceAvatarPlaybackModel] to a [VoiceAvatarFrameSource].
///
/// The animator is a plain [ChangeNotifier] driven by the widget's UI vsync
/// ticker via [advance]; it never reads audio buffers and never runs a timer
/// on the audio thread. It notifies listeners only when a new approved frame
/// is actually presented, so freezing leaves the exact frame on screen.
class VoiceAvatarAnimator extends ChangeNotifier {
  VoiceAvatarAnimator({
    required this.avatar,
    required VoiceAvatarFrameSource frameSource,
    VoiceAvatarPositionStore? positionStore,
  }) : _source = frameSource,
       _positionStore = positionStore ?? VoiceAvatarPositionStore.shared,
       _model = VoiceAvatarPlaybackModel(avatar: avatar),
       _modulation = VoiceAvatarModulationModel(avatar: avatar) {
    final saved = _positionStore.read(avatar);
    if (saved != null) _model.restore(saved);
  }

  final VoiceAvatarId avatar;
  final VoiceAvatarFrameSource _source;
  final VoiceAvatarPositionStore _positionStore;
  final VoiceAvatarPlaybackModel _model;
  final VoiceAvatarModulationModel _modulation;

  bool _disposed = false;
  bool _started = false;
  bool _syncing = false;
  Object? _loadError;
  int? _pendingTarget;

  VoiceAvatarPlaybackModel get model => _model;

  ui.Image? get image => _source.currentImage;

  /// Index of the frame actually presented on screen (`-1` until loaded).
  int get presentedFrameIndex => _source.currentFrameIndex;

  /// Index of the frame the playback clock currently wants.
  int get frameIndex => _model.frameIndex;

  bool get isReady => _source.isReady;

  bool get isHolding => _model.isHolding;

  bool get isActive => _model.isActive;

  bool get isCertain => _model.isCertain;

  double get intensity => _model.intensity;

  double get rate => _model.rate;

  int get bandIndex => _model.bandIndex;

  /// Current live modulation snapshot (pulse, bloom/flare/pollen, interrupt
  /// acknowledgment and robot pose inputs). Frozen exactly while holding.
  VoiceAvatarModulation get modulation => _modulation.modulation;

  /// Last accepted dynamics input.
  VoiceAvatarDynamics get dynamics => _model.dynamics;

  /// Error raised while loading the approved asset, if any.
  Object? get loadError => _loadError;

  /// Starts loading the approved GIF and restores any saved position.
  Future<void> start() async {
    if (_disposed || _started) return;
    _started = true;
    try {
      await _source.load();
    } catch (error) {
      _loadError = error;
      debugPrint('VoiceAvatarAnimator: failed to load $avatar: $error');
      return;
    }
    if (_disposed || !_source.isReady) return;
    // Present the model's position (restored snapshot or frame 0) even while
    // holding, so a frozen avatar shows the exact frame it was frozen on.
    final target = _model.frameIndex;
    if (target != _source.currentFrameIndex) {
      final presented = await _source.moveToFrame(
        target,
        shouldContinue: () => !_disposed,
      );
      if (_disposed) return;
      if (presented) notifyListeners();
    }
    _savePosition();
    // The source presents frame 0 while loading, which can happen after the
    // view's first build. Always notify so a view that mounted before the
    // decode finished paints the decoded frame (inactive avatars never tick).
    notifyListeners();
    _requestSync();
  }

  /// Applies the verified widget signal plus optional dynamics. Uncertain or
  /// inactive signals hold the exact presented frame; valid signals switch
  /// bands immediately if their hysteresis thresholds are crossed and update
  /// the live modulation.
  void applySignal({
    required bool active,
    double activity = 0.0,
    VoiceAvatarDynamics dynamics = VoiceAvatarDynamics.idle,
  }) {
    if (_disposed) return;
    final bandChanged = _model.applySignal(
      active: active,
      activity: activity,
      dynamics: dynamics,
    );
    final modulationChanged = _modulation.applySignal(
      active: active,
      activity: activity,
      dynamics: dynamics,
    );
    if (bandChanged) {
      _requestSync();
    }
    if (modulationChanged && !_model.isHolding) {
      // Repaint immediately for voice/thinking/interrupt changes even when the
      // GIF frame index itself has not advanced yet (e.g. Earth's 200 ms
      // frames or the procedural robot).
      notifyListeners();
    }
    _savePosition();
  }

  /// Advances the playback and modulation clocks. Call only from the UI
  /// ticker. Returns nothing; listeners are notified only when the presented
  /// frame changed or the live modulation advanced (never while holding).
  void advance(Duration delta) {
    if (_disposed || _model.isHolding) return;
    final frameChanged = _model.advance(delta);
    final modulationAdvanced = _modulation.advance(delta);
    if (!frameChanged && !modulationAdvanced) return;
    _savePosition();
    if (frameChanged) {
      // Record whether the target frame was already on screen before asking
      // for a sync: a synchronous source may update currentFrameIndex inside
      // `_requestSync` and will notify once the seek is presented.
      final alreadyPresented =
          _source.isReady && _model.frameIndex == _source.currentFrameIndex;
      _requestSync();
      // If the target frame is already presented (or the source is not ready
      // yet), still repaint so continuous modulation never stalls.
      if (!_source.isReady || alreadyPresented) {
        notifyListeners();
      }
    } else {
      // Same approved GIF frame (or procedural robot): the pulse/flare/robot
      // pose still changed, so request a repaint from the repaint listenable.
      notifyListeners();
    }
  }

  void _savePosition() {
    _positionStore.write(avatar, _model.snapshot());
  }

  void _requestSync() {
    if (_disposed || !_source.isReady) return;
    final target = _model.frameIndex;
    if (target == _source.currentFrameIndex) return;
    _pendingTarget = target;
    if (_syncing) return;
    _syncing = true;
    unawaited(_runSync());
  }

  Future<void> _runSync() async {
    try {
      while (!_disposed) {
        final target = _pendingTarget;
        if (target == null) break;
        _pendingTarget = null;
        if (target == _source.currentFrameIndex) continue;
        // Never replace the presented frame while the signal is holding.
        if (_model.isHolding) continue;
        final presented = await _source.moveToFrame(
          target,
          shouldContinue: () => !_disposed && !_model.isHolding,
        );
        if (_disposed) break;
        if (presented) notifyListeners();
      }
    } finally {
      _syncing = false;
      if (!_disposed && _pendingTarget != null) {
        _syncing = true;
        unawaited(_runSync());
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _savePosition();
    _disposed = true;
    _pendingTarget = null;
    _source.dispose();
    super.dispose();
  }
}
