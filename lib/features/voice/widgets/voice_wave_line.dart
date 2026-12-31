import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/services/voice/voice_visual_signal.dart';

/// Where a [VoiceWaveLine] is painted; selects sensible size/opacity defaults.
enum VoiceWaveLineVariant {
  /// Full-screen header, left and just above the Listening title.
  fullScreen,

  /// Expanded avatar-fill view, overlaid below the header above the hero.
  avatarExpanded,

  /// Minimized black bar, painted behind the name/state area.
  minimizedBar,
}

/// Visual tuning for [VoiceWaveLine]. Names/values are shared by the painter
/// so tests can assert the energy-to-amplitude mapping deterministically.
@immutable
class VoiceWaveLineStyle {
  const VoiceWaveLineStyle({
    required this.height,
    required this.maxAmplitude,
    required this.strokeWidth,
    required this.opacity,
    required this.assistantGain,
    required this.micSpeed,
    required this.assistantSpeed,
    required this.interruptDuration,
  });

  final double height;
  final double maxAmplitude;
  final double strokeWidth;
  final double opacity;

  /// Assistant playback energy is rendered gentler than user speech.
  final double assistantGain;

  /// Phase speed (rad/s) contributed by full-scale mic energy.
  final double micSpeed;

  /// Phase speed (rad/s) contributed by full-scale assistant energy.
  final double assistantSpeed;

  /// Duration of the interruption contraction + ripple reaction.
  final Duration interruptDuration;

  static const VoiceWaveLineStyle fullScreen = VoiceWaveLineStyle(
    height: 22,
    maxAmplitude: 8.5,
    strokeWidth: 2.2,
    opacity: 1.0,
    assistantGain: 0.42,
    micSpeed: 9.0,
    assistantSpeed: 5.0,
    interruptDuration: Duration(milliseconds: 650),
  );

  static const VoiceWaveLineStyle avatarExpanded = VoiceWaveLineStyle(
    height: 22,
    maxAmplitude: 8.5,
    strokeWidth: 2.2,
    opacity: 1.0,
    assistantGain: 0.42,
    micSpeed: 9.0,
    assistantSpeed: 5.0,
    interruptDuration: Duration(milliseconds: 650),
  );

  /// Subtle background line for the minimized black bar.
  static const VoiceWaveLineStyle minimizedBar = VoiceWaveLineStyle(
    height: 32,
    maxAmplitude: 8.0,
    strokeWidth: 1.6,
    opacity: 0.62,
    assistantGain: 0.42,
    micSpeed: 8.0,
    assistantSpeed: 4.5,
    interruptDuration: Duration(milliseconds: 650),
  );

  static VoiceWaveLineStyle of(VoiceWaveLineVariant variant) =>
      switch (variant) {
        VoiceWaveLineVariant.fullScreen => fullScreen,
        VoiceWaveLineVariant.avatarExpanded => avatarExpanded,
        VoiceWaveLineVariant.minimizedBar => minimizedBar,
      };

  @override
  bool operator ==(Object other) =>
      other is VoiceWaveLineStyle &&
      other.height == height &&
      other.maxAmplitude == maxAmplitude &&
      other.strokeWidth == strokeWidth &&
      other.opacity == opacity &&
      other.assistantGain == assistantGain &&
      other.micSpeed == micSpeed &&
      other.assistantSpeed == assistantSpeed &&
      other.interruptDuration == interruptDuration;

  @override
  int get hashCode => Object.hash(
    height,
    maxAmplitude,
    strokeWidth,
    opacity,
    assistantGain,
    micSpeed,
    assistantSpeed,
    interruptDuration,
  );
}

/// Mutable render inputs shared between the widget state and
/// [VoiceWavePainter]; updated on signal changes/ticker ticks and read during
/// paint, so frames repaint without rebuilding the widget tree.
class VoiceWaveRenderState {
  double micLevel = 0;
  double assistantLevel = 0;
  double amplitude = 0;
  double phase = 0;
  double interruptProgress = 0;
  bool reduceMotion = false;
  VoiceWaveLineVariant variant = VoiceWaveLineVariant.fullScreen;

  bool get hasEnergy => amplitude > 0.01;
}

/// Blue-cyan electric voice-reactive line driven only by verified
/// [VoiceVisualSignal] data.
///
/// Behaviour:
/// - Idle/calm: a flat blue→cyan→blue line. With no verified energy the phase
///   does not advance, so there is no fake motion.
/// - User speech: wave amplitude and travel speed scale with the smoothed
///   microphone level (`micLevel`).
/// - Assistant voice: gentler amplitude/speed scaled by `assistantLevel`
///   (assistant gain < 1).
/// - Interruption/barge-in: an `interruptPulse` change triggers a brief
///   non-angry reaction — the line contracts inward, flashes toward soft
///   cyan-white, and emits a quiet expanding ripple.
/// - Missing/uncertain signal: levels hold through the controller's hold
///   window and then calm; no random or time-based motion.
/// - Reduced motion (`MediaQueryData.disableAnimations`) or `animate: false`
///   paints the calm static line and never schedules a ticker.
///
/// The widget is wrapped in [IgnorePointer] + [ExcludeSemantics]: it is purely
/// decorative and never blocks taps or drag gestures.
class VoiceWaveLine extends StatefulWidget {
  const VoiceWaveLine({
    super.key,
    this.signal,
    this.variant = VoiceWaveLineVariant.fullScreen,
    this.style,
    this.animate = true,
  });

