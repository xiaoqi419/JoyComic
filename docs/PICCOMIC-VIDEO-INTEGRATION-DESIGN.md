# Piccomic（哔咔动漫 MacCMS）视频源接入设计文档

> **状态**：已拍板待实施（对应确认方案：默认展示全部 + 全部分类、`video_history` 一并接入、`media_kit` 播放器）  
> **基准代码提交**：`bb1d124` (`main`)  
> **参考依据**：`docs/PICACG-REVERSE-ENGINEERING.md`（第 9 节、第 12 节）、`docs/VIDEO-SOURCE-INTEGRATION.md`

---

## 一、背景与目标

### 1.1 逆向核心发现摘要

根据 [PICACG-REVERSE-ENGINEERING.md](./PICACG-REVERSE-ENGINEERING.md) 对哔咔安卓/iOS 客户端的逆向与实测，哔咔内嵌的线上动漫模块采用标准 **MacCMS v10 JSON 接口**，与哔咔漫画主站 API（`picaapi.picacomic.com`）完全解耦：

| 维度 | 禁漫（当前已接入 `JmNetwork`） | 哔咔动漫（MacCMS） |
| --- | --- | --- |
| 协议入口 | `JmNetwork.getVideos` / `getVideoDetail` | `https://{macapi1.com \| macapi2.com \| macapi3.top}/maccms/json/baofeng/` |
| 内容体量 | ~5,489 条（`movie`/`cos`/`video`/`dirt`） | **175,059 条（8,753 页，48 个两级分类）** |
| 鉴权与签名 | AVS Cookie + `md5(ts + secret)` | **零鉴权、零签名** |
| 响应加密 | AES-256-ECB + Base64（`convertData`） | **明文 JSON** |
| 播放地址 | HLS，通常带短期 `e`/`st` 时效签名 | **静态标准 HLS `.m3u8`（实测无 `EXT-X-KEY` 加密、无时效过期）** |
| 剧集形态 | 单片单源（+ `relatedVideos`） | **多线路（`vod_play_from`）× 多集数（`vod_play_url`）** |

### 1.2 设计目标

1. **双源共存，零破坏向后兼容**：保留现有 JM 影视全部行为与 `/video/player/:id` 旧参数路由。
2. **复用现有基础设施**：直接复用 `HostHealthTracker`、`runWithEndpointFailover`、`SourceDomainRegistry`（[domain_discovery.dart](../lib/comic_source/domain_discovery.dart)）、`attachResilientDns`（[doh_resolver.dart](../lib/network/doh_resolver.dart)）与 `hls_quality.dart` + `video_player`。
3. **补齐多线路与多集数体验**：解决 JM 单集播放器没有的「线路切换 + 选集列表 + 连播/进度衔接」问题。
4. **演进兼容性**：接口抽象向 [VIDEO-SOURCE-INTEGRATION.md](./VIDEO-SOURCE-INTEGRATION.md) 的 `VideoSourceAdapter` / `PlainHlsPlayback` 对齐，为后续接入加密 HLS 源留出接口。

---

## 二、协议契约与已知陷阱

### 2.1 三域名基址与路由参数

- **候选基址列表**：
  1. `https://macapi1.com/maccms/json/baofeng/`
  2. `https://macapi2.com/maccms/json/baofeng/`
  3. `https://macapi3.top/maccms/json/baofeng/`
- 原版客户端仅硬编码使用 `get(0)` 并定义了未启用的轮换计数器；JoyComic 接入时应将这 3 个入口全部交给 `SourceDomainRegistry.instance.apiHealth('picacg_video')` + `runWithEndpointFailover`，实现成功提升优先级、失败指数冷却（10s -> 60s）与 DoH 域名容灾。

### 2.2 接口动作与查询参数

MacCMS v10 统一向基址根路径（`""` / `"."`）发送 `GET` 请求，以 `ac` 区分模式：

