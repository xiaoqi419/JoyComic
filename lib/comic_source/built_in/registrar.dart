/// 内置源注册入口。
///
/// 在 app 启动早期、源初始化之前调用 [registerBuiltInSources]，通过
/// [SourceRegistry] 注册所有原生适配器，并保留对 [ComicSource.builtInMap] 的兼容。
library;

import '../source_registry.dart';
import 'native_adapters.dart';

/// 登记所有内置源适配器。必须在 [ComicSource.init] 之前调用。
void registerBuiltInSources() {
  SourceRegistry.registerAdapter(const PicacgSourceAdapter());
  SourceRegistry.registerAdapter(const JmSourceAdapter());
  SourceRegistry.registerAdapter(const HtmangaSourceAdapter());
  SourceRegistry.registerAdapter(const HitomiSourceAdapter());
  SourceRegistry.registerAdapter(const EhSourceAdapter());
  SourceRegistry.registerAdapter(const NhentaiSourceAdapter());
}

/// 默认启用的内置源 key 列表。
const defaultEnabledSources = <String>{
  'picacg',
  'jm',
  'htmanga',
  'hitomi',
  'eh',
  'nhentai',
};
