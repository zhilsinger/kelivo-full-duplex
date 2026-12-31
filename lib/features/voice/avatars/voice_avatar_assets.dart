import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';

import 'voice_avatar_id.dart';

/// Immutable metadata for one avatar.
///
/// The nine approved avatars are backed by the exact animated GIF supplied in
/// the owner's `Kelivo-approved-handoff-20261229/avatars/` handoff. The bytes
/// are copied byte-for-byte into `assets/avatars/` (verified by SHA-256 in
/// tests); only the filename is normalized for asset bundles.
///
/// [VoiceAvatarId.robot] is the original tenth option. It is drawn
/// procedurally in code (`isProcedural == true`) and has no bundled GIF; it
/// shares the same matched square footprint and picker slot as the others.
@immutable
class VoiceAvatarSpec {
  const VoiceAvatarSpec({
    required this.id,
    required this.displayName,
    required this.assetPath,
    required this.frameWidth,
    required this.frameHeight,
    required this.frameCount,
    required this.frameDurationMs,
    required this.handoffFileName,
    required this.sha256,
    required this.licenseNote,
    this.isProcedural = false,
  });

  final VoiceAvatarId id;
  final String displayName;

  /// Bundled asset path (declared in `pubspec.yaml`).
  final String assetPath;

  /// Native pixel dimensions of every frame in the approved GIF.
  final int frameWidth;
  final int frameHeight;

  /// Number of frames in the approved GIF loop.
  final int frameCount;

  /// Uniform per-frame delay of the approved GIF (all nine GIFs use a single
  /// constant frame delay across every frame, verified from the GIF headers).
  final int frameDurationMs;

  /// Original filename in the owner handoff folder.
  final String handoffFileName;

  /// SHA-256 of the approved handoff GIF (identical to the repo asset).
  final String sha256;

  /// Licensing / provenance summary.
  final String licenseNote;

  /// Whether the artwork is drawn procedurally in code (the original robot)
  /// instead of decoded from a bundled approved GIF.
  final bool isProcedural;

  /// Whether this avatar is backed by a bundled approved GIF asset.
  bool get hasGifAsset => !isProcedural;

  /// Width / height ratio. Nine of the ten avatars (eight GIFs and the
  /// robot) are square; the lava lamp is the approved slim 240x360 portrait
  /// frame (ratio 2/3).
  double get aspectRatio => frameWidth / frameHeight;

  bool get isPortraitFrame => frameHeight > frameWidth;

  /// Natural duration of one full approved loop at 1x speed.
  Duration get loopDuration =>
      Duration(milliseconds: frameDurationMs * frameCount);

  /// Stable matched footprint slot for every avatar: a `size x size` square.
  ///
  /// Switching avatars never moves the surrounding layout. The approved
  /// artwork keeps its own aspect ratio inside this slot: square avatars fill
  /// it, while the lava lamp draws its narrow approved frame (2/3 width)
  /// centered via [artworkSizeFor].
  Size footprintFor(double size) => Size(size, size);

  /// Natural artwork size when rendered at [height] with its approved aspect
  /// ratio. For the lava lamp this is `height * 2/3 x height` (slim frame).
  Size artworkSizeFor(double height) => Size(height * aspectRatio, height);
}

/// UI-facing metadata helpers on [VoiceAvatarId] (display label + storage
/// name). Importing the avatar barrel makes these available everywhere the
/// enum is used.
extension VoiceAvatarIdMetadata on VoiceAvatarId {
  String get displayName => voiceAvatarSpec(this).displayName;

  String get storageName => name;
}

const String _kelivoLicense =
    'Original Kelivo artwork (owner-approved handoff 2026-12-29). '
    'Project-proprietary; no third-party license or attribution required.';

const String _robotLicense =
    'Original Kelivo procedural robot artwork drawn in code (2026-12-30). '
    'No third-party character, asset, or license; project-proprietary.';

