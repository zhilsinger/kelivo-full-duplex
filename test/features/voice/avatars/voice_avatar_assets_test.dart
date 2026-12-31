import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const String _manifestPath =
    'docs/voice/avatars/reference/handoff_ASSET-MANIFEST.json';

Map<String, dynamic> _manifestEntry(String handoffFile) {
  final raw = jsonDecode(File(_manifestPath).readAsStringSync()) as List;
  for (final item in raw) {
    final map = item as Map<String, dynamic>;
    if (map['file'] == 'avatars/$handoffFile') return map;
  }
  fail('Missing manifest entry for $handoffFile');
}

int _indexOfBytes(Uint8List haystack, List<int> needle) {
  outer:
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}

Future<List<ui.Image>> _decodeFrames(Uint8List bytes, List<int> indexes) async {
  final wanted = indexes.toSet();
  final maxIndex = wanted.reduce(math.max);
  final codec = await ui.instantiateImageCodec(bytes);
  final decoded = <int, ui.Image>{};
  for (var i = 0; i <= maxIndex; i++) {
    final frame = await codec.getNextFrame();
    if (wanted.contains(i)) {
      decoded[i] = frame.image;
    } else {
      frame.image.dispose();
    }
  }
  codec.dispose();
  return <ui.Image>[for (final i in indexes) decoded[i]!];
}

