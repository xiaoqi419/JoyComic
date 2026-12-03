/// Central plugin registry bridging native and rule-based comic adapters.
library;

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../foundation/log.dart';
import 'comic_source.dart';
import 'rule_engine/declarative_rule_source.dart';
import 'source_adapter.dart';

/// Holds all registered [ComicSourceAdapter] plugins and manages runtime rule persistence.
class SourceRegistry {
  SourceRegistry._();

  static const String prefsKey = 'customRuleSources';

  static final Map<String, ComicSourceAdapter> _adapters =
      <String, ComicSourceAdapter>{};
  static final Map<String, String> _ruleJsonByKey = <String, String>{};

  static List<SourceDescriptor> get allDescriptors => _adapters.values
      .map((adapter) => adapter.descriptor)
      .toList(growable: false);

  static ComicSourceAdapter? findAdapter(String key) => _adapters[key];

  static SourceDescriptor? findDescriptor(String key) =>
      _adapters[key]?.descriptor;

  /// Register an adapter plugin and expose its builder via [ComicSource.builtInMap].
  static void registerAdapter(ComicSourceAdapter adapter) {
    final key = adapter.descriptor.key.trim();
    if (key.isEmpty) {
      throw ArgumentError('Adapter key must not be empty');
    }
    adapter.registerTransformers();
    _adapters[key] = adapter;
    ComicSource.builtInMap[key] = adapter.buildSource;
  }

  /// Remove a registered adapter by [key].
  static void unregisterAdapter(String key) {
    _adapters.remove(key);
    _ruleJsonByKey.remove(key);
    ComicSource.builtInMap.remove(key);
  }

  /// Parse, register, and optionally persist a JSON declarative rule source.
  static Future<ComicSourceRule> registerRuleJson(
    String rawJson, {
    SharedPreferences? prefs,
    Dio? dio,
  }) async {
    final rule = ComicSourceRule.fromJsonString(rawJson);
    final existing = _adapters[rule.key];
    if (existing != null && !existing.descriptor.removable) {
      throw StateError('无法覆盖内置原生适配器：${rule.key}');
    }

    registerAdapter(DeclarativeRuleSourceAdapter(rule, dio: dio));
    _ruleJsonByKey[rule.key] = rule.toJsonString();
    if (prefs != null) {
      final persisted = await prefs.setStringList(
        prefsKey,
        _ruleJsonByKey.values.toList(growable: false),
      );
      if (!persisted) {
        throw StateError('规则源持久化写入失败：${rule.key}');
      }
    }
    return rule;
  }

  /// Remove a custom rule source and update [prefs]. Native adapters cannot be removed.
  static Future<void> removeRuleSource(
    String key, {
    SharedPreferences? prefs,
  }) async {
    final existing = _adapters[key];
    if (existing != null && !existing.descriptor.removable) {
      throw StateError('内置原生适配器不可删除：$key');
    }
    unregisterAdapter(key);
    if (prefs != null) {
      await prefs.setStringList(
        prefsKey,
        _ruleJsonByKey.values.toList(growable: false),
      );
    }
  }

  /// Restore persisted custom JSON rule sources at app startup.
  static Future<void> loadPersistedRules(
    SharedPreferences prefs, {
    Dio? dio,
  }) async {
    final rawRules = prefs.getStringList(prefsKey);
    if (rawRules == null || rawRules.isEmpty) return;

    for (final raw in rawRules) {
      try {
        await registerRuleJson(raw, dio: dio);
      } catch (error) {
        Log.w('SourceRegistry 跳过无效规则源配置', error: error);
      }
    }
  }

  /// Reset adapters and builders (intended for isolated unit tests).
  static void clearForTest() {
    _adapters.clear();
    _ruleJsonByKey.clear();
    ComicSource.builtInMap.clear();
  }
}
