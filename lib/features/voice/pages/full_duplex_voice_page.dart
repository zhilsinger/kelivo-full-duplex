import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/asr_provider.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/providers/tts_provider.dart';
import '../../../core/services/voice/adaptive_turn_taking.dart';
import '../../../core/services/voice/full_duplex_audio_bridge.dart';
import '../../../core/services/voice/full_duplex_voice_engine.dart';
import '../../../core/services/voice/phonon_tts_host.dart';
import '../../../core/services/voice/streaming_tts_adapter.dart';
import '../../../core/services/voice/voice_foreground_service.dart';
import '../../../core/services/voice/voice_session_controller.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../shared/widgets/tts_floating_player.dart';

/// Mobile full-duplex voice conversation surface.
///
/// Uses the current ASR/TTS provider selections and the existing chat
/// send/cancel pipeline; it does not own or change any provider settings.
/// Lifecycle, notification, activity, and timing state are owned by
/// [VoiceSessionController].
class FullDuplexVoicePage extends StatefulWidget {
  const FullDuplexVoicePage({
    super.key,
    required this.sendText,
    required this.cancelReply,
    required this.readReplyText,
    required this.isReplyActive,
  });

  final Future<bool> Function(String text) sendText;
  final Future<void> Function() cancelReply;
  final String Function() readReplyText;
  final bool Function() isReplyActive;

  @override
  State<FullDuplexVoicePage> createState() => _FullDuplexVoicePageState();
}

class _FullDuplexVoicePageState extends State<FullDuplexVoicePage> {
  static const Duration _controlsAutoDismiss = Duration(seconds: 6);

  PluginFullDuplexAudioBridge? _bridge;
  FullDuplexVoiceEngine? _engine;
  VoiceSessionController? _controller;
  AdaptiveTurnTakingModel? _adaptiveModel;
  bool _initialized = false;
  bool _minimized = false;
  bool _controlsExpanded = false;
  Timer? _controlsTimer;

  /// Compile-time feature flag for the adaptive DuplexTurn-Nano v2.1 CPU ONNX
  /// turn-taking model. Off by default (deterministic fallback only).
  static const bool _adaptiveTurnFlag = bool.fromEnvironment(
    'KELIVO_ADAPTIVE_TURN_TAKING',
    defaultValue: false,
  );

