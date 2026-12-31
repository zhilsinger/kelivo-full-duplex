import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/asr_provider.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/providers/tts_provider.dart';
import '../../../core/services/voice/voice_call_host.dart';
import '../../../core/services/voice/voice_session_controller.dart';
import '../../../core/services/voice/voice_visual_signal.dart';
import '../avatars/voice_avatar_ref.dart';
import '../models/voice_call_view_state.dart';
import '../theme/voice_call_colors.dart';
import '../widgets/voice_call_body.dart';

/// Mobile full-duplex voice conversation surface.
///
/// Renders the approved white layout from [VoiceCallBody]. The call itself is
/// owned by [VoiceCallHost] so minimizing can pop this route back to the live
/// chat (the compact black call bar floats there via `AppOverlays`) without
/// ending the session. Lifecycle, notification, activity, and timing state are
/// owned by [VoiceSessionController]; playback controls are the reused
/// `TtsFloatingPlayer.embedded`.
class FullDuplexVoicePage extends StatefulWidget {
  const FullDuplexVoicePage({
    super.key,
    required this.sendText,
    required this.cancelReply,
    required this.readReplyText,
    required this.isReplyActive,
    this.readReplyActivity,
    this.host,
  });

  /// Re-attaches to the call already running in [host] (used by the minimized
  /// bar's expand control). Never starts a new session.
  const FullDuplexVoicePage.resume({super.key, this.host})
    : sendText = null,
      cancelReply = null,
      readReplyText = null,
      isReplyActive = null,
      readReplyActivity = null;

  final Future<bool> Function(String text)? sendText;
  final Future<void> Function()? cancelReply;
  final String Function()? readReplyText;
  final bool Function()? isReplyActive;

  /// Optional verified probe of the streaming reply (reasoning active/elapsed
  /// and observed tool-call parts) used for deterministic thinking depth.
  final VoiceReplyActivity Function()? readReplyActivity;

  /// Optional host override (tests); defaults to [VoiceCallHost.instance].
  final VoiceCallHost? host;

  @override
  State<FullDuplexVoicePage> createState() => _FullDuplexVoicePageState();
}

class _FullDuplexVoicePageState extends State<FullDuplexVoicePage> {
  VoiceCallHost? _host;
  bool _initialized = false;
  bool _hadSession = false;
  bool _popping = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final host = widget.host ?? VoiceCallHost.instance;
    _host = host;
    host.addListener(_onHostChanged);
    if (host.hasSession) {
      // Resuming the existing session; never start a second engine.
      _hadSession = true;
      host.expand();
      return;
    }
    final sendText = widget.sendText;
    final cancelReply = widget.cancelReply;
    final readReplyText = widget.readReplyText;
    final isReplyActive = widget.isReplyActive;
    final readReplyActivity = widget.readReplyActivity;
    if (sendText == null ||
        cancelReply == null ||
        readReplyText == null ||
        isReplyActive == null) {
      return;
    }
    final request = VoiceCallStartRequest(
      asr: context.read<AsrProvider>(),
      tts: context.read<TtsProvider>(),
      settings: context.read<SettingsProvider>(),
      sendText: sendText,
      cancelReply: cancelReply,
      readReplyText: readReplyText,
      isReplyActive: isReplyActive,
      readReplyActivity: readReplyActivity,
    );
    // Start after the frame: the host notifies listeners synchronously when
    // the session is created, and didChangeDependencies runs during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(host.start(request));
    });
  }

  void _onHostChanged() {
    final host = _host;
    if (host != null) {
      if (host.hasSession) {
        _hadSession = true;
      } else if (_hadSession && !_popping) {
        // The session ended outside this page (voice command, notification
        // hang-up, or another surface): close the full-screen call route.
        _popping = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _closeRoute();
        });
      }
    }
    if (mounted) setState(() {});
  }

  void _closeRoute() {
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    if (route != null) {
      navigator.popUntil((candidate) => candidate == route);
    }
    if (route == null || route.isCurrent) {
      navigator.maybePop();
    }
  }

  @override
  void dispose() {
    final host = _host;
    host?.removeListener(_onHostChanged);
    // Leaving the full-screen call (system back / pop) ends the session, as
    // before. Minimize sets host.isMinimized before popping, and End clears the
    // session first, so neither is ended here.
    if (host != null && host.hasSession && !host.isMinimized) {
      unawaited(host.end());
    }
    super.dispose();
  }

  void _endCall(VoiceCallHost host) {
    _popping = true;
    unawaited(host.end());
    Navigator.of(context).maybePop();
  }

  Future<void> _retry(VoiceCallHost host) async {
    final sendText = widget.sendText;
    final cancelReply = widget.cancelReply;
    final readReplyText = widget.readReplyText;
    final isReplyActive = widget.isReplyActive;
    final readReplyActivity = widget.readReplyActivity;
    final navigator = Navigator.of(context);
    _popping = true;
    await host.end();
    if (!mounted) return;
    if (sendText == null ||
        cancelReply == null ||
        readReplyText == null ||
        isReplyActive == null) {
      navigator.maybePop();
      return;
    }
    await navigator.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => FullDuplexVoicePage(
          sendText: sendText,
          cancelReply: cancelReply,
          readReplyText: readReplyText,
          isReplyActive: isReplyActive,
          readReplyActivity: readReplyActivity,
          host: host,
        ),
      ),
    );
  }

  VoiceCallActions _actions(
    VoiceCallHost host,
    VoiceSessionController controller,
  ) {
    return VoiceCallActions(
      onMinimize: () {
        host.minimize();
        Navigator.of(context).maybePop();
      },
      onEnd: () => _endCall(host),
      onPause: () => unawaited(controller.togglePause()),
      onMute: () => unawaited(controller.toggleMute()),
      onSpeaker: () => unawaited(controller.toggleSpeaker()),
      onStopSpeaking: controller.stopSpeaking,
      onRetry: () => unawaited(_retry(host)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final host = _host;
    final settings = context.watch<SettingsProvider>();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: VoiceCallColors.background,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: VoiceCallColors.background,
        body: host == null
            ? const Center(
                child: CircularProgressIndicator(
                  color: VoiceCallColors.primary,
                ),
              )
            : ListenableBuilder(
                listenable: host,
                builder: (context, _) {
                  final controller = host.controller;
                  if (controller == null) {
                    return const Center(
                      child: CircularProgressIndicator(
                        color: VoiceCallColors.primary,
                      ),
                    );
                  }
                  return ListenableBuilder(
                    listenable: controller,
                    builder: (context, _) {
                      final state = VoiceCallViewState.fromController(
                        controller,
                      );
                      return VoiceCallBody(
                        key: const ValueKey('voiceCallBody'),
                        state: state,
                        actions: _actions(host, controller),
                        avatar: VoiceAvatarId.fromStorage(
                          settings.voiceAvatarId,
                        ),
                        progressMode: settings.voiceProgressMode,
                        progressDelaySeconds:
                            settings.voiceProgressDelaySeconds,
                        visualSignal: controller.visualSignal,
                      );
                    },
                  );
                },
              ),
      ),
    );
  }
}
