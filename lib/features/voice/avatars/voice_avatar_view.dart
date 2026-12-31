import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'voice_avatar_animator.dart';
import 'voice_avatar_assets.dart';
import 'voice_avatar_dynamics.dart';
import 'voice_avatar_effects.dart';
import 'voice_avatar_frame_source.dart';
import 'voice_avatar_id.dart';
import 'voice_avatar_robot_painter.dart';
import 'voice_avatar_visual_scope.dart';

/// Displays one approved full-duplex voice avatar.
///
/// The widget renders the exact owner-approved GIF artwork for [avatar] and
/// drives it from the verified session [active] flag and 0..1 workload
/// [activity] value:
///
/// - `active == false` (idle, paused, ended, or no call) freezes the whole
///   animation at the exact current frame; resuming continues from that
///   position.
/// - A missing or uncertain activity value (`NaN`, infinite, or negative)
///   also holds the current frame, with or without `active`.
/// - Animation runs off the UI vsync ticker and decoded image frames are
///   presented only when the playback clock advances; nothing runs on the
///   audio thread and nothing animates while idle.
/// - Optional live [dynamics] (voice level, thinking depth, interruption
///   pulse, or the per-field [voiceLevel] / [thinkingLevel] /
///   [interruptPulse] overrides) scale the pulse, per-avatar effects and
///   robot pose from verified signals. Defaults keep every approved baseline
///   rate/band unchanged; an uncertain dynamics value holds the current frame.
/// - When neither [dynamics] nor a per-field override is supplied, the
///   nearest [VoiceAvatarVisualScope] drives the same dynamics from the live
///   `VoiceVisualSignal` (voice level, thinking depth and barge-in pulse), so
///   call-surface avatars respond to the real signal without extra plumbing.
///   With no scope mounted (plain previews/tests) the neutral idle dynamics
///   preserve the approved baseline exactly.
/// - Platform reduced motion (`MediaQuery.disableAnimations`) is treated as
///   inactive: the avatar never engages and freezes at the exact current
///   frame. The original code-drawn robot (`VoiceAvatarId.robot`) is painted
///   procedurally with the same footprint and semantics.
///
/// Footprint is a stable matched square shared across avatars and layouts:
/// every avatar occupies `size x size`, and the lava lamp paints its approved
/// narrow rectangular frame (`2/3` width) centered inside that slot. When
/// [size] is null the widget uses a square aspect ratio in its parent
/// constraints.
class VoiceAvatarView extends StatefulWidget {
  const VoiceAvatarView({
    super.key,
    required this.avatar,
    required this.active,
    this.activity = 0.0,
    this.size,
    this.fit = BoxFit.contain,
    this.borderRadius,
    this.semanticsLabel,
    this.dynamics,
    this.voiceLevel,
    this.thinkingLevel,
    this.interruptPulse,
    @visibleForTesting this.debugAnimator,
  }) : assert(size == null || size > 0, 'size must be positive');

  /// Which approved avatar to draw.
  final VoiceAvatarId avatar;

  /// Confirmed session activity. `false` freezes the entire animation.
  final bool active;

  /// Verified workload intensity in `0.0..1.0`. Non-finite or negative values
  /// are treated as an uncertain signal and hold the current frame.
  final double activity;

  /// Footprint side in logical pixels. Every avatar occupies a matched
  /// `size x size` slot; the lava lamp keeps its approved slim frame centered
  /// inside it. When null the widget uses a square aspect ratio inside its
  /// parent constraints.
  final double? size;

  /// How the approved frame is fitted into the footprint.
  final BoxFit fit;

  /// Optional clip radius. Approved GIFs are opaque on their authored
  /// background, so callers may pass a radius to compose them as a tile.
  final BorderRadius? borderRadius;

  /// Semantics label override. Defaults to `'<Name> voice avatar'`.
  final String? semanticsLabel;

  /// Optional verified live dynamics (voice level, thinking depth, barge-in
  /// pulse). When null the nearest [VoiceAvatarVisualScope] supplies them;
  /// with no scope the neutral [VoiceAvatarDynamics.idle] preserves the exact
  /// approved animation rates for the nine GIF avatars and keeps the robot
  /// absolutely still until a certain active signal arrives.
  final VoiceAvatarDynamics? dynamics;

  /// Optional per-field override for [VoiceAvatarDynamics.voiceLevel].
  final double? voiceLevel;

  /// Optional per-field override for [VoiceAvatarDynamics.thinkingLevel].
  final VoiceAvatarThinkingLevel? thinkingLevel;

  /// Optional per-field override for [VoiceAvatarDynamics.interruptPulse].
  final double? interruptPulse;

  /// Test seam: inject a pre-built animator (for fake frame sources).
  @visibleForTesting
  final VoiceAvatarAnimator? debugAnimator;