  @override
  void initState() {
    super.initState();
    // The call screen hosts the embedded TtsFloatingPlayer in its minimized
    // bar and phone-level overlay; hide the global overlay copy so the two do
    // not stack.
    TtsFloatingPlayer.suppressed.value = true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final asr = context.read<AsrProvider>();
    final tts = context.read<TtsProvider>();
    final settings = context.read<SettingsProvider>();
    final bridge = PluginFullDuplexAudioBridge();
    _bridge = bridge;
    final adaptiveModel = _adaptiveTurnFlag
        ? createPlatformAdaptiveTurnTakingModel()
        : null;
    _adaptiveModel = adaptiveModel;
    // On Android, Phonon CPU (bundled libptts_ffi.so + Apache-2.0
    // phonon-31m-en) streams mono PCM16 chunks that the engine enqueues into
    // the native AEC playback session. Where the library/model is missing or
    // fails to load, the adapter degrades to the existing provider TTS path.
    final phononHost =
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        ? MethodChannelPhononTtsHost()
        : null;
    final adapter = resolveStreamingTtsAdapter(
      speak: (text) => tts.speak(
        text,
        flush: true,
        waitForCompletion: true,
        plainText: true,
      ),
      stop: tts.stop,
      phononHost: phononHost,
      // The native audio session runs at the selected ASR provider's rate;
      // Phonon's 24 kHz output is resampled to that rate by the host.
      sampleRateResolver: () => bridge.sampleRate,
    );
    if (adapter is PhononStreamingTtsAdapter) {
      // Warm the model while the call starts listening, so the first reply
      // does not pay the full load cost.
      unawaited(adapter.prepare());
    }
    final engine = FullDuplexVoiceEngine(
      bridge: bridge,
      asr: asr,
      selectedAsr: () => settings.selectedAsrService,
      ttsAvailable: () => tts.isAvailable,
      speak: (text) => tts.speak(
        text,
        flush: true,
        waitForCompletion: true,
        plainText: true,
      ),
      stopSpeech: tts.stop,
      sendUtterance: widget.sendText,
      cancelReply: widget.cancelReply,
      readReplyText: widget.readReplyText,
      isReplyActive: widget.isReplyActive,
      ttsAdapter: adapter,
      adaptiveTurnModel: adaptiveModel,
      config: FullDuplexVoiceConfig(adaptiveTurnTaking: _adaptiveTurnFlag),
    );
    _engine = engine;
    final controller = VoiceSessionController(
      engine: engine,
      bridge: bridge,
      foregroundService: MethodChannelVoiceForegroundService(),
    );
    _controller = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(controller.start());
    });
  }

  @override
  void dispose() {
    _controlsTimer?.cancel();
    TtsFloatingPlayer.suppressed.value = false;
    final controller = _controller;
    final engine = _engine;
    final bridge = _bridge;
    final adaptiveModel = _adaptiveModel;
    _controller = null;
    _engine = null;
    _bridge = null;
    _adaptiveModel = null;
    if (adaptiveModel != null) unawaited(adaptiveModel.dispose());
    if (controller != null) {
      unawaited(
        controller.stop().whenComplete(() {
          controller.dispose();
          engine?.dispose();
          bridge?.dispose();
        }),
      );
    } else {
      if (engine != null) unawaited(engine.stop().whenComplete(engine.dispose));
      if (bridge != null) unawaited(bridge.dispose());
    }
    super.dispose();
  }

  void _toggleControls() {
    _controlsTimer?.cancel();
    setState(() => _controlsExpanded = !_controlsExpanded);
    if (_controlsExpanded) {
      _controlsTimer = Timer(_controlsAutoDismiss, () {
        if (mounted) setState(() => _controlsExpanded = false);
      });
    }
  }

  void _keepControlsOpen() {
    if (!_controlsExpanded) return;
    _controlsTimer?.cancel();
    _controlsTimer = Timer(_controlsAutoDismiss, () {
      if (mounted) setState(() => _controlsExpanded = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Full-duplex voice'),
        leading: IconButton(
          icon: const Icon(Lucide.X),
          tooltip: 'End conversation',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          if (controller != null)
            IconButton(
              icon: Icon(_minimized ? Lucide.Maximize : Lucide.AudioLines),
              tooltip: _minimized ? 'Return to call' : 'Minimize to bar',
              onPressed: () => setState(() => _minimized = !_minimized),
            ),
        ],
      ),
      bottomNavigationBar: controller != null && _minimized
          ? _MinimizedCallBar(
              controller: controller,
              onExpand: () => setState(() => _minimized = false),
              onEnd: () => Navigator.of(context).maybePop(),
            )
          : null,
      body: SafeArea(
        child: controller == null
            ? const Center(child: CircularProgressIndicator())
            : ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  if (_minimized) {
                    return _MinimizedPlaceholder(
                      controller: controller,
                      onExpand: () => setState(() => _minimized = false),
                    );
                  }
                  return _buildFullCall(context, controller, theme);
                },
              ),
      ),
    );
  }

  Widget _buildFullCall(
    BuildContext context,
    VoiceSessionController controller,
    ThemeData theme,
  ) {
    final status = _engine?.aecStatus;
    final timing = controller.timing;
    final activities = controller.activities.reversed.take(6).toList();
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _CharacterHeader(controller: controller),
                const SizedBox(height: 12),
                Text(
                  status == null
                      ? 'Cancelling echo with the device audio session'
                      : status.supported
                      ? (status.enabled
                            ? 'Echo cancellation active (${status.type ?? 'native'})'
                            : 'Echo cancellation unavailable; expect echo')
                      : 'Device has no echo canceller; expect echo',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                _TranscriptCard(controller: controller),
                const SizedBox(height: 12),
                _TimingCard(controller: controller, timing: timing),
                const SizedBox(height: 12),
                _ActivityPanel(activities: activities),
                if (controller.state == VoiceCallState.error) ...[
                  const SizedBox(height: 12),
                  Text(
                    controller.error ??
                        _engine?.error ??
                        'Voice session stopped unexpectedly.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    icon: const Icon(Lucide.RotateCcw, size: 18),
                    label: const Text('Try again'),
                    onPressed: () {
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (_) => FullDuplexVoicePage(
                            sendText: widget.sendText,
                            cancelReply: widget.cancelReply,
                            readReplyText: widget.readReplyText,
                            isReplyActive: widget.isReplyActive,
                          ),
                        ),
                      );
                    },
                  ),
                ],
                if (_controlsExpanded) ...[
                  const SizedBox(height: 12),
                  _ExpandedControls(
                    controller: controller,
                    onMinimize: () => setState(() {
                      _controlsExpanded = false;
                      _minimized = true;
                    }),
                    onInteract: _keepControlsOpen,
                  ),
                ],
              ],
            ),
          ),
        ),
        _CallPlaybackOverlay(autoHide: true, controller: controller),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(
                    _controlsExpanded ? Lucide.X : Lucide.Settings,
                    size: 18,
                  ),
                  label: Text(_controlsExpanded ? 'Hide controls' : 'Controls'),
                  onPressed: _toggleControls,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.colorScheme.error,
                    foregroundColor: theme.colorScheme.onError,
                  ),
                  icon: const Icon(Lucide.CircleStop, size: 18),
                  label: const Text('End'),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _fmtDuration(Duration duration) {
  final total = duration.isNegative ? 0 : duration.inSeconds;
  final minutes = (total ~/ 60).toString().padLeft(2, '0');
  final seconds = (total % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

String _fmtSeconds(Duration duration) {
  final ms = duration.inMilliseconds;
  if (ms <= 0) return '0s';
  if (ms < 1000) return '${ms}ms';
  return '${(ms / 1000).toStringAsFixed(1)}s';
}

IconData _stateIcon(VoiceCallState state) => switch (state) {
  VoiceCallState.listening => Lucide.Mic,
  VoiceCallState.speaking => Lucide.Volume2,
  VoiceCallState.thinking => Lucide.Sparkles,
  VoiceCallState.transcribing => Lucide.AudioLines,
  VoiceCallState.paused => Lucide.Pause,
  VoiceCallState.error => Lucide.TriangleAlert,
  VoiceCallState.starting => Lucide.Loader,
  VoiceCallState.idle => Lucide.Bot,
};

class _CharacterHeader extends StatelessWidget {
  const _CharacterHeader({required this.controller});

  final VoiceSessionController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = controller.state;
    return Column(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          width: 120,
          height: 120,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: theme.colorScheme.primary.withValues(
              alpha: state == VoiceCallState.speaking
                  ? 0.22
                  : state == VoiceCallState.listening
                  ? 0.14
                  : 0.08,
            ),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.55),
              width: 2,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _stateIcon(state),
                size: 40,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 6),
              Text(
                controller.isPaused ? 'Paused' : _characterName(state),
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          VoiceSessionController.stateLabel(state),
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text(
          'Elapsed ${_fmtDuration(controller.elapsed)}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            _StatusChip(
              icon: Lucide.Mic,
              label: controller.isMuted ? 'Mic muted' : 'Mic on',
            ),
            _StatusChip(
              icon: Lucide.Volume2,
              label: controller.isSpeakerMuted ? 'Speaker off' : 'Speaker on',
            ),
            if (controller.isPaused)
              const _StatusChip(icon: Lucide.Pause, label: 'Paused'),
            if (controller.adaptiveTurnStatusLabel != 'off')
              _StatusChip(
                icon: Lucide.Sparkles,
                label: 'Turn model: ${controller.adaptiveTurnStatusLabel}',
              ),
          ],
        ),
      ],
    );
  }

  static String _characterName(VoiceCallState state) => switch (state) {
    VoiceCallState.listening => 'Ear',
    VoiceCallState.transcribing => 'Ear',
    VoiceCallState.thinking => 'Mind',
    VoiceCallState.speaking => 'Voice',
    VoiceCallState.paused => 'Paused',
    VoiceCallState.error => 'Alert',
    VoiceCallState.starting => 'Wake',
    VoiceCallState.idle => 'Rest',
  };
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: theme.colorScheme.surfaceContainerHighest,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _TranscriptCard extends StatelessWidget {
  const _TranscriptCard({required this.controller});

  final VoiceSessionController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final partial = controller.partialTranscript.trim();
    final finalText = controller.finalTranscript.trim();
    final hasPartial = partial.isNotEmpty;
    final text = hasPartial
        ? partial
        : (finalText.isNotEmpty
              ? finalText
              : 'Speak naturally. Pause to send; talk over the reply to interrupt.');
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hasPartial ? 'You (partial)' : 'Latest utterance',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              style: hasPartial
                  ? theme.textTheme.bodyLarge
                  : theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimingCard extends StatelessWidget {
  const _TimingCard({required this.controller, required this.timing});

  final VoiceSessionController controller;
  final VoiceTimingSnapshot? timing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = timing;
    final range = snapshot?.remainingRange;
    final remainingText = range == null
        ? 'Estimating (needs ${controller.minTurnSamplesForEstimate} measured turns)'
        : '~${_fmtSeconds(range.min)}–${_fmtSeconds(range.max)}';
    final measured = snapshot?.measured ?? const <String, Duration>{};
    String? measuredFor(List<String> keys) {
      var total = Duration.zero;
      for (final key in keys) {
        total += measured[key] ?? Duration.zero;
      }
      return total > Duration.zero ? _fmtSeconds(total) : null;
    }

    final thinking = measuredFor(const ['thinking']);
    final speaking = measuredFor(const ['speaking']);
    final listening = measuredFor(const ['listening']);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Lucide.Activity,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text('Timing', style: theme.textTheme.labelLarge),
                const Spacer(),
                Text(
                  'Elapsed ${_fmtDuration(controller.elapsed)}',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Estimated remaining: $remainingText',
              style: theme.textTheme.bodySmall,
            ),
            if (thinking != null || speaking != null || listening != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (listening != null)
                    _StatusChip(
                      icon: Lucide.Mic,
                      label: 'Listening $listening',
                    ),
                  if (thinking != null)
                    _StatusChip(
                      icon: Lucide.Sparkles,
                      label: 'Thinking $thinking',
                    ),
                  if (speaking != null)
                    _StatusChip(
                      icon: Lucide.Volume2,
                      label: 'Speaking $speaking',
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ActivityPanel extends StatelessWidget {
  const _ActivityPanel({required this.activities});

  final List<VoiceActivityEvent> activities;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Lucide.Activity,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text('Activity', style: theme.textTheme.labelLarge),
                const Spacer(),
                Text(
                  'Observable events only',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (activities.isEmpty)
              Text('No activity yet.', style: theme.textTheme.bodySmall)
            else
              for (final event in activities)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          event.label,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        '${event.at.hour.toString().padLeft(2, '0')}:'
                        '${event.at.minute.toString().padLeft(2, '0')}:'
                        '${event.at.second.toString().padLeft(2, '0')}',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _ExpandedControls extends StatelessWidget {
  const _ExpandedControls({
    required this.controller,
    required this.onMinimize,
    required this.onInteract,
  });

  final VoiceSessionController controller;
  final VoidCallback onMinimize;
  final VoidCallback onInteract;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Call controls',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const Spacer(),
                Text(
                  'Auto-hides in 6s',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ControlButton(
                  icon: controller.isPaused ? Lucide.Play : Lucide.Pause,
                  label: controller.isPaused ? 'Resume' : 'Pause',
                  selected: controller.isPaused,
                  onPressed: () async {
                    await controller.togglePause();
                    onInteract();
                  },
                ),
                _ControlButton(
                  icon: Lucide.Mic,
                  label: controller.isMuted ? 'Unmute' : 'Mute',
                  selected: controller.isMuted,
                  onPressed: () async {
                    await controller.toggleMute();
                    onInteract();
                  },
                ),
                _ControlButton(
                  icon: Lucide.Volume2,
                  label: controller.isSpeakerMuted
                      ? 'Speaker on'
                      : 'Speaker off',
                  selected: controller.isSpeakerMuted,
                  onPressed: () async {
                    await controller.toggleSpeaker();
                    onInteract();
                  },
                ),
                _ControlButton(
                  icon: Lucide.AudioLines,
                  label: 'Minimize',
                  onPressed: onMinimize,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => onInteract(),
              child: _CallPlaybackOverlay(
                autoHide: false,
                showLabel: false,
                controller: controller,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final button = OutlinedButton.icon(
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        backgroundColor: selected ? theme.colorScheme.primaryContainer : null,
      ),
      onPressed: onPressed,
    );
    return button;
  }
}

class _MinimizedCallBar extends StatelessWidget {
  const _MinimizedCallBar({
    required this.controller,
    required this.onExpand,
    required this.onEnd,
  });

  final VoiceSessionController controller;
  final VoidCallback onExpand;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: theme.colorScheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: onExpand,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.primary.withValues(
                          alpha: 0.16,
                        ),
                      ),
                      child: Icon(
                        _stateIcon(controller.state),
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      onTap: onExpand,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            VoiceSessionController.stateLabel(controller.state),
                            style: theme.textTheme.labelLarge,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            _fmtDuration(controller.elapsed),
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: controller.isMuted ? 'Unmute' : 'Mute',
                    icon: Icon(
                      Lucide.Mic,
                      color: controller.isMuted
                          ? theme.colorScheme.error
                          : null,
                    ),
                    onPressed: controller.toggleMute,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: controller.isSpeakerMuted
                        ? 'Speaker on'
                        : 'Speaker off',
                    icon: Icon(
                      Lucide.Volume2,
                      color: controller.isSpeakerMuted
                          ? theme.colorScheme.error
                          : null,
                    ),
                    onPressed: controller.toggleSpeaker,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Return to call',
                    icon: const Icon(Lucide.Maximize),
                    onPressed: onExpand,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Hang up',
                    icon: Icon(
                      Lucide.CircleStop,
                      color: theme.colorScheme.error,
                    ),
                    onPressed: onEnd,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _CallPlaybackOverlay(
                autoHide: false,
                showLabel: false,
                controller: controller,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Phone-level call playback overlay.
///
/// Reuses [TtsFloatingPlayer.embedded] (the same widget, controls, and
/// [TtsProvider] handlers as the global floating player) instead of
/// recreating playback controls for the call UI. [autoHide] keeps the
/// full-screen overlay out of the way until the provider reports playback;
/// the minimized sticky bar and the auto-dismissing controls sheet keep it
/// visible for pause / rewind / replay / speed / forward / stop.
///
/// Coordination with Phonon bridge playback:
/// - Provider fallback (or any regular provider TTS playback): the
///   [TtsProvider] handlers drive playback state, pause/seek/speed/replay and
///   the overlay is shown by [autoHide] when `playbackState` is visible.
/// - Phonon streaming: PCM goes through `enqueuePlayback` instead of
///   [TtsProvider], so `playbackState` stays idle (the autoHide overlay stays
///   hidden; the minimized bar/controls sheet still expose the controls).
///   Stop always calls both `TtsProvider.stop` and
///   [VoiceSessionController.stopSpeaking], which invalidates the speech
///   epoch, cancels Phonon synthesis, clears the native AudioTrack buffer and
///   resumes listening without ending the call. Pause/seek/speed/replay stay
///   provider-backed; the streamed bridge has no seek/pause API, so barge-in
///   and End remain the native-bridge interruption controls.
class _CallPlaybackOverlay extends StatelessWidget {
  const _CallPlaybackOverlay({
    required this.autoHide,
    required this.controller,
    this.showLabel = true,
  });

  final bool autoHide;
  final VoiceSessionController controller;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLabel) ...[
            Text(
              'Reply audio',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
          ],
          Center(
            child: TtsFloatingPlayer.embedded(
              autoHide: autoHide,
              collapsible: false,
              showReplay: true,
              // Also clear Phonon PCM queued in the native AEC bridge; no-op
              // when only the TtsProvider path is active.
              onStop: controller.stopSpeaking,
            ),
          ),
        ],
      ),
    );
  }
}

class _MinimizedPlaceholder extends StatelessWidget {
  const _MinimizedPlaceholder({
    required this.controller,
    required this.onExpand,
  });

  final VoiceSessionController controller;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _stateIcon(controller.state),
              size: 48,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              'Call minimized to the sticky bar',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              '${VoiceSessionController.stateLabel(controller.state)} · '
              '${_fmtDuration(controller.elapsed)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Lucide.Maximize, size: 18),
              label: const Text('Return to call'),
              onPressed: onExpand,
            ),
          ],
        ),
      ),
    );
  }
}
