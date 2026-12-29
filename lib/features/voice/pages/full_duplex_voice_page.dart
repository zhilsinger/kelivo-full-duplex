import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/asr_provider.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/providers/tts_provider.dart';
import '../../../core/services/voice/full_duplex_audio_bridge.dart';
import '../../../core/services/voice/full_duplex_voice_engine.dart';

/// Mobile full-duplex voice conversation surface.
///
/// Uses the current ASR/TTS provider selections and the existing chat
/// send/cancel pipeline; it does not own or change any provider settings.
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
  PluginFullDuplexAudioBridge? _bridge;
  FullDuplexVoiceEngine? _engine;
  bool _initialized = false;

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
    );
    _engine = engine;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(engine.start());
    });
  }

  @override
  void dispose() {
    final engine = _engine;
    final bridge = _bridge;
    _engine = null;
    _bridge = null;
    if (engine != null) unawaited(engine.stop().whenComplete(engine.dispose));
    if (bridge != null) unawaited(bridge.dispose());
    super.dispose();
  }

  String _stateLabel(FullDuplexVoiceState state) => switch (state) {
    FullDuplexVoiceState.idle => 'Idle',
    FullDuplexVoiceState.starting => 'Starting…',
    FullDuplexVoiceState.listening => 'Listening',
    FullDuplexVoiceState.transcribing => 'Transcribing…',
    FullDuplexVoiceState.thinking => 'Thinking…',
    FullDuplexVoiceState.speaking => 'Speaking',
    FullDuplexVoiceState.error => 'Unavailable',
  };

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Full-duplex voice'),
        leading: IconButton(
          icon: const Icon(Lucide.X),
          tooltip: 'End conversation',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: SafeArea(
        child: engine == null
            ? const Center(child: CircularProgressIndicator())
            : ListenableBuilder(
                listenable: engine,
                builder: (context, _) {
                  final status = engine.aecStatus;
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(switch (engine.state) {
                              FullDuplexVoiceState.listening => Lucide.Mic,
                              FullDuplexVoiceState.speaking => Lucide.Volume2,
                              FullDuplexVoiceState.thinking => Lucide.Sparkles,
                              FullDuplexVoiceState.error =>
                                Lucide.TriangleAlert,
                              _ => Lucide.AudioLines,
                            }, color: theme.colorScheme.primary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _stateLabel(engine.state),
                                style: theme.textTheme.titleLarge,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          status == null
                              ? 'Cancelling echo with the device audio session'
                              : status.supported
                              ? (status.enabled
                                    ? 'Echo cancellation active (${status.type ?? 'native'})'
                                    : 'Echo cancellation unavailable; expect echo')
                              : 'Device has no echo canceller; expect echo',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 24),
                        Expanded(
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 132,
                                  height: 132,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Container(
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: theme.colorScheme.primary
                                              .withValues(
                                                alpha:
                                                    (0.08 +
                                                            0.24 *
                                                                engine
                                                                    .inputLevel)
                                                        .clamp(0.08, 0.32),
                                              ),
                                        ),
                                      ),
                                      Icon(
                                        engine.state ==
                                                FullDuplexVoiceState.speaking
                                            ? Lucide.Volume2
                                            : Lucide.Mic,
                                        size: 52,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 20),
                                LinearProgressIndicator(
                                  value: engine.inputLevel.clamp(0.0, 1.0),
                                  minHeight: 4,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                                const SizedBox(height: 24),
                                Text(
                                  engine.error ??
                                      (engine.partialTranscript.isEmpty
                                          ? 'Speak naturally. Pause to send; '
                                                'talk over the reply to interrupt.'
                                          : engine.partialTranscript),
                                  textAlign: TextAlign.center,
                                  style: engine.error != null
                                      ? theme.textTheme.bodyMedium?.copyWith(
                                          color: theme.colorScheme.error,
                                        )
                                      : theme.textTheme.bodyLarge,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (engine.state == FullDuplexVoiceState.error)
                          FilledButton.icon(
                            icon: const Icon(Lucide.RotateCcw, size: 18),
                            label: const Text('Try again'),
                            onPressed: () {
                              // A stopped engine is single-use; rebuild it.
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
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          icon: Icon(Lucide.CircleStop, size: 18),
                          label: const Text('End'),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
