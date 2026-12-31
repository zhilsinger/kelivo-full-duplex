import 'package:flutter/material.dart';

import '../theme/voice_call_colors.dart';

/// White rounded section card used by the approved full-screen call layout.
class VoiceCallCard extends StatelessWidget {
  const VoiceCallCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: VoiceCallColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: VoiceCallColors.cardBorder, width: 1),
        boxShadow: const [
          BoxShadow(
            color: VoiceCallColors.shadow,
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      padding: padding,
      child: child,
    );
  }
}