| 参数 | 说明 | 常用取值 / 示例 |
| --- | --- | --- |
| `ac` | **必填**，操作类型 | `list`（含 `class` 分类列表与摘要）/ `videolist`（含完整字段分页）/ `detail`（按 `ids` 查详情） |
| `t` | 分类 ID | 整数或数字字符串，如 `"32"`；空或 `0` 表示全部分类 |
| `pg` | 页码 | 从 `1` 开始，每页固定 `20` 条（`limit: 20`） |
| `wd` | 搜索关键词 | URL 查询参数自动编码 |
| `ids` | 内容 ID | 单条 `"170864"` 或逗号分隔 `"1,2,3"` |
| `h` / `by` / `sort` | 时效与排序扩展 | `h=24`（24 小时内更新）、`by=time`、`sort=desc` |
| `area` / `year` / `lang` / `letter` | 筛选扩展 | `"美国"` / `"2026"` / `"英语"` / `"D"` |

> **关键优化**：首屏与分页可使用 `?ac=list&pg={page}&t={typeId}&wd={keyword}`（单次返回同时携带 `list`、`total`、`pagecount` 和 48 个 `class` 分类），进入详情播放再请求 `?ac=detail&ids={vodId}` 获取完整 `vod_play_from` 与 `vod_play_url`。

### 2.3 逆向踩坑点（实现必须规避）

1. **分类字段名为 `class` 而非 `categories`**：
   原安卓客户端反编译显示 `MacCmsResponse` 声明了 `categories` 导致读取为空；实测服务端 JSON 顶级键为 `"class"`，元素结构为 `{"type_id": "32", "type_id_1": 30, "type_name": "欧美剧"}`（`type_id` 与 `type_id_1` 可能是 `int` 或 `String`，需统一用 `jsonString` / `jsonInt` 兼容解析）。
2. **自定义扩展字段**：
   响应除标准 `vod_*` 字段外，可能包含 `work_id`、`work_revision`、`detail`（如 `{"kind": "movies_work", "id": ...}`）及 `group_key`，解析模型须忽略未知字段而不能严格失败。
3. **列表脏数据单条容错**：
   沿用 [jm_network.dart](../lib/network/jm/jm_network.dart) `getVideos` 已落地的策略：跳过单条非 `Map` 或 `vod_id` 与 `vod_name` 同时为空的记录；仅当 `rawList` 非空且全部条目无效时才返回解析失败。
4. **三级播放地址解析规则**：
   必须完整还原逆向实测的 3 级解析（并设为纯函数便于高覆盖单测）：
   - **Level 1（多线路配对）**：`vod_play_from.split('$$$')` 与 `vod_play_url.split('$$$')` 按索引对齐。
   - **Level 2（单线路拆集）**：每段 URL 字符串按 `#` 拆成片段，忽略空白片段后按第一个 `$` 拆为 `(label, url)`：
     - 存在 `$` 且右侧 URL 非空：`name = left.trim().isEmpty ? '第N集' : left.trim()`，`url = normalize(right)`；
     - 无 `$`（格式 B，只有 URL）：若包含 `.` 且以 `http` 或 `//` 开头，自动编号 `第${episodes.length + 1}集`；
     - 若 `url.startsWith('//')`，统一补全为 `'https:$url'`，再校验必须为合法公网 `http`/`https` URI。
   - **Level 3（线路名缺失兜底）**：若 `vod_play_from` 拆分后为空但 `vod_play_url` 拆出了有效集数，降级生成名称为 `"默认线路"` 的单条线路；若 `froms.length < urls.length`，超出的线路按 `"线路${index + 1}"` 命名。

---

## 三、架构设计与代码落点

### 3.1 方案对比与选型

| 方案 | 做法 | 优点 | 缺点 |
| --- | --- | --- | --- |
| **方案 A：页面内按 `if (source == 'picacg')` 分支** | 直接在 `VideoPage` / `VideoPlayerPage` 内部判断源 key，各自调 `JmNetwork` 与 `MacCmsVideoNetwork` | 改动文件最少 | `VideoPlayerPage` 本身已超过 1,700 行，继续塞入多源逻辑与选集状态会导致耦合严重，未来接入其他视频源难以复用 |
| **方案 B（推荐）：轻量统一契约 + 渐进适配器** | 定义轻量 `VideoSourceCatalog` / `UnifiedVideoItem` / `UnifiedVideoDetail`（支持多线路 `VideoPlayLine` 与多集数 `VideoPlayEpisode`），JM 与 PicACG MacCMS 分别提供适配器，**`JmVideoItem` / `JmVideoDetail` 对外 API 完全保留** | 解耦 UI 与具体协议；与 [VIDEO-SOURCE-INTEGRATION.md](./VIDEO-SOURCE-INTEGRATION.md) 规范一致；不破坏已有全部 JM 测试 | 比方案 A 多约 2 个轻薄抽象文件 |

