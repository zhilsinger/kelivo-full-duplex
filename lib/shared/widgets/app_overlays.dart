import 'package:flutter/material.dart';

import '../../core/services/voice/voice_call_host.dart';
import '../../features/voice/widgets/voice_call_overlay.dart';
import 'snackbar.dart';
import 'tts_floating_player.dart';

class AppOverlays extends StatelessWidget {
  const AppOverlays({super.key, required this.child, this.voiceCallHost});

  final Widget child;

  /// Optional host override (tests); defaults to [VoiceCallHost.instance].
  final VoiceCallHost? voiceCallHost;

  @override
  Widget build(BuildContext context) {
    return Overlay.wrap(
      child: Stack(
        children: [
          AppSnackBarOverlay(child: child),
          const Material(
            type: MaterialType.transparency,
            child: TtsFloatingPlayer(),
          ),
          // Minimized full-duplex call bar floats above the live chat; owned
          // by the process-wide VoiceCallHost so it survives route changes and
          // home-screen / notification re-entry.
          VoiceCallOverlay(host: voiceCallHost),
        ],
      ),
    );
  }
}
