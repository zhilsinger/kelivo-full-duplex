import 'package:flutter/material.dart';

/// Palette measured from the approved full-duplex mockups.
///
/// The full-screen call is an intentionally white surface and the minimized
/// bar is an intentionally black surface, independent of the app theme; the
/// values come from the mockup pixels
/// (`Kelivo full-screen transcript and progress.png` /
/// `Kelivo minimized call bar.png`).
abstract final class VoiceCallColors {
  // Full-screen (white layout)
  static const Color background = Color(0xFFFCFCFE);
  static const Color card = Color(0xFFFFFFFF);
  static const Color cardBorder = Color(0xFFECEEF4);
  static const Color ink = Color(0xFF0B0F1A);
  static const Color inkSecondary = Color(0xFF3C4254);
  static const Color muted = Color(0xFF6B7285);
  static const Color chipBackground = Color(0xFFF2F1F5);
  static const Color divider = Color(0xFFE7E9F0);
  static const Color primary = Color(0xFF2E69F5);
  static const Color controlOutline = Color(0xFF0A5FA8);
  static const Color controlSelectedBackground = Color(0xFFE7F0FE);
  static const Color progressCellOn = Color(0xFF2868F2);
  static const Color progressCellOff = Color(0xFFC9D0E1);
  static const Color timelineListening = Color(0xFF2E69F5);
  static const Color timelineThinking = Color(0xFF8EBFFD);
  static const Color timelineSpeaking = Color(0xFFC5DEFD);
  static const Color end = Color(0xFFC0044B);
  static const Color onEnd = Color(0xFFFFFFFF);
  static const Color error = Color(0xFFB3261E);
  static const Color shadow = Color(0x14000000);

  // Minimized call bar (black compact layout)
  static const Color barBackground = Color(0xFF101010);
  static const Color barPill = Color(0xFF323334);
  static const Color barPillControl = Color(0xFF3A3B3C);
  static const Color barButton = Color(0xFF2A2B2C);
  static const Color barButtonPressed = Color(0xFF3A3B3C);
  static const Color barDivider = Color(0xFF343536);
  static const Color barText = Color(0xFFFFFFFF);
  static const Color barSecondaryText = Color(0xFFE3E3E3);
  static const Color barEnd = Color(0xFFDF3D35);
  static const Color barCellOn = Color(0xFF01A7FD);
  static const Color barCellOff = Color(0xFF2C4E7A);
  static const Color barShadow = Color(0x40000000);
}
