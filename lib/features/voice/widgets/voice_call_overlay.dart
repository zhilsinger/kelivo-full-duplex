import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/settings_provider.dart';
import '../../../core/services/voice/voice_call_host.dart';
import '../../../core/services/voice/voice_progress_settings.dart';
import '../../../shared/widgets/snackbar.dart' show rootNavigatorKey;
import '../pages/full_duplex_voice_page.dart';
import '../avatars/voice_avatar_ref.dart';
import '../models/voice_call_view_state.dart';
import 'voice_minimized_bar_position.dart';
import 'voice_minimized_call_bar.dart';

/// Hosts the minimized black call bar above the live chat.
///
/// Mounted by `AppOverlays` above the navigator so the bar is owned by the
/// process-wide [VoiceCallHost], not by a route: it survives route changes and
/// is the same bar shown when the user re-enters the app from the Android home
/// screen or the ongoing-call notification while the call is minimized.
///
/// While a minimized live call is active the overlay also owns system back:
/// `didPopRoute` backgrounds the Android task instead of letting back finish
/// the activity (which previously ended the call), and it advertises
/// [NavigationNotification.canHandlePop] so Android predictive back routes the
/// gesture to Flutter instead of handling it natively.
class VoiceCallOverlay extends StatefulWidget {
  const VoiceCallOverlay({super.key, this.host});

  final VoiceCallHost? host;

  @override
  State<VoiceCallOverlay> createState() => _VoiceCallOverlayState();
}

class _VoiceCallOverlayState extends State<VoiceCallOverlay>
    with WidgetsBindingObserver {
  final VoiceMinimizedBarPositionController _barPosition =
      VoiceMinimizedBarPositionController();
  VoiceCallHost? _host;
  Object? _activeController;
  bool _minimized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attach(widget.host ?? VoiceCallHost.instance);
  }

  @override
  void didUpdateWidget(covariant VoiceCallOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.host ?? VoiceCallHost.instance;
    if (!identical(next, _host)) {
      _detach();
      _attach(next);
    }
  }

  void _attach(VoiceCallHost host) {
    _host = host;
    _minimized = host.isMinimized;
    _activeController = host.controller;
    _barPosition.reset();
    host.addListener(_onHostChanged);
  }

  void _detach() {
    _host?.removeListener(_onHostChanged);
    _host = null;
  }

  /// Resets the bar to its standard position when the active call session
  /// ends or a new one starts; expanding/minimizing the same session keeps
  /// the user's placement.
  void _syncSessionPosition(VoiceCallHost host) {
    final controller = host.controller;
    if (controller == null) {
      _activeController = null;
      _barPosition.reset();
      return;
    }
    if (!identical(controller, _activeController)) {
      _activeController = controller;
      _barPosition.reset();
    }
  }

  void _onHostChanged() {
    final host = _host;
    if (host == null) return;
    _syncSessionPosition(host);
    final minimized = host.isMinimized;
    if (minimized == _minimized) return;
    _minimized = minimized;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final canHandlePop = minimized
          ? true
          : (rootNavigatorKey.currentState?.canPop() ?? false);
      NavigationNotification(canHandlePop: canHandlePop).dispatch(context);
    });
  }

  @override
  Future<bool> didPopRoute() async {
    final host = _host;
    if (host == null) return false;
    if (!host.hasSession || !host.isMinimized) return false;
    return host.handleMinimizedBack();
  }

  @override
  void dispose() {
    _detach();
    _barPosition.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host ?? VoiceCallHost.instance;
    final settings = Provider.of<SettingsProvider?>(context);
    return ListenableBuilder(
      listenable: host,
      builder: (context, _) {
        final controller = host.controller;
        if (controller == null || !host.isMinimized) {
          return const SizedBox.shrink();
        }
        return ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final state = VoiceCallViewState.fromController(controller);
            return VoiceMinimizedBarPositioner(
              controller: _barPosition,
              child: VoiceMinimizedCallBar(
                state: state,
                avatar: VoiceAvatarId.fromStorage(
                  settings?.voiceAvatarId ??
                      VoiceProgressSettings.defaultAvatarId,
                ),
                progressMode:
                    settings?.voiceProgressMode ??
                    VoiceProgressSettings.defaultMode,
                progressDelaySeconds:
                    settings?.voiceProgressDelaySeconds ??
                    VoiceProgressSettings.defaultDelaySeconds,
                visualSignal: controller.visualSignal,
                onResetPosition: _barPosition.reset,
                actions: VoiceCallBarActions(
                  onMute: () => unawaited(controller.toggleMute()),
                  onSpeaker: () => unawaited(controller.toggleSpeaker()),
                  onExpand: () => _expandCall(context, host),
                  onEnd: () => unawaited(host.end()),
                  onStopSpeaking: controller.stopSpeaking,
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _expandCall(BuildContext context, VoiceCallHost host) {
    final navigator = rootNavigatorKey.currentState;
    host.expand();
    navigator?.push(
      MaterialPageRoute<void>(
        builder: (_) => FullDuplexVoicePage.resume(host: host),
      ),
    );
  }
}
