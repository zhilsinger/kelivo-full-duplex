import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/database/business_preferences.dart';
import 'voice_avatar_assets.dart';
import 'voice_avatar_id.dart';

/// Storage boundary for the selected avatar.
abstract class VoiceAvatarSelectionStorage {
  Future<String?> read();
  Future<void> write(String value);
}

/// Persists the selection as a small string in [SharedPreferences].
class SharedPreferencesVoiceAvatarSelectionStorage
    implements VoiceAvatarSelectionStorage {
  const SharedPreferencesVoiceAvatarSelectionStorage({
    this.prefsKey = VoiceAvatarStore.prefsKey,
  });

  final String prefsKey;

  @override
  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(prefsKey);
  }

  @override
  Future<void> write(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, value);
  }
}

/// Persists the selection in the app's business-preferences store.
///
/// This is the production storage used by `SettingsProvider`: the selected
/// avatar lives under [VoiceAvatarStore.prefsKey] (`voice_avatar_v1`) in
/// `BusinessPreferences` alongside the other voice UI preferences, so the
/// full-screen call, the minimized bar, the settings section and
/// [VoiceAvatarPicker] all share one stored value.
class BusinessPreferencesVoiceAvatarSelectionStorage
    implements VoiceAvatarSelectionStorage {
  const BusinessPreferencesVoiceAvatarSelectionStorage(this.preferences);

  final BusinessPreferences preferences;

  @override
  Future<String?> read() async =>
      preferences.getString(VoiceAvatarStore.prefsKey);

  @override
  Future<void> write(String value) async {
    await preferences.setString(VoiceAvatarStore.prefsKey, value);
  }
}

/// Selected voice avatar shared by the full-screen and minimized layouts.
///
/// Defaults to [VoiceAvatarId.kelivo]. Missing, invalid, or unreadable
/// persisted values fall back to Kelivo; selections persist under
/// [prefsKey] as the [VoiceAvatarId.name]. Use with `ChangeNotifierProvider`
/// or [VoiceAvatarScope].
class VoiceAvatarStore extends ChangeNotifier {
  VoiceAvatarStore({
    VoiceAvatarSelectionStorage? storage,
    VoiceAvatarId initial = defaultAvatar,
  }) : _storage =
           storage ?? const SharedPreferencesVoiceAvatarSelectionStorage(),
       _selected = initial;

  static const String prefsKey = 'voice_avatar_v1';
  static const VoiceAvatarId defaultAvatar = VoiceAvatarId.kelivo;

  final VoiceAvatarSelectionStorage _storage;
  VoiceAvatarId _selected;
  bool _loaded = false;
  bool _disposed = false;
  bool _selectionTouched = false;
  Future<void>? _loadFuture;

  /// Currently selected avatar.
  VoiceAvatarId get selected => _selected;

  /// Whether persisted state has been loaded at least once.
  bool get isLoaded => _loaded;

  /// Loads the persisted selection. Safe to call more than once.
  Future<void> load() => _loadFuture ??= _load();

  Future<void> _load() async {
    final previous = _selected;
    try {
      final raw = await _storage.read();
      final parsed = tryParseVoiceAvatarId(raw);
      // A selection made while the read was in flight wins over stored state.
      if (parsed != null && !_selectionTouched) _selected = parsed;
    } catch (error) {
      debugPrint('VoiceAvatarStore: failed to read selection: $error');
    }
    _loaded = true;
    if (!_disposed && _selected != previous) notifyListeners();
  }

  /// Restores [id] in memory without writing it back to storage.
  ///
  /// Used when cloning a provider snapshot; the persisted value is left as is.
  void seed(VoiceAvatarId id) {
    if (_disposed) return;
    _loaded = true;
    if (_selected == id) return;
    _selected = id;
    notifyListeners();
  }

  /// Selects [id], notifies listeners, and persists it.
  Future<void> select(VoiceAvatarId id) async {
    if (_disposed) return;
    final changed = id != _selected;
    _selectionTouched = true;
    _selected = id;
    _loaded = true;
    if (changed) notifyListeners();
    try {
      await _storage.write(id.name);
    } catch (error) {
      debugPrint('VoiceAvatarStore: failed to persist selection: $error');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Inherited provider for [VoiceAvatarStore]; an alternative to
/// `ChangeNotifierProvider<VoiceAvatarStore>` for subtrees that should not
/// depend on the Provider package.
class VoiceAvatarScope extends InheritedNotifier<VoiceAvatarStore> {
  const VoiceAvatarScope({
    super.key,
    required VoiceAvatarStore store,
    required super.child,
  }) : super(notifier: store);

  /// Returns the nearest store and rebuilds the caller on selection changes.
  static VoiceAvatarStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceAvatarScope>()?.notifier;

  /// Returns the nearest store or throws a descriptive error.
  static VoiceAvatarStore of(BuildContext context) {
    final store = maybeOf(context);
    if (store == null) {
      throw FlutterError.fromParts(<DiagnosticsNode>[
        ErrorSummary('No VoiceAvatarScope found in context'),
        ErrorDescription(
          'Wrap the voice page (or the app) with a ChangeNotifierProvider'
          '<VoiceAvatarStore> or a VoiceAvatarScope so the full-screen and '
          'minimized layouts share one selected avatar.',
        ),
      ]);
    }
    return store;
  }
}
