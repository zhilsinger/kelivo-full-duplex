import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../../icons/lucide_adapter.dart';
import 'voice_avatar_activity.dart';
import 'voice_avatar_assets.dart';
import 'voice_avatar_id.dart';
import 'voice_avatar_store.dart';
import 'voice_avatar_view.dart';

/// Simple selection grid for the ten selectable avatars: the nine approved
/// GIF designs plus the original code-drawn robot.
///
/// While the picker is open, every **visible** tile plays a live preview of the
/// real animated avatar (`active: true` with the natural 1x
/// [previewActivity] baseline; the robot previews its talking/dancing pose,
/// or its still idle tile with a subtle glow when frozen). Previews respect
/// the existing freeze rules and stay cheap:
/// - a tile freezes while it is scrolled out of the viewport
///   (`VisibilityDetector`), while its route is not current (dialog covered),
///   while `TickerMode` is disabled, or when the platform asks for reduced
///   motion (`MediaQuery.disableAnimations`);
/// - `animatePreviews: false` keeps every thumbnail frozen on its first frame;
/// - the shared [VoiceAvatarPositionStore] keeps the frame position continuous
///   between a picker preview and the live call surfaces.
///
/// Tapping a tile selects it in the provided/scoped [VoiceAvatarStore]
/// (persisting the choice) and/or invokes [onSelected], so the default
/// selected state and shared selection semantics are unchanged. Each cell
/// reserves the same width so switching between square avatars and the narrow
/// lava lamp never shifts the grid.
class VoiceAvatarPicker extends StatelessWidget {
  const VoiceAvatarPicker({
    super.key,
    this.store,
    this.selected,
    this.onSelected,
    this.thumbnailSize = 56,
    this.spacing = 8,
    this.runSpacing = 12,
    this.animatePreviews = true,
    this.previewActivity = VoiceAvatarActivity.low,
    @visibleForTesting this.debugThumbnailBuilder,
  });

  /// Optional store override; otherwise uses [VoiceAvatarScope.maybeOf].
  final VoiceAvatarStore? store;

  /// Optional controlled selection; otherwise reads `store.selected`.
  final VoiceAvatarId? selected;

  /// Optional selection callback, invoked after the store selection.
  final ValueChanged<VoiceAvatarId>? onSelected;

  /// Thumbnail height in logical pixels.
  final double thumbnailSize;
  final double spacing;
  final double runSpacing;

  /// Whether visible tiles animate a live preview while the picker is open.
  /// Freeze/reduced-motion visibility gates still apply when true.
  final bool animatePreviews;

  /// Verified workload band used for the live previews. Defaults to the
  /// natural 1x approved timing ([VoiceAvatarActivity.low]).
  final double previewActivity;

  /// Test seam: replaces the live [VoiceAvatarView] thumbnails with a
  /// lightweight widget so picker tests do not decode the nine GIF assets.
  @visibleForTesting
  final Widget Function(VoiceAvatarSpec spec)? debugThumbnailBuilder;

  @override
  Widget build(BuildContext context) {
    final scoped = store ?? VoiceAvatarScope.maybeOf(context);
    final controlled = selected;
    if (controlled != null || scoped == null) {
      return _buildGrid(
        context,
        controlled ?? scoped?.selected ?? VoiceAvatarStore.defaultAvatar,
        scoped,
      );
    }
    return ListenableBuilder(
      listenable: scoped,
      builder: (context, _) => _buildGrid(context, scoped.selected, scoped),
    );
  }

  Widget _buildGrid(
    BuildContext context,
    VoiceAvatarId current,
    VoiceAvatarStore? store,
  ) {
    final cellWidth = math.max(thumbnailSize + 16, 92.0);
    return Wrap(
      spacing: spacing,
      runSpacing: runSpacing,
      children: <Widget>[
        for (final spec in allVoiceAvatarSpecs)
          SizedBox(
            width: cellWidth,
            child: _VoiceAvatarTile(
              spec: spec,
              selected: spec.id == current,
              thumbnailSize: thumbnailSize,
              animatePreview: animatePreviews,
              previewActivity: previewActivity,
              debugThumbnailBuilder: debugThumbnailBuilder,
              onTap: () {
                unawaited(store?.select(spec.id));
                onSelected?.call(spec.id);
              },
            ),
          ),
      ],
    );
  }
}

class _VoiceAvatarTile extends StatefulWidget {
  const _VoiceAvatarTile({
    required this.spec,
    required this.selected,
    required this.thumbnailSize,
    required this.animatePreview,
    required this.previewActivity,
    required this.onTap,
    this.debugThumbnailBuilder,
  });

  final VoiceAvatarSpec spec;
  final bool selected;
  final double thumbnailSize;
  final bool animatePreview;
  final double previewActivity;
  final VoidCallback onTap;
  final Widget Function(VoiceAvatarSpec spec)? debugThumbnailBuilder;

  @override
  State<_VoiceAvatarTile> createState() => _VoiceAvatarTileState();
}

class _VoiceAvatarTileState extends State<_VoiceAvatarTile> {
  final Key _visibilityKey = UniqueKey();
  bool _inViewport = false;

  void _onVisibilityChanged(VisibilityInfo info) {
    final visible = info.visibleFraction > 0;
    if (!mounted || visible == _inViewport) return;
    setState(() {
      _inViewport = visible;
    });
  }

  bool _previewActive(BuildContext context) {
    if (!widget.animatePreview) return false;
    if (widget.debugThumbnailBuilder != null) return false;
    // Live preview only while actually on screen and visible to the user.
    if (!_inViewport) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  @override
  void dispose() {
    VisibilityDetectorController.instance.forget(_visibilityKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spec = widget.spec;
    final selected = widget.selected;
    final previewActive = _previewActive(context);

    final Widget thumbnail =
        widget.debugThumbnailBuilder?.call(spec) ??
        VoiceAvatarView(
          avatar: spec.id,
          active: previewActive,
          activity: previewActive
              ? widget.previewActivity
              : VoiceAvatarActivity.idle,
          size: widget.thumbnailSize,
          borderRadius: BorderRadius.circular(14),
          semanticsLabel: '${spec.displayName} preview',
        );

    final Widget framed = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: selected ? 2.5 : 1,
        ),
      ),
      child: thumbnail,
    );

    final Widget thumbnailWithVisibility = widget.debugThumbnailBuilder != null
        ? framed
        : VisibilityDetector(
            key: _visibilityKey,
            onVisibilityChanged: _onVisibilityChanged,
            child: framed,
          );

    return Semantics(
      key: ValueKey<String>('voiceAvatarOption-${spec.id.name}'),
      button: true,
      selected: selected,
      label: 'Select ${spec.displayName} avatar',
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  thumbnailWithVisibility,
                  if (selected)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Lucide.Check,
                          size: 14,
                          color: theme.colorScheme.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                spec.displayName,
                style: theme.textTheme.labelSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
