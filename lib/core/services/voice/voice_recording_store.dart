import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../utils/app_directories.dart';
import '../../../utils/sandbox_path_resolver.dart';
import '../storage/attachment_file_lock.dart';

/// Owns saved voice input clips under `<content>/upload/voice_recordings/`.
///
/// A clip is written once when its user message is saved and referenced by a
/// `VoiceRecordingPart` URI. Every mutation runs under [AttachmentFileLock] so
/// backup readers and cache maintenance never race a write or delete, and
/// deletes only ever touch regular files strictly inside this directory.
class VoiceRecordingStore {
  const VoiceRecordingStore();

  static const String directoryName = 'voice_recordings';
  static const int _wavHeaderBytes = 44;

  /// `<content>/upload/voice_recordings`.
  Future<Directory> directory() async {
    final upload = await AppDirectories.getUploadDirectory();
    return Directory(p.join(upload.path, directoryName));
  }

  /// Writes [wav] as a new clip and returns its canonical `kelivo-file:` URI.
  Future<String> saveWav(Uint8List wav) async {
    if (wav.length <= _wavHeaderBytes) {
      throw ArgumentError.value(wav.length, 'wav', 'Not a WAV clip');
    }
    return AttachmentFileLock.synchronized(() async {
      final dir = await directory();
      await dir.create(recursive: true);
      final name =
          'voice_${DateTime.now().toUtc().microsecondsSinceEpoch}_'
          '${const Uuid().v4()}.wav';
      final file = File(p.join(dir.path, name));
      await file.writeAsBytes(wav, flush: true);
      return SandboxPathResolver.canonicalize(file.path);
    });
  }

  /// Deletes one saved clip. Returns whether a file was removed.
  Future<bool> deleteUri(String uri) async => (await deleteUris([uri])) > 0;

  /// Deletes saved clips by URI. URIs that do not resolve to a regular file
  /// strictly inside the recordings directory are skipped. Returns the number
  /// of files removed.
  Future<int> deleteUris(Iterable<String> uris) async {
    final list = uris.toList(growable: false);
    if (list.isEmpty) return 0;
    return AttachmentFileLock.synchronized(() async {
      final dirPath = (await directory()).path;
      var deleted = 0;
      for (final uri in list) {
        final abs = await _containedFile(uri, dirPath);
        if (abs == null) continue;
        try {
          await File(abs).delete();
          deleted++;
        } on FileSystemException {
          // Already gone or locked by the OS: nothing left to clean up.
        }
      }
      return deleted;
    });
  }

  /// Removes the whole recordings directory (clear-all-data), never anything
  /// outside it.
  Future<void> deleteAll() => AttachmentFileLock.synchronized(() async {
    final dir = await directory();
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Best effort: a missing directory is already clean.
    }
  });

  Future<String?> _containedFile(String uri, String rootPath) async {
    final resolved = SandboxPathResolver.resolveForIo(uri);
    if (resolved == null || resolved.isEmpty) return null;
    final abs = p.normalize(p.absolute(resolved));
    final root = p.normalize(p.absolute(rootPath));
    if (!p.isWithin(root, abs)) return null;
    try {
      final type = await FileSystemEntity.type(abs, followLinks: false);
      if (type != FileSystemEntityType.file) return null;
      final realRoot = await Directory(root).resolveSymbolicLinks();
      final realFile = await File(abs).resolveSymbolicLinks();
      final expected = p.join(realRoot, p.relative(abs, from: root));
      return p.equals(realFile, expected) ? abs : null;
    } on FileSystemException {
      return null;
    }
  }
}
