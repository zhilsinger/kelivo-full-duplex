import 'voice_call_command.dart' show voiceTranscriptTokens;

/// Per-utterance evidence collected by the full-duplex engine while the user
/// was speaking. It lets the gate reject stray ASR output from ambient noise
/// and low-energy speech without dropping legitimate spoken turns.
class VoiceUtteranceEvidence {
  const VoiceUtteranceEvidence({
    required this.speechFrames,
    required this.peakLevel,
    required this.fromBargeIn,
  });

  static const VoiceUtteranceEvidence none = VoiceUtteranceEvidence(
    speechFrames: 0,
    peakLevel: 0,
    fromBargeIn: false,
  );

  /// Number of input level frames at or above the speech threshold while this
  /// utterance was active.
  final int speechFrames;

  /// Highest input RMS level (0–1) observed while this utterance was active.
  final double peakLevel;

  /// True when the utterance interrupted an active assistant turn (barge-in)
  /// or ended a call command; legitimate barge-in is never energy-gated.
  final bool fromBargeIn;
}

class VoiceSpeechGateConfig {
  const VoiceSpeechGateConfig({
    this.speechThreshold = 0.12,
    this.voicedThreshold = 0.25,
    this.minSustainedSpeechFrames = 3,
    this.strongPeakLevel = 0.5,
  });

  /// Level that counts as speech while collecting utterance evidence.
  final double speechThreshold;

  /// Peak level that alone proves voiced, near-field speech.
  final double voicedThreshold;

  /// Sustained frames at [speechThreshold] that prove voiced speech.
  final int minSustainedSpeechFrames;

  /// Peak level that makes a stock ASR hallucination ("thank you", "bye")
  /// acceptable because someone actually spoke it loudly.
  final double strongPeakLevel;
}

enum VoiceSpeechGateReason {
  accepted,
  emptyTranscript,
  noSpeechContent,
  fillerOnly,
  commonHallucination,
  shortNoiseToken,
  weakSpeechEvidence,
}

class VoiceSpeechGateDecision {
  const VoiceSpeechGateDecision._(this.accepted, this.reason);

  const VoiceSpeechGateDecision.accepted()
    : this._(true, VoiceSpeechGateReason.accepted);

  const VoiceSpeechGateDecision.rejected(VoiceSpeechGateReason reason)
    : this._(false, reason);

  final bool accepted;
  final VoiceSpeechGateReason reason;
}

/// Decides whether a finalized idle-call transcript should be submitted as a
/// user turn.
///
/// This is an energy/VAD plus transcript-noise gate: ASR providers in this app
/// expose no confidence score and no wake-word model is bundled, so it cannot
/// determine whether loud, clearly-worded room speech was addressed to the
/// app. It does prevent noise, fillers, stock hallucinations, and
/// low-energy/uncertain detections from auto-submitting turns.
class VoiceSpeechGate {
  const VoiceSpeechGate._();

  /// Words that carry no request on their own when they make up the whole
  /// transcript.
  static const Set<String> fillerTokens = <String>{
    'uh',
    'uhh',
    'um',
    'umm',
    'hmm',
    'hm',
    'mm',
    'mmm',
    'mhm',
    'ah',
    'ahh',
    'eh',
    'oh',
    'ooh',
    'huh',
    'er',
    'erm',
    'you',
    'i',
    'we',
    'they',
    'he',
    'she',
    'it',
    'the',
    'a',
    'an',
    'and',
    'or',
    'to',
    'of',
    'in',
    'on',
    'at',
    'is',
    'are',
    'was',
    'were',
    'be',
    'been',
    'that',
    'this',
    'there',
    'here',
    'so',
    'but',
  };

  /// Stock phrases speech recognizers emit from silence or background noise.
  static const Set<String> commonHallucinations = <String>{
    'thank you',
    'thanks',
    'bye',
    'thanks for watching',
    'thank you for watching',
    'thank you very much',
  };

  /// Very short tokens that are still meaningful commands/answers.
  static const Set<String> meaningfulShortTokens = <String>{
    'no',
    'yes',
    'ok',
    'up',
    'on',
    'off',
    'go',
    'hi',
  };

  /// Characters outside the ASCII token set that still carry spoken content
  /// (Latin extended, Cyrillic, kana, CJK ideographs, Hangul).
  static final RegExp _nonAsciiSpeechCharacter = RegExp(
    r'[A-Za-z0-9\u00C0-\u02AF\u0370-\u1FFF\u3040-\u30FF\u3400-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF]',
  );

  static VoiceSpeechGateDecision evaluate({
    required String transcript,
    VoiceUtteranceEvidence evidence = VoiceUtteranceEvidence.none,
    VoiceSpeechGateConfig config = const VoiceSpeechGateConfig(),
  }) {
    final trimmed = transcript.trim();
    if (trimmed.isEmpty) {
      return const VoiceSpeechGateDecision.rejected(
        VoiceSpeechGateReason.emptyTranscript,
      );
    }
    final tokens = voiceTranscriptTokens(trimmed);
    if (tokens.isEmpty) {
      // The command grammar tokenizes ASCII words; transcripts in other
      // scripts (e.g. Chinese) have no ASCII tokens but are still real speech
      // and must not be dropped as noise.
      if (!_nonAsciiSpeechCharacter.hasMatch(trimmed)) {
        return const VoiceSpeechGateDecision.rejected(
          VoiceSpeechGateReason.noSpeechContent,
        );
      }
    } else {
      final isMeaningfulShortAnswer =
          tokens.length == 1 && meaningfulShortTokens.contains(tokens.first);
      if (!isMeaningfulShortAnswer && tokens.every(fillerTokens.contains)) {
        return const VoiceSpeechGateDecision.rejected(
          VoiceSpeechGateReason.fillerOnly,
        );
      }
      final normalized = tokens.join(' ');
      final strongSpeech =
          evidence.fromBargeIn || evidence.peakLevel >= config.strongPeakLevel;
      if (commonHallucinations.contains(normalized) && !strongSpeech) {
        return const VoiceSpeechGateDecision.rejected(
          VoiceSpeechGateReason.commonHallucination,
        );
      }
      if (tokens.length == 1 &&
          tokens.first.length <= 2 &&
          !meaningfulShortTokens.contains(tokens.first)) {
        return const VoiceSpeechGateDecision.rejected(
          VoiceSpeechGateReason.shortNoiseToken,
        );
      }
    }
    final hasSpeechEnergy =
        evidence.fromBargeIn ||
        evidence.peakLevel >= config.voicedThreshold ||
        evidence.speechFrames >= config.minSustainedSpeechFrames;
    if (!hasSpeechEnergy) {
      return const VoiceSpeechGateDecision.rejected(
        VoiceSpeechGateReason.weakSpeechEvidence,
      );
    }
    return const VoiceSpeechGateDecision.accepted();
  }
}
