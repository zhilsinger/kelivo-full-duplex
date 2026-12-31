import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/services/voice/voice_recording_store.dart';
import 'package:Kelivo/utils/sandbox_path_resolver.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationCachePath() async => '$path/cache';

  @override
  Future<String?> getTemporaryPath() async => '$path/tmp';
}

Uint8List _wav([int payloadBytes = 16000]) =>
    Uint8List(44 + payloadBytes)..fillRange(0, 44, 0x52);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;
  const store = VoiceRecordingStore();

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('kelivo_voice_store_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
    SandboxPathResolver.debugSetDirs(
      docsDir: tempDir.path,
      supportDir: tempDir.path,
    );
  });

  tearDown(() async {
    PathProviderPlatform.instance = previousPathProvider;
    SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test(
    'saveWav writes a unique canonical clip under voice_recordings',
    () async {
      final bytes = _wav();
      final first = await store.saveWav(bytes);
      final second = await store.saveWav(bytes);

      expect(
        first,
        startsWith('kelivo-file:///upload/voice_recordings/voice_'),
      );
      expect(first, endsWith('.wav'));
      expect(first, isNot(second));

      final firstPath = SandboxPathResolver.fix(first);
      expect(File(firstPath).readAsBytesSync(), bytes);
      expect(firstPath, startsWith('${tempDir.path}/upload/voice_recordings/'));
      final saved = await store.saveWav(_wav(4));
      expect(saved, endsWith('.wav'));
    },
  );

  test('saveWav rejects bytes that are not a WAV clip', () async {
    await expectLater(store.saveWav(Uint8List(44)), throwsArgumentError);
    expect(await (await store.directory()).exists(), isFalse);
  });

  test('deleteUri removes only its own regular clip', () async {
    final uri = await store.saveWav(_wav());
    final path = SandboxPathResolver.fix(uri);
    expect(await File(path).exists(), isTrue);

    expect(await store.deleteUri(uri), isTrue);
    expect(await File(path).exists(), isFalse);
    expect(await store.deleteUri(uri), isFalse);
  });

  test('deleteUris refuses paths outside the recordings directory', () async {
    final upload = Directory('${tempDir.path}/upload')
      ..createSync(recursive: true);
    final outside = File('${upload.path}/other.wav')..writeAsBytesSync(_wav());
    final absoluteOutside = File('${tempDir.path}/outside.wav')
      ..writeAsBytesSync(_wav());
    final dir = await store.directory();
    await dir.create(recursive: true);
    final real = File('${dir.path}/../other.wav');

    expect(
      await store.deleteUris([
        outside.path,
        absoluteOutside.path,
        real.path,
        'kelivo-file:///upload/voice_recordings/../other.wav',
        'kelivo-file:///images/x.wav',
        '/tmp/does-not-exist/voice.wav',
        '',
      ]),
      0,
    );
    expect(outside.existsSync(), isTrue);
    expect(absoluteOutside.existsSync(), isTrue);
  });

  test('deleteUris skips symlinks and directories inside the store', () async {
    final dir = await store.directory();
    await dir.create(recursive: true);
    final outside = File('${tempDir.path}/outside.wav')
      ..writeAsBytesSync(_wav());
    final link = Link('${dir.path}/escape.wav')..createSync(outside.path);
    final nested = Directory('${dir.path}/folder.wav')
      ..createSync(recursive: true);
    final real = await store.saveWav(_wav());

    expect(
      await store.deleteUris([
        SandboxPathResolver.canonicalize(link.path),
        SandboxPathResolver.canonicalize(nested.path),
        real,
      ]),
      1,
    );
    expect(outside.existsSync(), isTrue);
    expect(link.existsSync(), isTrue);
    expect(nested.existsSync(), isTrue);
    expect(SandboxPathResolver.localFileExists(real), isFalse);
  });

  test('deleteAll removes only the voice recordings directory', () async {
    final uri = await store.saveWav(_wav());
    final path = SandboxPathResolver.fix(uri);
    final upload = Directory('${tempDir.path}/upload');
    final keep = File('${upload.path}/keep.wav')..writeAsBytesSync(_wav());

    await store.deleteAll();

    expect(await (await store.directory()).exists(), isFalse);
    expect(File(path).existsSync(), isFalse);
    expect(keep.existsSync(), isTrue);
    // Idempotent when already gone.
    await store.deleteAll();
    expect(keep.existsSync(), isTrue);
  });
}
