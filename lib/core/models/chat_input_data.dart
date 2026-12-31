import 'dart:typed_data';

import 'composer_draft.dart' show DraftSubmission;
import 'quote_ref.dart';

import 'package:Kelivo/features/intelligent_ui/models/ui_context_attachment.dart';

class DocumentAttachment {
  final String path; // absolute file path
  final String fileName;
  final String mime; // e.g. application/pdf, text/plain

  const DocumentAttachment({
    required this.path,
    required this.fileName,
    required this.mime,
  });
}

/// One captured voice input clip waiting to be persisted with the next user
/// message. Bytes stay in memory until the message is saved; the clip is never
/// sent to any model and is not written into composer drafts.
class PendingVoiceRecording {
  const PendingVoiceRecording({required this.wav, required this.durationMs});

  /// Under ~0.25 s of 16 kHz PCM16 holds no usable speech.
  static const int minUsableWavBytes = 44 + 8000;

  final Uint8List wav;
  final int durationMs;

  bool get hasUsableAudio => wav.length > minUsableWavBytes;
}

class ChatInputData {
  final String text;
  final String? subagentReport;
  final List<QuoteRef> quotes;
  final List<String> imagePaths; // absolute file paths or data URLs
  final List<DocumentAttachment> documents; // selected files
  final List<PendingVoiceRecording> voiceRecordings; // saved on send only
  final DraftSubmission? draftSubmission;
  final UiContextAttachment? uiContext;

  const ChatInputData({
    required this.text,
    this.subagentReport,
    this.quotes = const [],
    this.imagePaths = const [],
    this.documents = const [],
    this.voiceRecordings = const [],
    this.draftSubmission,
    this.uiContext,
  });

  String quotedText(String Function(int) quoteMarker) =>
      formatQuotedMessage(text, quotes, quoteMarker: quoteMarker);

  bool get isEmpty =>
      text.trim().isEmpty &&
      imagePaths.isEmpty &&
      documents.isEmpty &&
      voiceRecordings.isEmpty &&
      uiContext == null;
}

enum ChatInputSubmissionResult { sent, queued, rejected }

class QueuedChatInput {
  final String conversationId;
  final ChatInputData input;

  const QueuedChatInput({required this.conversationId, required this.input});
}