**结论**：采用 **方案 B**。现有 `JmVideoItem`、`JmVideoDetail` 及 `VideoPage(loader: ...)`、`VideoPlayerPage(loader: ...)` 的测试构造函数签名保持不变，新路径通过统一适配器/可选参数平滑接入。

### 3.2 模块与文件规划

```
lib/
├── network/
│   ├── video/
│   │   └── video_source_models.dart      # [新增] 统一视频域模型（VideoSourceType / VideoPlayLine / VideoPlayEpisode / UnifiedVideoItem / UnifiedVideoDetail）
│   ├── maccms/
│   │   ├── maccms_video_models.dart      # [新增] MacCMS 响应 DTO + parseMacCmsPlayLines 三级纯解析器
│   │   └── maccms_video_network.dart     # [新增] 单例 Dio + 三域名 failover + 分类缓存 + getVideos / getVideoDetail
│   └── jm/
│       └── jm_video_adapter.dart         # [新增] 将 JmNetwork / JmVideoDetail 映射为统一模型（单线路单集）
└── views/
    └── video/
        ├── video_page.dart               # [改造] 顶部源切换（禁漫 / 哔咔动漫）、MacCMS 分类筛选条、双源搜索与分页
        ├── video_player_page.dart        # [改造] 支持多线路切换、多集数列表与切集播放、统一公网 HLS 安全校验
        └── widgets/
            └── video_episode_sheet.dart  # [新增] 线路胶囊 + 选集网格组件（保持 video_player_page.dart 体积可控）
```

### 3.3 `MacCmsVideoNetwork` 网络层设计

参考 [picacg_network.dart](../lib/network/picacg/picacg_network.dart) 已重构完成的模式：

1. **单一可复用 `Dio` 实例**：
   - 默认构造复用单个 `_sharedDio`（`connectTimeout: 6s`, `receiveTimeout: 12s`, `sendTimeout: 8s`, `responseType: ResponseType.plain`），挂载一次 `attachResilientDns(dio, resolver: _dnsResolver)`；
   - 支持注入 `dioFactory`（或测试 `HttpClientAdapter`）与 `DomainDnsResolver` 便于单元测试域名切换。
2. **三域名故障转移与分类缓存**：
   - `SourceDomainRegistry.instance.apiHealth('picacg_video')` 管理 `macapi1.com` / `macapi2.com` / `macapi3.top`；
   - 通过 `runWithEndpointFailover` 发起请求：
     - HTTP 200 且可解析 JSON Map 且包含 `list`（即使业务 `code == 1` 或空列表）视为 `FailoverAttempt.success`（空列表不触发无效换域）；
     - HTTP >= 500、超时、`DioException` 或 JSON 根结构非法视为 `FailoverAttempt.transportFailure`，触发冷却并自动切换下一个域名。
   - 内存中缓存最近一次 `ac=list` 拿到的 48 个 `MacCmsCategory`（避免切换搜索词时丢失分类树），并按 `(type_id_1 == 0 || 无父节点)` 与 `type_id_1` 组装一级/二级分类映射。

### 3.4 路由与参数契约（[main.dart](../lib/main.dart)）

保持既有路径，扩展可选查询参数：

- `GET /video?source=jm|picacg`：默认保持 `jm`（或读取上次选择的视频源偏好），支持直达指定源。
- `GET /video/player/:id`：
  - 新增 query 参数：
    - `source`：`jm`（默认，向后兼容无 `source` 参数的历史调用）或 `picacg`；
    - `line`：初始线路索引（默认 `0`）；
    - `ep`：初始集数索引（默认 `0`）；
  - 保留原有 `videoType`、`title`、`backlink` 参数。

---

## 四、播放链路与安全边界设计