  /// Verified visual signal source. When null the line stays calm.
  final ValueListenable<VoiceVisualSignal>? signal;

  final VoiceWaveLineVariant variant;

  /// Optional style override; defaults to [VoiceWaveLineStyle.of] `variant`.
  final VoiceWaveLineStyle? style;

  /// Global animation switch (reduced-motion is always respected).
  final bool animate;

  @override
  State<VoiceWaveLine> createState() => _VoiceWaveLineState();
}

class _VoiceWaveLineState extends State<VoiceWaveLine>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final _WaveRepaint _repaint;
  late final VoiceWaveRenderState _renderState;

  VoiceVisualSignal _signal = const VoiceVisualSignal.silent();
  Duration _clock = Duration.zero;
  Duration _lastTick = Duration.zero;
  Duration? _interruptStartedAt;
  int _lastPulse = 0;
  double _phase = 0;
  bool _reduceMotion = false;
  bool _tickerRunning = false;

  VoiceWaveLineStyle get _style =>
      widget.style ?? VoiceWaveLineStyle.of(widget.variant);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _repaint = _WaveRepaint();
    _renderState = VoiceWaveRenderState()..variant = widget.variant;
    _signal = widget.signal?.value ?? const VoiceVisualSignal.silent();
    _lastPulse = _signal.interruptPulse;
    widget.signal?.addListener(_onSignalChanged);
    _updateRenderState();
    _syncTicker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce != _reduceMotion) {
      _reduceMotion = reduce;
      _updateRenderState();
      _repaint.mark();
      _syncTicker();
    }
  }

  @override
  void didUpdateWidget(covariant VoiceWaveLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.signal, widget.signal)) {
      oldWidget.signal?.removeListener(_onSignalChanged);
      widget.signal?.addListener(_onSignalChanged);
      _signal = widget.signal?.value ?? const VoiceVisualSignal.silent();
      _lastPulse = _signal.interruptPulse;
      _interruptStartedAt = null;
    }
    if (oldWidget.animate != widget.animate) {
      if (!widget.animate) _interruptStartedAt = null;
    }
    _updateRenderState();
    _repaint.mark();
    _syncTicker();
  }

  void _onSignalChanged() {
    final next = widget.signal?.value ?? const VoiceVisualSignal.silent();
    _signal = next;
    final pulse = next.interruptPulse;
    if (pulse != _lastPulse) {
      if (pulse > _lastPulse && pulse > 0) {
        _interruptStartedAt = _clock;
      }
      _lastPulse = pulse;
    }
    _updateRenderState();
    _repaint.mark();
    _syncTicker();
  }

  ({double mic, double assistant}) _levels() {
    final signal = _signal;
    if (!signal.active) return (mic: 0.0, assistant: 0.0);
    return (
      mic: _clampLevel(signal.micLevel),
      assistant: _clampLevel(signal.assistantLevel),
    );
  }

  static double _clampLevel(double value) {
    if (!value.isFinite || value.isNegative) return 0;
    return value.clamp(0.0, 1.0).toDouble();
  }

  bool get _motionDisabled => _reduceMotion || !widget.animate;

  void _updateRenderState() {
    final style = _style;
    final disabled = _motionDisabled;
    final levels = _levels();
    final amplitude = disabled
        ? 0.0
        : math.min(
            style.maxAmplitude,
            levels.mic * style.maxAmplitude +
                levels.assistant * style.maxAmplitude * style.assistantGain,
          );
    var progress = 0.0;
    final started = _interruptStartedAt;
    if (!disabled && started != null) {
      final elapsed = _clock - started;
      final total = style.interruptDuration.inMicroseconds;
      progress = total <= 0
          ? 1.0
          : (elapsed.inMicroseconds / total).clamp(0.0, 1.0).toDouble();
      if (progress >= 1.0) {
        _interruptStartedAt = null;
        progress = 0.0;
      }
    } else if (disabled) {
      _interruptStartedAt = null;
    }
    _renderState
      ..micLevel = levels.mic
      ..assistantLevel = levels.assistant
      ..amplitude = amplitude
      ..phase = _phase
      ..interruptProgress = progress
      ..reduceMotion = disabled
      ..variant = widget.variant;
  }

  void _syncTicker() {
    final levels = _levels();
    final hasEnergy = levels.mic > 0.001 || levels.assistant > 0.001;
    final interruptActive = _interruptStartedAt != null;
    final shouldRun = !_motionDisabled && (hasEnergy || interruptActive);
    if (shouldRun && !_tickerRunning) {
      _lastTick = Duration.zero;
      _ticker.start();
      _tickerRunning = true;
    } else if (!shouldRun && _tickerRunning) {
      _ticker.stop();
      _tickerRunning = false;
      _lastTick = Duration.zero;
    }
  }

  void _onTick(Duration elapsed) {
    final dt = elapsed - _lastTick;
    _lastTick = elapsed;
    if (dt <= Duration.zero) return;
    _clock += dt;
    final style = _style;
    final levels = _levels();
    final speed =
        levels.mic * style.micSpeed + levels.assistant * style.assistantSpeed;
    if (speed > 0) {
      _phase += dt.inMicroseconds / 1000000.0 * speed;
    }
    _updateRenderState();
    _repaint.mark();
    _syncTicker();
  }

  @override
  void dispose() {
    widget.signal?.removeListener(_onSignalChanged);
    if (_tickerRunning) _ticker.stop();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = _style;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: SizedBox(
          height: style.height,
          width: double.infinity,
          child: RepaintBoundary(
            child: CustomPaint(
              key: ValueKey<String>(
                'voiceWaveLinePaint-${widget.variant.name}',
              ),
              painter: VoiceWavePainter(
                renderState: _renderState,
                style: style,
                repaint: _repaint,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}

class _WaveRepaint extends ChangeNotifier {
  void mark() => notifyListeners();
}

/// Paints the blue-cyan electric line and the interruption ripple.
///
/// [renderState] is shared with the widget state and mutated in place; frames
/// repaint via [repaint] without rebuilding. Exposed for deterministic tests
/// (`amplitude`, `phase`, `interruptProgress`).
class VoiceWavePainter extends CustomPainter {
  VoiceWavePainter({
    required this.renderState,
    required this.style,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final VoiceWaveRenderState renderState;
  final VoiceWaveLineStyle style;

  static const Color _blue = Color(0xFF2E69F5);
  static const Color _cyan = Color(0xFF38BDF8);
  static const Color _flash = Color(0xFFE6FBFF);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || size.width <= 0 || size.height <= 0) return;
    final state = renderState;
    final progress = state.interruptProgress.clamp(0.0, 1.0).toDouble();
    final beat = progress > 0 && progress < 1
        ? math.sin(math.pi * progress)
        : 0.0;
    final amplitude = state.amplitude * (1.0 - 0.55 * beat);
    final horizontalInset = size.width * 0.10 * beat;
    final span = size.width - horizontalInset * 2;
    if (span <= 0) return;
    final centerY = size.height / 2;
    final phase = state.phase;

    const segments = 72;
    final path = Path();
    for (var i = 0; i <= segments; i++) {
      final t = i / segments;
      final envelope = math.pow(math.sin(math.pi * t), 0.6).toDouble();
      final wave =
          0.62 * math.sin(t * math.pi * 3.1 + phase) +
          0.38 * math.sin(t * math.pi * 5.7 - phase * 0.8 + 0.9);
      final x = horizontalInset + span * t;
      final y = centerY + amplitude * envelope * wave;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final rect = Rect.fromLTWH(horizontalInset, 0, span, size.height);
    final colors = <Color>[
      for (final color in const <Color>[_blue, _cyan, _blue])
        Color.lerp(
          color,
          _flash,
          0.55 * beat,
        )!.withValues(alpha: style.opacity),
    ];
    final shader = LinearGradient(colors: colors).createShader(rect);

    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.strokeWidth * 3.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true
      ..color = Color.lerp(
        _cyan,
        _flash,
        0.5 * beat,
      )!.withValues(alpha: (0.16 + 0.16 * beat) * style.opacity)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    canvas.drawPath(path, glowPaint);

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true
      ..shader = shader;
    canvas.drawPath(path, linePaint);

    if (beat > 0) {
      // Soft expanding ripple(s): cyan/white, never red/angry.
      final primaryRadius = size.width * (0.10 + 0.42 * progress);
      final primaryRect = Rect.fromCenter(
        center: Offset(size.width / 2, centerY),
        width: primaryRadius * 2,
        height: math.max(primaryRadius * 0.9, size.height * 0.75),
      );
      canvas.drawOval(
        primaryRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..isAntiAlias = true
          ..color = Color.lerp(
            _cyan,
            _flash,
            0.6,
          )!.withValues(alpha: 0.40 * beat * style.opacity),
      );
      final delayed = (progress - 0.18).clamp(0.0, 1.0).toDouble();
      if (delayed > 0) {
        final secondRadius = size.width * (0.06 + 0.34 * delayed);
        final alpha = (1.0 - delayed) * 0.28 * style.opacity;
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(size.width / 2, centerY),
            width: secondRadius * 2,
            height: math.max(secondRadius * 0.9, size.height * 0.75),
          ),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.3
            ..isAntiAlias = true
            ..color = Color.lerp(_cyan, _flash, 0.5)!.withValues(alpha: alpha),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant VoiceWavePainter oldDelegate) =>
      !identical(oldDelegate.renderState, renderState) ||
      oldDelegate.style != style;
}