Future<ByteData> _rgba(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;

void main() {
  group('avatar enum and asset mapping', () {
    test('exposes the nine agreed avatars plus the robot in order', () {
      expect(VoiceAvatarId.values.map((id) => id.name).toList(), <String>[
        'kelivo',
        'deepseek',
        'lavenderLotus',
        'coralBlossom',
        'earth',
        'sun',
        'galaxy',
        'plasmaGlobe',
        'lavaLamp',
        'robot',
      ]);
      expect(VoiceAvatarId.values, hasLength(10));
    });

    test('maps every avatar to unique approved GIF metadata or robot', () {
      final specs = allVoiceAvatarSpecs;
      expect(specs, hasLength(10));
      expect(specs.map((s) => s.id).toSet(), VoiceAvatarId.values.toSet());
      expect(allGifVoiceAvatarSpecs, hasLength(9));
      expect(
        allGifVoiceAvatarSpecs.map((s) => s.assetPath).toSet(),
        hasLength(9),
      );
      for (final id in VoiceAvatarId.values) {
        final spec = voiceAvatarSpec(id);
        expect(spec.id, id);
        expect(spec.displayName, isNotEmpty);
        expect(spec.frameCount, greaterThan(0));
        expect(spec.frameDurationMs, greaterThan(0));
        expect(spec.licenseNote, contains('Kelivo'));
        if (id == VoiceAvatarId.robot) {
          expect(spec.isProcedural, isTrue);
          expect(spec.hasGifAsset, isFalse);
          expect(spec.assetPath, isEmpty);
          expect(spec.displayName, 'Robot');
          expect(spec.licenseNote, contains('procedural'));
        } else {
          expect(spec.isProcedural, isFalse);
          expect(spec.hasGifAsset, isTrue);
          expect(spec.assetPath, startsWith('assets/avatars/'));
          expect(spec.assetPath, endsWith('.gif'));
          expect(spec.frameCount, greaterThan(1));
        }
      }
      expect(voiceAvatarSpec(VoiceAvatarId.kelivo).displayName, 'Kelivo');
      expect(
        voiceAvatarSpec(VoiceAvatarId.lavaLamp).assetPath,
        'assets/avatars/lava_lamp.gif',
      );
    });

    test('repo GIF bytes match the approved handoff manifest exactly', () {
      for (final spec in allGifVoiceAvatarSpecs) {
        final file = File(spec.assetPath);
        expect(file.existsSync(), isTrue, reason: spec.assetPath);
        final bytes = file.readAsBytesSync();
        final digest = sha256.convert(bytes).toString();
        expect(digest, spec.sha256, reason: spec.assetPath);

        final entry = _manifestEntry(spec.handoffFileName);
        expect(entry['sha256'], spec.sha256, reason: spec.handoffFileName);
        expect(entry['size_bytes'], bytes.length, reason: spec.handoffFileName);
        expect(entry['dimensions'], <int>[
          spec.frameWidth,
          spec.frameHeight,
        ], reason: spec.handoffFileName);
        expect(entry['frames'], spec.frameCount, reason: spec.handoffFileName);
      }
    });

    test('GIF headers carry approved dimensions and infinite looping', () {
      for (final spec in allGifVoiceAvatarSpecs) {
        final bytes = File(spec.assetPath).readAsBytesSync();
        final signature = ascii.decode(bytes.sublist(0, 6));
        expect(signature, anyOf('GIF87a', 'GIF89a'));
        final width = bytes[6] | (bytes[7] << 8);
        final height = bytes[8] | (bytes[9] << 8);
        expect(width, spec.frameWidth, reason: spec.assetPath);
        expect(height, spec.frameHeight, reason: spec.assetPath);

        final loopBlock = _indexOfBytes(bytes, ascii.encode('NETSCAPE2.0'));
        expect(loopBlock, greaterThan(0), reason: spec.assetPath);
        // 0x21 0xFF 0x0B "NETSCAPE2.0" 0x03 0x01 <loop lo> <loop hi>
        expect(bytes[loopBlock + 11], 0x03);
        expect(bytes[loopBlock + 12], 0x01);
        final loopCount = bytes[loopBlock + 13] | (bytes[loopBlock + 14] << 8);
        expect(loopCount, 0, reason: '${spec.assetPath} must loop forever');
      }
    });

    test('footprints share one square slot; lava artwork stays slim', () {
      for (final id in VoiceAvatarId.values) {
        final spec = voiceAvatarSpec(id);
        // Every avatar reserves the same stable square footprint slot.
        expect(
          spec.footprintFor(120),
          const ui.Size(120, 120),
          reason: id.name,
        );
        expect(spec.footprintFor(72), const ui.Size(72, 72), reason: id.name);
        if (id == VoiceAvatarId.lavaLamp) {
          expect(spec.frameWidth, 240);
          expect(spec.frameHeight, 360);
          expect(spec.aspectRatio, closeTo(2 / 3, 1e-9));
          expect(spec.isPortraitFrame, isTrue);
          // Approved narrow rectangular frame inside the square slot.
          expect(spec.artworkSizeFor(120), const ui.Size(80, 120));
        } else {
          expect(spec.aspectRatio, 1.0, reason: id.name);
          expect(spec.isPortraitFrame, isFalse);
          expect(spec.artworkSizeFor(120), const ui.Size(120, 120));
        }
      }
    });

    test('UI-facing id helpers resolve display and storage names', () {
      expect(VoiceAvatarId.fromStorage('kelivo'), VoiceAvatarId.kelivo);
      expect(VoiceAvatarId.fromStorage('galaxy'), VoiceAvatarId.galaxy);
      expect(
        VoiceAvatarId.fromStorage('LAVENDERLOTUS'),
        VoiceAvatarId.lavenderLotus,
      );
      expect(VoiceAvatarId.fromStorage(null), VoiceAvatarId.kelivo);
      expect(VoiceAvatarId.fromStorage(''), VoiceAvatarId.kelivo);
      expect(VoiceAvatarId.fromStorage('bogus'), VoiceAvatarId.kelivo);
      expect(VoiceAvatarId.lavaLamp.storageName, 'lavaLamp');
      expect(VoiceAvatarId.lavaLamp.displayName, 'Lava Lamp');
      expect(VoiceAvatarId.deepseek.displayName, 'DeepSeek');
    });

    test('playback profiles cover all avatars and approved ranges', () {
      for (final id in VoiceAvatarId.values) {
        final spec = voiceAvatarSpec(id);
        final profile = voiceAvatarPlaybackProfile(id);
        if (profile.isLoop) {
          expect(profile.minRate, 1.0, reason: id.name);
          expect(profile.maxRate, greaterThan(1.0), reason: id.name);
          expect(profile.rateAt(0), 1.0);
          expect(profile.rateAt(1), profile.maxRate);
          expect(
            profile.rateAt(0.5),
            closeTo((1.0 + profile.maxRate) / 2, 1e-9),
          );
          expect(profile.rateAt(1), lessThanOrEqualTo(4.0));
        } else {
          expect(profile.bands, isNotEmpty, reason: id.name);
          var previous = 0.0;
          for (var i = 0; i < profile.bands.length; i++) {
            final band = profile.bands[i];
            expect(band.startFrame, greaterThanOrEqualTo(0));
            expect(band.endFrame, lessThan(spec.frameCount));
            expect(band.startFrame, lessThanOrEqualTo(band.endFrame));
            expect(band.rate, greaterThan(0));
            if (i == 0) {
              expect(band.enterAbove, isNull);
              expect(band.exitBelow, isNull);
            } else {
              expect(band.enterAbove, isNotNull);
              expect(band.exitBelow, isNotNull);
              expect(
                band.exitBelow!,
                lessThan(band.enterAbove!),
                reason: '${id.name}.${band.label} needs hysteresis',
              );
              expect(band.exitBelow!, greaterThanOrEqualTo(previous - 1e-9));
              previous = band.exitBelow!;
            }
          }
        }
      }
      expect(voiceAvatarPlaybackProfile(VoiceAvatarId.kelivo).minRate, 1.0);
      expect(voiceAvatarPlaybackProfile(VoiceAvatarId.kelivo).maxRate, 4.0);
      expect(voiceAvatarPlaybackProfile(VoiceAvatarId.earth).maxRate, 1.4);
      expect(voiceAvatarPlaybackProfile(VoiceAvatarId.galaxy).maxRate, 2.0);
      expect(
        voiceAvatarPlaybackProfile(
          VoiceAvatarId.lavaLamp,
        ).bands.map((b) => b.label).toList(),
        <String>['blue', 'green', 'yellow', 'red'],
      );
      expect(
        voiceAvatarPlaybackProfile(
          VoiceAvatarId.plasmaGlobe,
        ).bands.map((b) => b.label).toList(),
        <String>['sparse', 'medium', 'dense'],
      );
    });
  });

  group('approved GIF decoding', () {
    testWidgets('engine decodes exact frames, uniform delays, infinite loop', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final spec in allGifVoiceAvatarSpecs) {
          final bytes = File(spec.assetPath).readAsBytesSync();
          final codec = await ui.instantiateImageCodec(bytes);
          expect(codec.frameCount, spec.frameCount, reason: spec.assetPath);
          expect(
            codec.repetitionCount,
            -1,
            reason: '${spec.assetPath} must repeat forever',
          );
          var totalMs = 0;
          ui.Image? first;
          ui.Image? quarter;
          ui.Image? last;
          for (var i = 0; i < codec.frameCount; i++) {
            final frame = await codec.getNextFrame();
            totalMs += frame.duration.inMilliseconds;
            expect(
              frame.duration.inMilliseconds,
              spec.frameDurationMs,
              reason: '${spec.assetPath} frame $i',
            );
            expect(frame.image.width, spec.frameWidth);
            expect(frame.image.height, spec.frameHeight);
            if (i == 0) {
              first = frame.image;
            } else if (i == codec.frameCount ~/ 4) {
              quarter = frame.image;
            } else if (i == codec.frameCount - 1) {
              last = frame.image;
            } else {
              frame.image.dispose();
            }
          }
          expect(
            totalMs,
            spec.loopDuration.inMilliseconds,
            reason: spec.assetPath,
          );
          // Approved GIFs are genuinely animated: quarter and last frames
          // differ from frame 0.
          final firstBytes = await _rgba(first!);
          final quarterBytes = await _rgba(quarter!);
          final lastBytes = await _rgba(last!);
          expect(
            _bytesDiffer(firstBytes, quarterBytes),
            isTrue,
            reason: '${spec.assetPath} quarter frame should differ',
          );
          expect(
            _bytesDiffer(firstBytes, lastBytes),
            isTrue,
            reason: '${spec.assetPath} last frame should differ from frame 0',
          );
          first.dispose();
          quarter.dispose();
          last.dispose();
          codec.dispose();
        }
      });
    });

    testWidgets('lava lamp band windows carry the approved colors and motion', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final spec = voiceAvatarSpec(VoiceAvatarId.lavaLamp);
        final bytes = File(spec.assetPath).readAsBytesSync();
        final samples = <String, List<int>>{
          'blue': <int>[0, 9, 18],
          'green': <int>[28, 37, 46],
          'yellow': <int>[48, 54, 59],
          'red': <int>[70, 91, 112],
        };
        final allIndexes = samples.values.expand((e) => e).toList();
        final images = await _decodeFrames(bytes, allIndexes);
        final byIndex = <int, ui.Image>{
          for (var i = 0; i < allIndexes.length; i++) allIndexes[i]: images[i],
        };
        addTearDown(() {
          for (final image in images) {
            image.dispose();
          }
        });

        final means = <String, List<double>>{};
        final counts = <String, double>{};
        for (final entry in samples.entries) {
          var rSum = 0.0;
          var gSum = 0.0;
          var bSum = 0.0;
          var count = 0.0;
          final frameMeans = <double>[];
          for (final index in entry.value) {
            final data = await _rgba(byIndex[index]!);
            final w = byIndex[index]!.width;
            var r = 0.0;
            var g = 0.0;
            var b = 0.0;
            var n = 0;
            for (var y = 70; y < 250; y++) {
              for (var x = 70; x < 170; x++) {
                final o = (y * w + x) * 4;
                final rr = data.getUint8(o);
                final gg = data.getUint8(o + 1);
                final bb = data.getUint8(o + 2);
                final m = math.max(rr, math.max(gg, bb));
                if (m > 90) {
                  r += rr;
                  g += gg;
                  b += bb;
                  n++;
                }
              }
            }
            rSum += r / n;
            gSum += g / n;
            bSum += b / n;
            count += n;
            frameMeans.add(n.toDouble());
          }
          final k = entry.value.length;
          means[entry.key] = <double>[rSum / k, gSum / k, bSum / k];
          counts[entry.key] = count / k;
          // Every sampled window must be moving (wax blobs merge/separate).
          final first = await _rgba(byIndex[entry.value[0]]!);
          final middle = await _rgba(byIndex[entry.value[1]]!);
          expect(
            _meanAbsDiff(first, middle),
            greaterThan(0.2),
            reason: '${entry.key} blobs should move within the held window',
          );
        }

        final blue = means['blue']!;
        expect(blue[2], greaterThan(blue[0] + 30), reason: 'blue window');
        expect(blue[2], greaterThan(blue[1]), reason: 'blue window');

        final green = means['green']!;
        expect(green[1], greaterThan(green[0] + 10), reason: 'green window');
        expect(green[1], greaterThan(green[2] + 30), reason: 'green window');

        final yellow = means['yellow']!;
        expect(yellow[0], greaterThan(yellow[2] + 80), reason: 'yellow');
        expect(yellow[1], greaterThan(yellow[2] + 60), reason: 'yellow');

        final red = means['red']!;
        expect(red[0], greaterThan(red[1] + 60), reason: 'red window');
        expect(red[0], greaterThan(red[2] + 80), reason: 'red window');

        // Red heavy-work window shows larger wax blobs than the mellow blue.
        expect(counts['red']!, greaterThan(counts['blue']! * 1.1));
      });
    });

    testWidgets('plasma filament windows get denser with activity', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final spec = voiceAvatarSpec(VoiceAvatarId.plasmaGlobe);
        final bytes = File(spec.assetPath).readAsBytesSync();
        final codec = await ui.instantiateImageCodec(bytes);
        final counts = <int>[];
        for (var i = 0; i < codec.frameCount; i++) {
          final frame = await codec.getNextFrame();
          final data = await _rgba(frame.image);
          final w = frame.image.width;
          var bright = 0;
          for (var y = 0; y < 330; y++) {
            for (var x = 0; x < 330; x++) {
              final dx = x - 165;
              final dy = y - 165;
              if (dx * dx + dy * dy >= 110 * 110) continue;
              final o = (y * w + x) * 4;
              final r = data.getUint8(o);
              final g = data.getUint8(o + 1);
              final b = data.getUint8(o + 2);
              if (b > 150 && r > 80 && g < 180) bright++;
            }
          }
          counts.add(bright);
          frame.image.dispose();
        }
        codec.dispose();

        double meanOf(int start, int end) {
          var sum = 0;
          for (var i = start; i <= end; i++) {
            sum += counts[i];
          }
          return sum / (end - start + 1);
        }

        final profile = voiceAvatarPlaybackProfile(VoiceAvatarId.plasmaGlobe);
        final sparse = profile.bands[0];
        final medium = profile.bands[1];
        final dense = profile.bands[2];
        final sparseMean = meanOf(sparse.startFrame, sparse.endFrame);
        final mediumMean = meanOf(medium.startFrame, medium.endFrame);
        final denseMean = meanOf(dense.startFrame, dense.endFrame);
        expect(sparseMean, lessThan(mediumMean));
        expect(mediumMean, lessThan(denseMean));
        expect(denseMean, greaterThan(sparseMean * 1.5));
        expect(counts[0], greaterThan(1000));
        expect(spec.frameCount, 80);
      });
    });
  });
}

bool _bytesDiffer(ByteData a, ByteData b) {
  if (a.lengthInBytes != b.lengthInBytes) return true;
  for (var i = 0; i < a.lengthInBytes; i++) {
    if (a.getUint8(i) != b.getUint8(i)) return true;
  }
  return false;
}

double _meanAbsDiff(ByteData a, ByteData b) {
  final len = math.min(a.lengthInBytes, b.lengthInBytes);
  var sum = 0;
  for (var i = 0; i < len; i++) {
    sum += (a.getUint8(i) - b.getUint8(i)).abs();
  }
  return sum / len;
}