  @override
  State<VoiceAvatarView> createState() => _VoiceAvatarViewState();
}

class _VoiceAvatarViewState extends State<VoiceAvatarView>
    with SingleTickerProviderStateMixin {
  /// Maximum playback time credited per ticker tick. Protects the approved
  /// loop from jumping ahead if the app was backgrounded mid-frame.
  static const Duration _maxTickDelta = Duration(milliseconds: 250);

  late final Ticker _ticker;
  VoiceAvatarAnimator? _animator;
  bool _ownsAnimator = true;
  bool _tickerRunning = false;
  bool _reduceMotion = false;
  Duration? _lastTick;

  /// Dynamics projected from the nearest [VoiceAvatarVisualScope], if any.
  VoiceAvatarDynamics? _scopeDynamics;

  /// Last observed monotonic `VoiceVisualSignal.interruptPulse` counter.
  int? _lastScopePulseCounter;

  /// Transient `0..1` edge generated from one counter increment.
  double _scopeInterruptPulse = 0;

  bool _scopePulseResetScheduled = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    // The verified signal is first applied in [didChangeDependencies], once
    // the platform reduced-motion preference is known, so reduced motion
    // never engages the avatar even for a single frame.
    _createAnimator(applySignal: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _applySignal();
    _syncTicker();
  }

  @override
  void didUpdateWidget(VoiceAvatarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final avatarChanged = oldWidget.avatar != widget.avatar;
    final animatorChanged = oldWidget.debugAnimator != widget.debugAnimator;
    if (avatarChanged || animatorChanged) {
      _detachAnimator();
      _createAnimator();
      return;
    }
    _applySignal();
    _syncTicker();
  }

  /// Combines the optional [VoiceAvatarView.dynamics] model (or the scope
  /// fallback) with the optional per-field convenience overrides.
  VoiceAvatarDynamics _resolvedDynamics() {
    var resolved =
        widget.dynamics ?? _scopeDynamics ?? VoiceAvatarDynamics.idle;
    final voice = widget.voiceLevel;
    if (voice != null) resolved = resolved.copyWith(voiceLevel: voice);
    final thinking = widget.thinkingLevel;
    if (thinking != null) resolved = resolved.copyWith(thinkingLevel: thinking);
    final interrupt = widget.interruptPulse;
    if (interrupt != null) {
      resolved = resolved.copyWith(interruptPulse: interrupt);
    }
    return resolved;
  }

  /// Projects one scope frame onto dynamics and adapts the monotonic
  /// `interruptPulse` counter into a one-frame `1.0 -> 0.0` rising edge.
  VoiceAvatarDynamics _scopeDynamicsFor(VoiceAvatarVisualFrame frame) {
    final counter = frame.interruptPulse;
    if (_lastScopePulseCounter != counter) {
      _lastScopePulseCounter = counter;
      if (counter > 0) {
        _scopeInterruptPulse = 1.0;
        _scheduleScopePulseReset();
      } else {
        _scopeInterruptPulse = 0.0;
      }
    }
    return frame.toDynamics(interruptPulse: _scopeInterruptPulse);
  }

  /// Drops the transient scope interrupt edge after the frame that delivered
  /// it, so the next real barge-in (counter increment) is a fresh rising edge.
  void _scheduleScopePulseReset() {
    if (_scopePulseResetScheduled) return;
    _scopePulseResetScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scopePulseResetScheduled = false;
      if (!mounted || _scopeInterruptPulse == 0) return;
      _scopeInterruptPulse = 0;
      final scope = _scopeDynamics;
      if (scope != null) {
        _scopeDynamics = scope.copyWith(interruptPulse: 0);
      }
      final animator = _animator;
      if (animator == null) return;
      animator.applySignal(
        active: widget.active && !_reduceMotion,
        activity: widget.activity,
        dynamics: _resolvedDynamics(),
      );
    });
  }

  void _applySignal() {
    final frame = VoiceAvatarVisualScope.maybeFrameOf(context);
    if (frame == null) {
      _scopeDynamics = null;
      _lastScopePulseCounter = null;
      _scopeInterruptPulse = 0;
    } else {
      _scopeDynamics = _scopeDynamicsFor(frame);
    }
    final animator = _animator;
    if (animator == null) return;
    animator.applySignal(
      active: widget.active && !_reduceMotion,
      activity: widget.activity,
      dynamics: _resolvedDynamics(),
    );
  }

  void _createAnimator({bool applySignal = true}) {
    final external = widget.debugAnimator;
    assert(
      external == null || external.avatar == widget.avatar,
      'debugAnimator must match the widget avatar',
    );
    final animator =
        external ??
        VoiceAvatarAnimator(
          avatar: widget.avatar,
          frameSource: GifVoiceAvatarFrameSource(avatar: widget.avatar),
        );
    _ownsAnimator = external == null;
    _animator = animator;
    if (applySignal) _applySignal();
    unawaited(animator.start());
    _syncTicker();
  }

  void _detachAnimator() {
    final animator = _animator;
    if (animator == null) return;
    _stopTicker();
    if (_ownsAnimator) animator.dispose();
    _animator = null;
    _lastTick = null;
  }

  void _syncTicker() {
    final animator = _animator;
    final shouldRun = animator != null && !animator.isHolding;
    if (shouldRun && !_tickerRunning) {
      _lastTick = null;
      _ticker.start();
      _tickerRunning = true;
    } else if (!shouldRun && _tickerRunning) {
      _stopTicker();
    }
  }

  void _stopTicker() {
    if (_tickerRunning) {
      _ticker.stop();
      _tickerRunning = false;
    }
    _lastTick = null;
  }

  void _onTick(Duration elapsed) {
    final animator = _animator;
    if (animator == null) return;
    final last = _lastTick;
    _lastTick = elapsed;
    if (last == null) return;
    var delta = elapsed - last;
    if (delta <= Duration.zero) return;
    if (delta > _maxTickDelta) delta = _maxTickDelta;
    animator.advance(delta);
    if (animator.isHolding) _syncTicker();
  }

  @override
  void dispose() {
    _detachAnimator();
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spec = voiceAvatarSpec(widget.avatar);
    final animator = _animator!;
    final size = widget.size;

    Widget frame = CustomPaint(
      key: ValueKey<String>('voiceAvatarPaint-${widget.avatar.name}'),
      painter: _VoiceAvatarFramePainter(
        avatar: widget.avatar,
        animator: animator,
        fit: widget.fit,
      ),
      child: const SizedBox.expand(),
    );

    final BorderRadius? radius = widget.borderRadius;
    if (radius != null && radius != BorderRadius.zero) {
      frame = ClipRRect(borderRadius: radius, child: frame);
    }

    // Every avatar occupies the same square footprint slot so switching
    // avatars never shifts the layout. The lava lamp's narrow approved frame
    // (2/3 width) is letterboxed inside this slot by the painter's BoxFit.
    final Widget footprint;
    if (size != null) {
      footprint = SizedBox.square(dimension: size, child: frame);
    } else {
      footprint = AspectRatio(aspectRatio: 1.0, child: frame);
    }

    return Semantics(
      container: true,
      image: true,
      label: widget.semanticsLabel ?? '${spec.displayName} voice avatar',
      child: footprint,
    );
  }
}