### 4.1 播放器选型结论（已确认：`media_kit` + 现代定制 HUD）

结合当前工程 [pubspec.yaml](../pubspec.yaml) 与现有 [video_player_page.dart](../lib/views/video/video_player_page.dart) 交互现状（此前仅有暂停/进度/全屏 3 个基础控件），经评估并确认采用 **`media_kit` + `media_kit_video` + `media_kit_libs_video`** 作为新的主播放器内核，并保留 `video_player` 既有辅助函数与测试注入钩子（`directPlayerBuilder`）以兼容历史单测：

1. **解码与线路兼容性**：底层基于 `libmpv`（iOS 走 VideoToolbox 硬解，Android 走 MediaCodec），对 MacCMS 第三方线路中偶发的非标准 TS/fMP4、复杂重定向和异常音频轨兼容性更强。
2. **自研现代交互 HUD（`MediaKitVideoPlayer`）**：
   - 上下渐变控制栏（单击显隐、播放态 3.5 秒自动隐藏）；
   - 双击左/右 `-10s` / `+10s` 瞬时提示、双击中间播放/暂停、长按 `2.0x` 临时倍速胶囊、横向拖拽定位预览；
   - 缓冲进度与 `mm:ss / mm:ss` 时间标签、倍速切换（`0.5x ~ 2.0x`）、填充模式（适应/铺满/拉伸）、全屏锁屏与下一集联动。
3. **三段式兜底不退化**：
   - 主链路：`MediaKitVideoPlayer`（HLS + [hls_quality.dart](../lib/views/video/hls_quality.dart) 多码率切换）；
   - 降级链：内嵌 HLS `WKWebView` 兜底 / 外部浏览器打开（均经过公网 URI 校验）。

### 4.2 URL 安全校验与时效重试差异化

检查 [video_player_page.dart](../lib/views/video/video_player_page.dart) 第 1697–1729 行：当前 `isJmPlaybackRemoteUriAllowed` 针对 `isTrustedJmPlaybackHost`（`18comic.vip`、`jmBuiltInDomains` 等）直接放行，其余域名走 `isResolvedPublicHttpUri`（DNS 解析确认非私网/回环/保留 IP）。

接入 PicACG MacCMS 后需要注意两点差异：

1. **CDN 域名非 JM 白名单**：实测样例为 `v.fengbao14.com`，聚合站还可能返回更多第三方 m3u8 节点域名。应抽象通用函数 `isPlaybackRemoteUriAllowed(Uri uri, {bool trustJmHosts = false, RemoteVideoUriChecker? dnsChecker})`：
   - 始终强制执行 `isPublicRemoteHttpUri(uri)`（拒绝 `file:`/`javascript:`/`localhost`/`127.0.0.1`/`.local` 私网字面量）；
   - 当 `source == 'picacg'` 时**不跳过** DNS 公网校验（防止恶意聚合源返回内网 SSRF 地址），并在真机网络 DNS 抖动时提示「解析节点失败，可切换线路重试」；
   - 在 `WKWebView` 兜底路径中，同样校验目标 URL 与子帧导航，**绝不复用 JM 专属的 `isTrustedJmPageUri` 逻辑**，因为 MacCMS 有直出 `.m3u8` 而非 JM 网页提取流。
2. **禁止 JM 专属的时效重签循环**：
   - JM 的 HLS URL 带一次性 `e`/`st` 签名，失败时 `_retriedSignatureRefresh` 会重新调 `getVideoDetail` 刷新 URL；
   - MacCMS 的 HLS 地址静态无时效，若当前线路播放失败，应直接**提示或自动尝试切换下一条可用线路（`lineIndex + 1`）**，而不是无意义地反复重载同一 `vod_play_url`。

---

## 五、UI/UX 与状态流转

### 5.1 列表页（[video_page.dart](../lib/views/video/video_page.dart)）

1. **顶部源切换胶囊**：
   - 在顶部标题栏（“影视”）下方增加紧凑双源 Segmented 控件：`禁漫` / `哔咔动漫`（可选记住上次选择到 `SharedPreferences`）。
