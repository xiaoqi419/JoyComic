/// 应用全局设置与数据目录管理。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../comic_source/built_in/registrar.dart';
import '../comic_source/comic_source.dart';
import 'preferences_store.dart';
import 'reader_config.dart';

class AppData {
  AppData._create();
  static final AppData instance = AppData._create();

  static const _themeModeKey = 'themeMode';
  static const _legacyDarkModeKey = 'enableDarkMode';
  static const _homeDefaultSourceKey = 'homeDefaultSource';
  static const _autoCheckInKey = 'autoCheckIn';
  static const _lastCheckInDateKey = 'lastCheckInDate';
  static const _cacheLimitMbKey = 'cacheLimitMb';
  static const _privacyBlurKey = 'privacyBlurOnBackground';
  static const _appLockPinHashKey = 'appLockPinHash';

  late SharedPreferences prefs;
  late PreferencesStore _preferenceStore;
  late String dataPath;
  bool _storeReady = false;
  ThemeMode _themeMode = ThemeMode.system;
  String _homeDefaultSource = 'jm';
  bool _autoCheckIn = true;
  String? _lastCheckInDate;
  int _cacheLimitMb = 1024;
  bool _privacyBlurOnBackground = false;
  String? _appLockPinHash;

  /// 当前主题及其持久化成功后的变更通知。
  final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier<ThemeMode>(
    ThemeMode.system,
  );

  /// 首页默认展示源及其变更通知（默认 `jm`）。
  final ValueNotifier<String> homeSourceNotifier = ValueNotifier<String>('jm');

  /// 隐私保护设置变更通知（切后台遮罩 / 应用锁）。
  final ValueNotifier<int> privacyNotifier = ValueNotifier<int>(0);

  Set<String> get enabledSources =>
      (prefs.getStringList('enabledSources') ?? defaultEnabledSources.toList())
          .toSet();
  set enabledSources(Set<String> v) =>
      prefs.setStringList('enabledSources', v.toList());

  bool get enableDynamicColor => prefs.getBool('enableDynamicColor') ?? true;
  set enableDynamicColor(bool v) => prefs.setBool('enableDynamicColor', v);

  ThemeMode get themeMode => _themeMode;
  SharedPreferences? get prefsOrNull => _storeReady ? prefs : null;
  String get homeDefaultSource => _homeDefaultSource;
  bool get autoCheckIn => _autoCheckIn;
  bool get checkedInToday => _lastCheckInDate == _todayStamp();
  int get cacheLimitMb => _cacheLimitMb;
  bool get privacyBlurOnBackground => _privacyBlurOnBackground;
  bool get hasAppLockPin => (_appLockPinHash ?? '').isNotEmpty;

  static String _hashPin(String pin) =>
      sha256.convert(utf8.encode('joycomic_pin_v1:${pin.trim()}')).toString();

  Future<bool> setPrivacyBlurOnBackground(bool value) async {
    if (_storeReady) {
      final persisted = await _safeWrite(
        () => _preferenceStore.setBool(_privacyBlurKey, value),
      );
      if (!persisted) return false;
    }
    _privacyBlurOnBackground = value;
    privacyNotifier.value++;
    return true;
  }

  /// Sets or clears (`null`/empty) the SHA-256 hashed in-app lock PIN.
  Future<bool> setAppLockPin(String? pin) async {
    final clean = (pin ?? '').trim();
    if (clean.isEmpty) {
      if (_storeReady) {
        final persisted = await _safeWrite(
          () => _preferenceStore.remove(_appLockPinHashKey),
        );
        if (!persisted) return false;
      }
      _appLockPinHash = null;
      privacyNotifier.value++;
      return true;
    }
    final digest = _hashPin(clean);
    if (_storeReady) {
      final persisted = await _safeWrite(
        () => _preferenceStore.setString(_appLockPinHashKey, digest),
      );
      if (!persisted) return false;
    }
    _appLockPinHash = digest;
    privacyNotifier.value++;
    return true;
  }

  bool verifyAppLockPin(String pin) {
    final stored = _appLockPinHash;
    if (stored == null || stored.isEmpty) return true;
    return _hashPin(pin) == stored;
  }

  /// Persists cache auto-cleanup limit in MB (`0` disables auto-pruning).
  Future<bool> setCacheLimitMb(int megabytes) async {
    final normalized = megabytes < 0 ? 0 : megabytes;
    if (_storeReady) {
      final persisted = await _safeWrite(
        () => _preferenceStore.setInt(_cacheLimitMbKey, normalized),
      );
      if (!persisted) return false;
    }
    _cacheLimitMb = normalized;
    return true;
  }