class _VoiceAvatarFramePainter extends CustomPainter {
  _VoiceAvatarFramePainter({
    required this.avatar,
    required this.animator,
    required this.fit,
  }) : super(repaint: animator);

  final VoiceAvatarId avatar;
  final VoiceAvatarAnimator animator;
  final BoxFit fit;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final spec = voiceAvatarSpec(avatar);
    final mod = animator.modulation;
    if (spec.isProcedural) {
      paintVoiceAvatarRobot(canvas, size, mod);
      return;
    }
    final image = animator.image;
    if (image == null) return;
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(fit, imageSize, size);
    final srcRect = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & imageSize,
    );
    final dstRect = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..isAntiAlias = true;
    // Never engaged (idle from the start): paint the exact approved frame with
    // no clip, transform, colour filter or overlay.
    if (!mod.engaged) {
      canvas.drawImageRect(image, srcRect, dstRect, paint);
      return;
    }

    // Engaged (active or frozen mid-activity): every layer — artwork pulse,
    // colour pop, per-avatar effects, interruption acknowledgment — shares
    // the frozen modulation snapshot, so idle freezes the exact visible frame.
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final center = size.center(Offset.zero);
    final pulse = mod.pulseScale;
    if (pulse.isFinite && pulse > 0 && (pulse - 1.0).abs() > 1e-6) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(pulse);
      canvas.translate(-center.dx, -center.dy);
    }
    final popFilter = voiceAvatarColorPopFilter(mod.colorPop);
    if (popFilter != null) paint.colorFilter = popFilter;
    canvas.drawImageRect(image, srcRect, dstRect, paint);
    paintVoiceAvatarEffects(canvas, size, dstRect, avatar, mod);
    if (pulse.isFinite && pulse > 0 && (pulse - 1.0).abs() > 1e-6) {
      canvas.restore();
    }
    paintVoiceAvatarInterruptAck(canvas, size, mod);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VoiceAvatarFramePainter oldDelegate) =>
      oldDelegate.avatar != avatar ||
      oldDelegate.animator != animator ||
      oldDelegate.fit != fit;
}