2. **分类筛选区（按源切换）**：
   - 选中 `禁漫`：维持现有 6 个池子标签（全部 / 小电影 / Cosplay / H动漫 / 其他影片 / 精选）及 `jmDirtSubCategories`。
   - 选中 `哔咔动漫`：
     - 第一行展示主分类胶囊：`全部` + 一级大类（由 `class` 中顶级分类构建，如电影/连续剧/综艺/动漫等，从服务端动态解析而非硬编码）；
     - 选中存在子分类的一级大类时，下方展开二级子分类 `ChoiceChip`（复用 `dirt-sub-*` 类似紧凑横向条，选中“欧美剧 `type_id=32`”等立即以 `t=32` 重新拉取第 1 页）。
3. **搜索与分页**：
   - 切换源时重置 `_page = 1`、`_generation++`（防止旧源请求回包覆盖新源列表）并保留或按需触发新源搜索；
   - 复用已在 `bb1d124` 加固的 `_loadMore` 去重、错误 `SnackBar` 与无新增条目止步逻辑。
4. **卡片展示差异**：
   - 16:9 封面统一走 `CachedNetworkImage` / `ComicCover` 容错；
   - 卡片角标/副标题适配：若 `remarks`（如 `更新至第6集` / `HD高清`）非空则显示在左下/右下小徽章，副标题展示 `year · area` 或标签。

### 5.2 播放页（[video_player_page.dart](../lib/views/video/video_player_page.dart)）

1. **状态模型扩展**：
   ```
   _selectedLineIndex (default: widget.initialLineIndex)
   _selectedEpisodeIndex (default: widget.initialEpisodeIndex)
   _loadGeneration (详情加载代际) + _playbackGeneration (切集/切线路代际)
   ```
   - 切换线路时尽量按「同位置索引或同名集数」对齐目标集数，避免从第 6 集切换备用线路后莫名跳回第 1 集；
   - 切换集数或线路时递增 `_playbackGeneration`，清空 `_qualityVariants`、`_selectedQualityUri`、`_failedSources` 与上一集残余报错，重新初始化 `video_player` 并探测新集数 HLS 多码率清单。
2. **多线路与选集 UI**：
   - 仅当 `detail.lines.length > 1` 时展示「播放线路」横向胶囊条（如 `bfzym3u8` / `lzm3u8`）；
   - 当当前线路 `episodes.length > 1` 时在播放器下方渲染「选集」区域（横向紧凑剧集按钮 + >12 集时可展开底部全量选集弹窗 `showModalBottomSheet`）；
   - 当某条线路仅有 1 集且 `lines.length == 1`（例如 JM 视频或单集电影），隐藏线路与选集面板，界面保持与现有 JM 播放页一致的简洁布局。
3. **连续播放**：
   - `video_player` 监听播放结束事件（`position >= duration` 且非加载态），若当前线路存在 `episodeIndex + 1`，支持自动或轻提示切换下一集（提供开关避免误触）。

### 5.3 本地历史与同步规划（Phase 3）

当前 [joy_database.dart](../lib/database/joy_database.dart) 仅包含漫画阅读记录（`read_records`）与收藏表，**尚无视频观看历史表**。建议在 Phase 3 通过 `JoyDatabase` schema 升级新增：

```sql
CREATE TABLE IF NOT EXISTS video_history (
  source_key TEXT NOT NULL,
  video_id TEXT NOT NULL,
  title TEXT NOT NULL DEFAULT '',
  cover_url TEXT NOT NULL DEFAULT '',
  line_index INTEGER NOT NULL DEFAULT 0,
  episode_index INTEGER NOT NULL DEFAULT 0,
  episode_name TEXT NOT NULL DEFAULT '',
  position_ms INTEGER NOT NULL DEFAULT 0,
  duration_ms INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (source_key, video_id)
);
```

- 播放页进入时自动恢复上次观看的 `line_index` / `episode_index` 并 `seekTo(position_ms)`；
- 同步在 [webdav_sync.dart](../lib/foundation/webdav_sync.dart) 增加 `video_history.json` 的导出与导入，并严格保持对无此文件的旧版 WebDAV 备份 100% 向后兼容。

---

## 六、分阶段实施计划与测试矩阵

### 6.1 分阶段交付

