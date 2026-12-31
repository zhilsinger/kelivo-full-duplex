import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'voice_minimized_call_bar.dart';

/// Screen-space placement rules for the movable minimized call bar.
///
/// The standard position remains the approved top placement: 6 dp side
/// margins below the host route's app bar (`safeTop + kToolbarHeight + 8`).
/// Once the user drags the bar, it is clamped inside the device safe area:
///
/// - horizontally: between the left/right safe insets, keeping the bar
///   responsive to landscape notches;
/// - vertically: top at the status-bar safe boundary (so the bar can be
///   dragged over the host AppBar when the user wants to uncover content) and
///   bottom above the bottom safe inset, keyboard inset, and an 8 dp margin.
///
/// The bar keeps its standard near-full-width footprint
/// (`screenWidth - 12 - leftInset - rightInset`), so its height only changes
/// when the viewport width changes (rotation).
class VoiceMinimizedBarGeometry {
  const VoiceMinimizedBarGeometry({
    required this.screenSize,
    required this.barWidth,
    required this.barHeight,
    required this.defaultPosition,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
  });

  /// Standard 6 dp inset used on the left and right of the bar.
  static const double sideMargin = 6;

  /// Standard gap below the host route's app bar.
  static const double standardTopGap = 8;

  /// Gap kept between the bar and the bottom safe inset / keyboard.
  static const double bottomMargin = 8;

  factory VoiceMinimizedBarGeometry.resolve({
    required Size screenSize,
    required EdgeInsets safePadding,
    double viewInsetsBottom = 0,
    double Function(double barWidth)? barHeightForWidth,
  }) {
    final horizontalInsets = safePadding.left + safePadding.right;
    final barWidth = math.max(
      0.0,
      screenSize.width - sideMargin * 2 - horizontalInsets,
    );
    final barHeight =
        (barHeightForWidth ?? VoiceMinimizedCallBar.heightForWidth)(barWidth);
    final defaultPosition = Offset(
      safePadding.left + sideMargin,
      safePadding.top + kToolbarHeight + standardTopGap,
    );
    final bottomObstruction = math.max(safePadding.bottom, viewInsetsBottom);
    final minX = safePadding.left;
    final maxX = math.max(
      minX,
      screenSize.width - safePadding.right - barWidth,
    );
    final minY = safePadding.top;
    final maxY = math.max(
      minY,
      screenSize.height - bottomObstruction - bottomMargin - barHeight,
    );
    return VoiceMinimizedBarGeometry(
      screenSize: screenSize,
      barWidth: barWidth,
      barHeight: barHeight,
      defaultPosition: defaultPosition,
      minX: minX,
      maxX: maxX,
      minY: minY,
      maxY: maxY,
    );
  }

  final Size screenSize;
  final double barWidth;
  final double barHeight;
  final Offset defaultPosition;
  final double minX;
  final double maxX;
  final double minY;
  final double maxY;

  Size get barSize => Size(barWidth, barHeight);

  /// Clamps a top-left bar position into the current safe bounds.
  Offset clamp(Offset position) => Offset(
    position.dx.clamp(minX, maxX).toDouble(),
    position.dy.clamp(minY, maxY).toDouble(),
  );

  /// Resolves the stored drag offset (relative to [defaultPosition]) into a
  /// clamped screen position for the current viewport.
  Offset positionFor(Offset dragOffset) => clamp(defaultPosition + dragOffset);

  /// Converts a dragged screen position back into a stored offset.
  Offset dragOffsetFor(Offset position) => clamp(position) - defaultPosition;

  Rect rectFor(Offset dragOffset) {
    final position = positionFor(dragOffset);
    return Rect.fromLTWH(position.dx, position.dy, barWidth, barHeight);
  }
}

/// Owns the minimized bar's drag offset for the active call session.
///
/// The offset is stored relative to the standard default position so a
/// rotation/resize clamps the bar into the new safe bounds without discarding
/// the user's placement; rotating back restores it. The controller is owned by
/// `VoiceCallOverlay`, which keeps it for the whole active session (across
/// minimize/expand, route changes and home-screen re-entry) and calls [reset]
/// when a new call session starts.
class VoiceMinimizedBarPositionController extends ChangeNotifier {
  Offset _dragOffset = Offset.zero;

  /// Offset from the standard top placement.
  Offset get dragOffset => _dragOffset;

  /// Applies a pointer delta in screen coordinates, clamped to [geometry].
  void dragBy(Offset delta, VoiceMinimizedBarGeometry geometry) {
    final current = geometry.positionFor(_dragOffset);
    final next = geometry.clamp(current + delta);
    _update(next - geometry.defaultPosition);
  }

  /// Moves the bar back to the standard top position.
  void reset() => _update(Offset.zero);

  void _update(Offset value) {
    if (value == _dragOffset) return;
    _dragOffset = value;
    notifyListeners();
  }
}

/// Renders [child] (the minimized call bar) at its stored, clamped position
/// and handles drag movement.
///
/// The pan recognizer wraps the whole bar; child buttons keep their own tap
/// recognizers, so a tap still invokes the control immediately and only
/// movement past the drag slop starts moving the bar. The outer stack only
/// hit-tests the bar itself, leaving the rest of the live chat interactive.
/// Double-tap reset is wired to the bar's non-control header area
/// (`VoiceMinimizedCallBar.onResetPosition`) so it never competes with the
/// controls' tap recognizers.
class VoiceMinimizedBarPositioner extends StatelessWidget {
  const VoiceMinimizedBarPositioner({
    super.key,
    required this.controller,
    required this.child,
  });

  final VoiceMinimizedBarPositionController controller;
  final Widget child;

  /// Key for the gesture-wrapped bar target (drag + double-tap reset).
  static const ValueKey<String> dragTargetKey = ValueKey(
    'voiceMinimizedBarDragTarget',
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final geometry = VoiceMinimizedBarGeometry.resolve(
          screenSize: Size(constraints.maxWidth, constraints.maxHeight),
          safePadding: MediaQuery.paddingOf(context),
          viewInsetsBottom: MediaQuery.viewInsetsOf(context).bottom,
        );
        return AnimatedBuilder(
          animation: controller,
          child: child,
          builder: (context, child) {
            final position = geometry.positionFor(controller.dragOffset);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: position.dx,
                  top: position.dy,
                  width: geometry.barWidth,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.move,
                    child: GestureDetector(
                      key: dragTargetKey,
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (details) =>
                          controller.dragBy(details.delta, geometry),
                      child: child,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
