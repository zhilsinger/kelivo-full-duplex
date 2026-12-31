import 'package:Kelivo/core/services/voice/voice_speech_gate.dart';
import 'package:flutter_test/flutter_test.dart';

VoiceSpeechGateDecision _evaluate(
  String transcript, {
  int speechFrames = 3,
  double peakLevel = 0.3,
  bool fromBargeIn = false,
}) {
  return VoiceSpeechGate.evaluate(
    transcript: transcript,
    evidence: VoiceUtteranceEvidence(
      speechFrames: speechFrames,
      peakLevel: peakLevel,
      fromBargeIn: fromBargeIn,
    ),
  );
}

void main() {
  group('VoiceSpeechGate accepts legitimate speech', () {
    test('clear voiced utterance is accepted', () {
      expect(_evaluate('what is the weather').accepted, isTrue);
    });

    test('sustained speech-threshold frames prove speech energy', () {
      final decision = _evaluate(
        'check the task status',
        speechFrames: 3,
        peakLevel: 0.15,
      );
      expect(decision.accepted, isTrue);
    });

    test('near-field peak alone proves speech energy', () {
      final decision = _evaluate(
        'check the task status',
        speechFrames: 1,
        peakLevel: 0.4,
      );
      expect(decision.accepted, isTrue);
    });

    test('barge-in is never energy-gated', () {
      final decision = _evaluate(
        'stop',
        speechFrames: 0,
        peakLevel: 0,
        fromBargeIn: true,
      );
      expect(decision.accepted, isTrue);
    });

    test('meaningful short answers are accepted', () {
      for (final answer in <String>['no', 'yes', 'ok', 'go', 'hi', 'on']) {
        expect(_evaluate(answer).accepted, isTrue, reason: answer);
        expect(_evaluate(answer.toUpperCase()).accepted, isTrue);
      }
    });

    test('non-ASCII (Chinese) utterances carry speech content', () {
      final voiced = _evaluate('你好，今天过得怎么样？', peakLevel: 0.4);
      expect(voiced.accepted, isTrue);
      final weak = _evaluate('你好，今天过得怎么样？', speechFrames: 1, peakLevel: 0.15);
      expect(weak.accepted, isFalse);
      expect(weak.reason, VoiceSpeechGateReason.weakSpeechEvidence);
      expect(_evaluate('。。。').reason, VoiceSpeechGateReason.noSpeechContent);
    });

    test('stock phrases spoken loudly or as barge-in are accepted', () {
      expect(
        _evaluate('thank you', peakLevel: 0.5, speechFrames: 4).accepted,
        isTrue,
      );
      expect(
        _evaluate(
          'thank you',
          peakLevel: 0.1,
          speechFrames: 0,
          fromBargeIn: true,
        ).accepted,
        isTrue,
      );
    });
  });

  group('VoiceSpeechGate rejects ambient/noise transcripts', () {
    test('empty and punctuation-only transcripts', () {
      expect(_evaluate('').reason, VoiceSpeechGateReason.emptyTranscript);
      expect(_evaluate('   ').reason, VoiceSpeechGateReason.emptyTranscript);
      expect(_evaluate('... !').reason, VoiceSpeechGateReason.noSpeechContent);
    });

    test('filler-only transcripts', () {
      for (final filler in <String>[
        'uh',
        'um',
        'hmm',
        'mm',
        'ah',
        'eh',
        'oh',
        'you',
        'the',
        'and the',
        'it is',
      ]) {
        expect(
          _evaluate(filler).reason,
          VoiceSpeechGateReason.fillerOnly,
          reason: filler,
        );
      }
    });

    test('stock ASR hallucinations without strong speech evidence', () {
      for (final phrase in <String>[
        'thank you',
        'Thanks.',
        'bye',
        'thanks for watching',
        'Thank you very much',
      ]) {
        final decision = _evaluate(phrase, speechFrames: 10, peakLevel: 0.3);
        expect(
          decision.reason,
          VoiceSpeechGateReason.commonHallucination,
          reason: phrase,
        );
      }
    });

    test('single very short noise token', () {
      final decision = _evaluate('zz', speechFrames: 5, peakLevel: 0.6);
      expect(decision.reason, VoiceSpeechGateReason.shortNoiseToken);
    });

    test('low-energy short transcript is rejected as weak speech', () {
      final decision = _evaluate(
        'what is the weather',
        speechFrames: 1,
        peakLevel: 0.15,
      );
      expect(decision.accepted, isFalse);
      expect(decision.reason, VoiceSpeechGateReason.weakSpeechEvidence);
    });

    test('custom config thresholds are honoured', () {
      const config = VoiceSpeechGateConfig(
        voicedThreshold: 0.4,
        minSustainedSpeechFrames: 5,
        strongPeakLevel: 0.6,
      );
      final weak = VoiceSpeechGate.evaluate(
        transcript: 'turn on the lights',
        evidence: const VoiceUtteranceEvidence(
          speechFrames: 3,
          peakLevel: 0.3,
          fromBargeIn: false,
        ),
        config: config,
      );
      expect(weak.reason, VoiceSpeechGateReason.weakSpeechEvidence);
      final hallucination = VoiceSpeechGate.evaluate(
        transcript: 'thank you',
        evidence: const VoiceUtteranceEvidence(
          speechFrames: 6,
          peakLevel: 0.55,
          fromBargeIn: false,
        ),
        config: config,
      );
      expect(hallucination.reason, VoiceSpeechGateReason.commonHallucination);
    });
  });
}