| 阶段 | 范围 | 核心交付物 |
| --- | --- | --- |
| **Phase 1：数据层与解析核心** | 纯 Dart 模型与网络容灾 | `video_source_models.dart`、`maccms_video_models.dart`、`maccms_video_network.dart`、`jm_video_adapter.dart` + 单元测试 |
| **Phase 2：存储与 WebDAV 同步** | 本期一并纳入的持久化闭环 | `JoyDatabase` v3 (`video_history`)、`VideoHistoryHelper`、`webdav_sync.dart` (`video_history.json`) |
| **Phase 3：双源 UI 与 `media_kit` 播放器** | 完整可用闭环与现代交互 HUD | `MediaKitVideoPlayer`、`VideoEpisodePanel`、`VideoPage` 双源切换与全量 48 分类、`VideoPlayerPage` 多线路选集 + Widget 测试 |

### 6.2 必测用例矩阵

1. **三级解析器单元测试（`test/maccms_video_parser_test.dart`）**：
   - 多线路配对（`bfzym3u8$$$lzm3u8` + 两段集数串）；
   - 带 `$` 命名（`第1集$https://...`）与无 `$` 裸链接（自动生成 `第N集`）；
   - `//cdn.example/a.m3u8` 协议补全 `https://`；
   - 非法协议（`javascript:` / `file:` / 无效主机）过滤；
   - `vod_play_from` 为空但 `vod_play_url` 有效时降级为 `"默认线路"`；
   - 空段 `##`、缺失右值 `第1集$`、长度不匹配等边界条件。
2. **网络与容灾单元测试（`test/maccms_video_network_test.dart`）**：
   - `class` 字段正确解析两级分类（兼容 `type_id` / `type_id_1` 为 int 或 string），不因缺失 `categories` 失效；
   - 列表单条坏数据跳过、全列表无效时返回错误、空列表不误触发换域；
   - `macapi1.com` 超时或 502 时自动冷却并故障转移至 `macapi2.com` / `macapi3.top`；
   - 复用单一默认 `Dio` 实例；
   - 详情缺失或指定 `ids` 不存在时返回明确业务错误。
3. **页面与播放集成测试（扩展 `test/video_page_test.dart`）**：
   - `VideoPage` 从 `禁漫` 切换至 `哔咔动漫`，验证旧请求回调被 `generation` 丢弃、分类芯片动态渲染；
   - 选中子分类后带 `t={typeId}` 分页加载、去重与分页错提示；
   - `VideoPlayerPage` 渲染多线路与选集列表，切集/切线路触发播放源重建、旧异步结果被 `_playbackGeneration` 忽略；
   - MacCMS 播放失败时不会走 JM 签名重签，且私网/回环 URL 仍被 `isPlaybackRemoteUriAllowed` 拦截。

---

## 七、风险评估与待确认决策点

### 7.1 已知风险与缓解

| 风险 | 影响 | 缓解措施 |
| --- | --- | --- |
| 聚合源中混入非标准 HLS 或个别站点防盗链（需要特定 Referer/UA） | 部分第三方线路播放失败 | 单线路失败时自动/一键切换下一条 `vod_play_from`；播放请求仅在必要时带站点允许的通用 UA，不硬编码私密 Header |
| 哔咔动漫含大量常规影视剧（17.5 万条中不仅有动漫） | 与应用定位（二次元/成人漫影）感知差异 | 支持通过分类默认定位或过滤展示，或完整开放分类由用户自选 |
| 部分外链 `vod_pic` 封面图片域与主站不同且抗直连性较弱 | 列表封面偶发加载失败 | 为视频封面图单独使用容错占位组件与超时保护，不影响列表滑动 |

### 7.2 已确认的设计决策

1. **分类默认展示**：切换到「哔咔动漫」后默认加载**「全部」最新列表**，顶部保留横向分类并支持展开全部 48 个 `class` 分类。
2. **观看历史与 WebDAV**：本期一并新增 `video_history` 表，支持多线路/集数/断点位置持久化以及 WebDAV 导入导出。
3. **播放器内核**：采用 **`media_kit` + `media_kit_video` + `media_kit_libs_video`** 配合自研手势 HUD 控制层，全面升级交互与解码能力。
