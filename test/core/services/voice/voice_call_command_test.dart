import 'package:Kelivo/core/services/voice/voice_call_command.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VoiceCallCommandMatcher positives', () {
    const phrases = <String>[
      'end the call',
      'please end the call',
      'End the call.',
      'end call',
      'end this call',
      'end my call',
      'end our call',
      'end the voice call',
      'end voice call',
      'end this voice call',
      'end phone call',
      'end the phone call',
      'end the phone',
      'hang up',
      'Hang up.',
      'hangup',
      'hang up the phone',
      'hang up this call',
      'hang up the voice call',
      'hang up voice call',
      'hang up the call please',
      'disconnect the call',
      'disconnect this voice call',
      'disconnect call',
      'Can you end the call?',
      'could you please hang up the phone',
      'would you end the call',
      'go ahead and end the call',
      'okay kelivo, please end the call',
      'hey kelivo end the voice call now',
      'end the call now',
      'end the call please',
      'end the call thanks',
      'end the call thank you',
      'end the call for me',
      'end the call right now',
      'end the call right away',
    ];

    for (final phrase in phrases) {
      test('matches "$phrase"', () {
        final match = VoiceCallCommandMatcher.match(phrase);
        expect(match, isNotNull, reason: phrase);
        expect(match!.command, VoiceCallCommand.endCall);
        expect(match.continueWork, isFalse);
        expect(match.text, phrase.trim());
      });
    }

    const continuePhrases = <String>[
      'end the call and continue your work',
      'end the call and continue working',
      'end the call and continue',
      'end the call and keep working',
      'end the call and keep going',
      'end the call and keep at it',
      'end the call and keep doing your work',
      'end the call and carry on',
      'end the call and go on',
      'end the call and finish your work',
      'end the call and resume your task',
      'hang up and continue your work',
      'end the call, continue your work',
      'end the call and then continue your work',
      'end the call and continue your work please',
      'end the call and keep working on it',
      'please end the call and continue your work',
    ];

    for (final phrase in continuePhrases) {
      test('matches continue-work "$phrase"', () {
        final match = VoiceCallCommandMatcher.match(phrase);
        expect(match, isNotNull, reason: phrase);
        expect(match!.command, VoiceCallCommand.endCall);
        expect(match.continueWork, isTrue);
      });
    }
  });

  group('VoiceCallCommandMatcher rejects conversation about ending calls', () {
    const phrases = <String>[
      '',
      '   ',
      'hello there',
      'Are you able to end this call?',
      "I don't want to end the call",
      'How do I end the call?',
      'Why did you hang up',
      "End the call button doesn't work",
      'We were discussing ending the call',
      'Should I end the call',
      "don't hang up",
      'Hang up on me',
      'end the call and call me back',
      'end the call and send me the result',
      'hang up the voice',
      'end the voice',
      'end the',
      'hang up the',
      'disconnect the phone',
      'please',
      'end',
      'call',
      'end the caller',
      'end the call and keep talking',
      'end the call because I said so',
      'I will end the call later',
      'you should hang up the phone',
      'end the call button',
      'what happens if I end the call',
      'ending the call',
      'end the call and',
    ];

    for (final phrase in phrases) {
      test('rejects "$phrase"', () {
        expect(VoiceCallCommandMatcher.match(phrase), isNull, reason: phrase);
      });
    }
  });

  group('VoiceCallCommandMatcher partial ASR transcripts', () {
    test('accepts dangling connector and continuation prefixes', () {
      final incomplete = <String, bool>{
        'end the call and': false,
        'end the call and then': false,
        'end the call and continue': true,
        'end the call and continue your': true,
        'end the call and keep': true,
        'end the call and carry': true,
        'end the call and go': true,
        'end the call and finish': true,
        'end the call and resume': true,
        'end the call right': false,
        'end the call thank': false,
        'end the call for': false,
      };
      for (final entry in incomplete.entries) {
        final match = VoiceCallCommandMatcher.match(
          entry.key,
          allowPartial: true,
        );
        expect(match, isNotNull, reason: entry.key);
        expect(match!.continueWork, entry.value, reason: entry.key);
      }
    });

    test('still requires the full command core', () {
      for (final partial in <String>[
        'end the ca',
        'end the',
        'end voice',
        'hang up the',
        'disconnect the',
        'please end',
      ]) {
        expect(
          VoiceCallCommandMatcher.match(partial, allowPartial: true),
          isNull,
          reason: partial,
        );
      }
    });
  });

  test('tokenizer splits contractions and punctuation', () {
    expect(voiceTranscriptTokens("Don't end the call!"), <String>[
      'don',
      't',
      'end',
      'the',
      'call',
    ]);
    expect(voiceTranscriptTokens('  ...  '), isEmpty);
  });
}