  /// Persists [sourceKey] (e.g. `'jm'`, `'picacg'`, or `'all'`) and notifies listeners.
  Future<bool> setHomeDefaultSource(String sourceKey) async {
    final normalized = sourceKey.trim().isEmpty ? 'jm' : sourceKey.trim();
    if (_storeReady) {
      final persisted = await _safeWrite(
        () => _preferenceStore.setString(_homeDefaultSourceKey, normalized),
      );
      if (!persisted) return false;
    }
    _homeDefaultSource = normalized;
    homeSourceNotifier.value = normalized;
    return true;
  }

  /// Persists whether daily auto check-in is enabled.
  Future<bool> setAutoCheckIn(bool value) async {
    if (_storeReady) {
      final persisted = await _safeWrite(
        () => _preferenceStore.setBool(_autoCheckInKey, value),
      );
      if (!persisted) return false;
    }
    _autoCheckIn = value;
    return true;
  }

  /// Marks today's check-in date as completed.
  Future<bool> markCheckedInToday() async {
    final stamp = _todayStamp();
    if (_storeReady) {
      final persisted = await _safeWrite(
        () => _preferenceStore.setString(_lastCheckInDateKey, stamp),
      );
      if (!persisted) return false;
    }
    _lastCheckInDate = stamp;
    return true;
  }

  /// Persists [mode] before publishing it to listeners.
  Future<bool> setThemeMode(ThemeMode mode) async {
    final persisted = await _safeWrite(
      () => _preferenceStore.setString(_themeModeKey, mode.name),
    );
    if (!persisted) return false;
    _setRuntimeThemeMode(mode);
    return true;
  }

  /// 旧布尔读取接口兼容层；system 在布尔语义下视为非强制深色。
  bool get enableDarkMode => themeMode == ThemeMode.dark;

  /// 旧布尔写入语义的异步兼容入口。
  Future<bool> setDarkMode(bool value) =>
      setThemeMode(value ? ThemeMode.dark : ThemeMode.light);

  Future<void> init({PreferencesStore? preferenceStore}) async {
    prefs = await SharedPreferences.getInstance();
    _preferenceStore = preferenceStore ?? SharedPreferencesStore(prefs);
    _storeReady = true;
    await _restoreThemeMode();
    _restoreUserPreferences();
    final dir = await getApplicationSupportDirectory();
    dataPath = dir.path;
    ComicSource.dataPathProvider = () => dataPath;
    ReaderConf.instance.inject(prefs);
  }

  void _restoreUserPreferences() {
    final savedSource = _preferenceStore.getString(_homeDefaultSourceKey);
    _homeDefaultSource =
        (savedSource == null || savedSource.trim().isEmpty) ? 'jm' : savedSource;
    homeSourceNotifier.value = _homeDefaultSource;
    _autoCheckIn = _preferenceStore.getBool(_autoCheckInKey) ?? true;
    _lastCheckInDate = _preferenceStore.getString(_lastCheckInDateKey);
    _cacheLimitMb = _preferenceStore.getInt(_cacheLimitMbKey) ?? 1024;
    _privacyBlurOnBackground = _preferenceStore.getBool(_privacyBlurKey) ?? false;
    _appLockPinHash = _preferenceStore.getString(_appLockPinHashKey);
  }

  static String _todayStamp() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  Future<void> _restoreThemeMode() async {
    ThemeMode mode;
    if (_preferenceStore.containsKey(_themeModeKey)) {
      mode = _modeFromName(_preferenceStore.getString(_themeModeKey));
    } else if (_preferenceStore.containsKey(_legacyDarkModeKey)) {
      mode = _preferenceStore.getBool(_legacyDarkModeKey) == true
          ? ThemeMode.dark
          : ThemeMode.light;
      final migrated = await _safeWrite(
        () => _preferenceStore.setString(_themeModeKey, mode.name),
      );
      if (migrated) {
        await _safeWrite(() => _preferenceStore.remove(_legacyDarkModeKey));
      }
    } else {
      mode = ThemeMode.system;
    }
    _setRuntimeThemeMode(mode);
  }

  ThemeMode _modeFromName(String? name) => ThemeMode.values.firstWhere(
    (mode) => mode.name == name,
    orElse: () => ThemeMode.system,
  );

  void _setRuntimeThemeMode(ThemeMode mode) {
    _themeMode = mode;
    themeNotifier.value = mode;
  }

  Future<bool> _safeWrite(Future<bool> Function() write) async {
    try {
      return await write();
    } catch (_) {
      return false;
    }
  }
}
