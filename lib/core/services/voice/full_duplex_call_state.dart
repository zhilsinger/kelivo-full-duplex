import 'package:flutter/foundation.dart';

/// Whether a full-duplex call currently owns the microphone and the native
/// `VOICE_COMMUNICATION` acoustic echo cancellation session.
///
/// This is a small process-wide signal so audio surfaces outside the voice
/// feature (chat voice input, recorded-clip playback, message read-aloud) can
/// avoid recording over the call or playing media outside the AEC route while
/// the call is live, without importing the call host or controller.
final ValueNotifier<bool> fullDuplexCallActive = ValueNotifier<bool>(false);