const Map<VoiceAvatarId, VoiceAvatarSpec>
_registry = <VoiceAvatarId, VoiceAvatarSpec>{
  VoiceAvatarId.kelivo: VoiceAvatarSpec(
    id: VoiceAvatarId.kelivo,
    displayName: 'Kelivo',
    assetPath: 'assets/avatars/kelivo_iris.gif',
    frameWidth: 320,
    frameHeight: 320,
    frameCount: 96,
    frameDurationMs: 50,
    handoffFileName: 'Kelivo default iris matched size.gif',
    sha256: 'da9f38298e57d8c1c619e7e21e3da842b39638452c9c81a15b55fc3855cb5394',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.deepseek: VoiceAvatarSpec(
    id: VoiceAvatarId.deepseek,
    displayName: 'DeepSeek',
    assetPath: 'assets/avatars/deepseek_whale.gif',
    frameWidth: 320,
    frameHeight: 320,
    frameCount: 64,
    frameDurationMs: 70,
    handoffFileName: 'Kelivo DeepSeek whale matched size.gif',
    sha256: '2f6d41d02b222dafb9813d827f808e1358a7e2b118fc007701db42a6ea3457cf',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.lavenderLotus: VoiceAvatarSpec(
    id: VoiceAvatarId.lavenderLotus,
    displayName: 'Lavender Lotus',
    assetPath: 'assets/avatars/lavender_lotus.gif',
    frameWidth: 320,
    frameHeight: 320,
    frameCount: 60,
    frameDurationMs: 90,
    handoffFileName: 'Kelivo lavender lotus matched size.gif',
    sha256: '2175ea113db12f2d22121e3b804514fd27cff9603f972d88f69522d4d551ddd2',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.coralBlossom: VoiceAvatarSpec(
    id: VoiceAvatarId.coralBlossom,
    displayName: 'Coral Blossom',
    assetPath: 'assets/avatars/coral_blossom.gif',
    frameWidth: 320,
    frameHeight: 320,
    frameCount: 72,
    frameDurationMs: 70,
    handoffFileName: 'Kelivo coral blossom matched size.gif',
    sha256: '8b198ef08dbd3a644520037c640ffd9444a835ac49effeb545ee91675e0396af',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.earth: VoiceAvatarSpec(
    id: VoiceAvatarId.earth,
    displayName: 'Earth',
    assetPath: 'assets/avatars/earth.gif',
    frameWidth: 256,
    frameHeight: 256,
    frameCount: 640,
    frameDurationMs: 200,
    handoffFileName: 'Kelivo Earth distinct city lights.gif',
    sha256: 'c21b3655a3e87a657a55ecfb55e52c2bb0928c825ff281a7a8410e38bc70100f',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.sun: VoiceAvatarSpec(
    id: VoiceAvatarId.sun,
    displayName: 'Sun',
    assetPath: 'assets/avatars/sun.gif',
    frameWidth: 360,
    frameHeight: 360,
    frameCount: 64,
    frameDurationMs: 60,
    handoffFileName: 'Kelivo Sun diffuse glow lower breaking flares.gif',
    sha256: 'ee33ea30800147a483d294030f6569b1a6cf1af47c7eec0246a00ecb7a7baef8',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.galaxy: VoiceAvatarSpec(
    id: VoiceAvatarId.galaxy,
    displayName: 'Galaxy',
    assetPath: 'assets/avatars/galaxy.gif',
    frameWidth: 320,
    frameHeight: 320,
    frameCount: 128,
    frameDurationMs: 180,
    handoffFileName: 'Kelivo tilted galaxy slow pulse.gif',
    sha256: '79b7d511dce8a2d03dfb88481be706f74a453a689e047ed890af7a5130852129',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.plasmaGlobe: VoiceAvatarSpec(
    id: VoiceAvatarId.plasmaGlobe,
    displayName: 'Plasma Globe',
    assetPath: 'assets/avatars/plasma_globe.gif',
    frameWidth: 330,
    frameHeight: 330,
    frameCount: 80,
    frameDurationMs: 80,
    handoffFileName: 'Kelivo plasma globe rim glow and core pulse.gif',
    sha256: 'ab727fab927e95f1ed6274e1a5304dd27a9aeb361f93ffff00096a8c682f92a9',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.lavaLamp: VoiceAvatarSpec(
    id: VoiceAvatarId.lavaLamp,
    displayName: 'Lava Lamp',
    assetPath: 'assets/avatars/lava_lamp.gif',
    frameWidth: 240,
    frameHeight: 360,
    frameCount: 180,
    frameDurationMs: 200,
    handoffFileName: 'Kelivo lava lamp adaptive slim frame.gif',
    sha256: 'ae945bf1bed39a060ac356a6ea5e0798788b83dfcbc523350a31b9829f99086c',
    licenseNote: _kelivoLicense,
  ),
  VoiceAvatarId.robot: VoiceAvatarSpec(
    id: VoiceAvatarId.robot,
    displayName: 'Robot',
    assetPath: '',
    frameWidth: 320,
    frameHeight: 320,
    // Procedural: one static logical frame; motion is driven by the live
    // modulation clock, not by GIF frame stepping.
    frameCount: 1,
    frameDurationMs: 1000,
    handoffFileName: '',
    sha256: '',
    licenseNote: _robotLicense,
    isProcedural: true,
  ),
};

/// Returns the asset/behavior spec for [id].
VoiceAvatarSpec voiceAvatarSpec(VoiceAvatarId id) {
  final spec = _registry[id];
  assert(spec != null, 'Missing VoiceAvatarSpec for $id');
  return spec!;
}

/// All ten selectable avatars in display order (the nine approved GIF
/// avatars, followed by the original procedural robot).
List<VoiceAvatarSpec> get allVoiceAvatarSpecs =>
    List<VoiceAvatarSpec>.unmodifiable(_registry.values);

/// The nine owner-approved GIF avatars in display order.
List<VoiceAvatarSpec> get allGifVoiceAvatarSpecs =>
    List<VoiceAvatarSpec>.unmodifiable(
      _registry.values.where((spec) => spec.hasGifAsset),
    );

/// Resolves a persisted name (from [VoiceAvatarId.name]) or display name.
/// Returns `null` when the value is missing or unrecognized.
VoiceAvatarId? tryParseVoiceAvatarId(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  for (final value in VoiceAvatarId.values) {
    if (value.name == raw) return value;
  }
  for (final spec in allVoiceAvatarSpecs) {
    if (spec.displayName.toLowerCase() == raw.toLowerCase()) return spec.id;
  }
  return null;
}
