# JoyComic 漫画源解析器接入规范（官方开发者文档）

本文档说明如何将第三方漫画站点或自建图源接入 **JoyComic 统一解析器引擎**。文档结构与校验规则完全对齐客户端现网实现，可直接作为官网开发者文档使用。

---

## 一、接入方式对比

JoyComic 采用 **「统一核心引擎 + 插件式适配器」** 架构，支持两种接入模式：

| 接入模式 | 核心类 | 适用场景 | 是否需要重新编译 App |
| :--- | :--- | :--- | :---: |
| **声明式 JSON 规则源** | `ComicSourceRule` / `DeclarativeRuleSourceAdapter` | 标准 REST JSON 接口（列表、搜索、详情、章节图），无自定义签名/AES/HMAC 算法 | ❌ **无需编译**，可在 App「源管理 → 导入规则」热加载 |
| **原生协议适配器** | `ComicSourceAdapter`（注册至 `SourceRegistry`） | 需要自定义请求签名、响应解密、Cookie/Token 会话管理或自定义图片反爬解扰（如内置禁漫、哔咔） | ✅ 需编译进客户端或随核心插件发布 |

---

## 二、声明式 JSON 规则源规范（推荐入门方式）

只需编写一个符合规范的 `.json` 文件（或 JSON 字符串），即可在 JoyComic 的 **设置 → 源管理** 中直接导入生效并持久保存。

### 2.1 顶层结构（`ComicSourceRule`）

| 字段名 | 类型 | 必填 | 校验/默认值 | 说明 |
| :--- | :--- | :---: | :--- | :--- |
| `key` | `string` | ✅ | 匹配 `^[a-z0-9_-]{2,32}$` | 源唯一标识（仅小写字母、数字、下划线、连字符，2–32 位） |
| `name` | `string` | ✅ | 非空字符串 | 在首页、分类、搜索页展示给用户的源名称（如 `轻风漫画`） |
| `baseUrl` | `string` | ✅ | 合法 `http://` 或 `https://` 地址 | 站点 API 根地址；所有相对路径接口和图片 URL 都会基于它自动补全 |
| `version` | `string` | ❌ | 默认 `"1.0.0"` | 规则版本号 |
| `description` | `string` | ❌ | `""` | 源描述文案（展示在源管理卡片中） |
| `headers` | `object` | ❌ | `{}` | 全局默认 HTTP 请求头（如 `Referer`、`User-Agent`、`Authorization`），会自动透传给接口与封面/正文图片加载器 |
| `home` | `EndpointSpec` | ❌ | `null` | 首页发现列表接口配置 |
| `search` | `EndpointSpec` | ❌ | `null` | 关键词搜索（支持车号/ID 搜索）接口配置 |
| `detail` | `EndpointSpec` | ❌ | `null` | 漫画详情、作者、标签、章节目录接口配置 |
| `pages` | `EndpointSpec` | ❌ | `null` | 章节内文图片列表接口配置 |
| `imageTransform` | `object` | ❌ | `null` | 图片字节解码配置（例如 `{"type": "jm"}`）；引擎会自动追加 `episodeId` 与 `imageName`（不含扩展名）传入 `ImageTransformerRegistry` |

---

### 2.2 接口端点对象（`RuleEndpointSpec`）

`home`、`search`、`detail`、`pages` 均使用统一的端点描述对象：

| 字段名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :---: | :--- | :--- |
| `path` | `string` | ✅ | — | 相对或绝对接口路径，支持 `{变量}` 模板占位符 |
| `method` | `string` | ❌ | `"GET"` | HTTP 方法（如 `GET`、`POST`，自动转大写） |
| `itemsPath` | `string` | ❌ | `""` | 从响应 JSON 提取数据列表或详情对象根节点的路径表达式（留空表示响应根节点本身） |
| `fieldMap` | `object` | ❌ | `{}` | 标准字段名到服务端 JSON 路径的映射表 |
| `headers` | `object` | ❌ | `{}` | 仅对当前接口生效的请求头（会覆盖顶层 `headers` 的同名键） |

#### 路径提取语法（`JsonPathExtractor`）
支持 **点号链式取值** 与 **数字数组下标**，例如：
- `data.list` → 取 `root["data"]["list"]`
- `data.items[0].url` → 取 `root["data"]["items"][0]["url"]`
- `[0].thumb` → 当根节点直接为数组时取第 0 项的 `thumb`

#### 支持的模板变量
| 所在端点 | 变量名 | 编码方式 | 说明 |
| :--- | :--- | :--- | :--- |
| `search` | `{keyword}` | `Uri.encodeQueryComponent` | 用户输入的搜索关键词、标签、作者或作品番号/ID |
| `search` | `{page}` | 原样整数文本 | 分页页码（从 `1` 开始） |
| `detail` | `{id}` | `Uri.encodeComponent` | 漫画唯一 ID（来自列表项 `id` 或直达车号） |
| `pages` | `{id}` | `Uri.encodeComponent` | 漫画 ID |
| `pages` | `{ep}` | `Uri.encodeComponent` | 章节 ID（单行本无分章时可能为空字符串） |

---

### 2.3 `fieldMap` 标准字段映射表

#### 1) 列表接口（`home` / `search`）
`itemsPath` 需指向 JSON 数组，`fieldMap` 对数组内每个元素执行映射：

| 标准字段 | 默认映射键 | 必填语义 | 说明 |
| :--- | :--- | :---: | :--- |
| `id` | `"id"` | ✅ 必须非空 | 漫画唯一 ID（或番号/车号），为空会跳过该条目 |
| `title` | `"title"` | ✅ 必须非空 | 漫画标题，为空会跳过该条目 |
| `subTitle` / `author` | `"subTitle"` | ❌ | 作者名或副标题（两者皆可映射，`subTitle` 优先） |
| `cover` | `"cover"` | ❌ | 封面图 URL（支持相对路径，自动按 `baseUrl` 解析） |
| `description` | `"description"` | ❌ | 简短描述 |
| `tags` | `"tags"` | ❌ | 标签数组（`string[]`） |

#### 2) 详情接口（`detail`）
`itemsPath` 指向详情对象（若接口直接返回该对象则留空 `""`）：

| 标准字段 | 默认映射键 | 支持结构说明 |
| :--- | :--- | :--- |
| `title` | `"title"` | 漫画主标题（缺失时回退为 `id`） |
| `subTitle` / `author` | `"author"` | 作者名称 |
| `cover` | `"cover"` | 高清封面 URL |
| `description` | `"description"` | 作品简介 |
| `tags` | `"tags"` | 支持 **字符串数组**（`["全彩", "科幻"]`，自动归入「标签」组）或 **分组 Map**（`{"分类": ["科幻"], "标签": ["全彩"]}`） |
| `chapters` | `"chapters"` | 支持 **对象数组**（`[{"id": "ep1", "title": "第1话"}]`）、**字符串 ID 数组**（`["ep1", "ep2"]`）或 **有序键值 Map**（`{"ep1": "第1话"}`） |
| `chapterId` | `"id"` | 当 `chapters` 为对象数组时，提取章节 ID 的子路径 |
| `chapterTitle` | `"title"` | 当 `chapters` 为对象数组时，提取章节标题的子路径（缺失时自动生成 `第 N 话`） |

#### 3) 章节图片接口（`pages`）
`itemsPath` 指向图片数组：
- 若数组元素为**纯字符串 URL / 相对路径**，引擎直接自动补全 `baseUrl`；
- 若数组元素为**对象**（如 `{"imgUrl": "/p/01.webp"}`），通过 `fieldMap.url`（默认 `"url"`）提取路径后再补全。

---

### 2.4 完整可导入 JSON 规则示例

以下规则可直接用于自建站点或本地测试导入：

```json
{
  "key": "qingfeng_manga",
  "name": "轻风漫画",
  "version": "1.0.0",
  "baseUrl": "https://api.example-comic.com",
  "description": "支持首页推荐、关键词/车号搜索、标签与多话阅读的示例源",
  "headers": {
    "User-Agent": "JoyComic/1.2",
    "Referer": "https://api.example-comic.com/"
  },
  "home": {
    "path": "/v1/comics/featured",
    "method": "GET",
    "itemsPath": "data.items",
    "fieldMap": {
      "id": "comic_id",
      "title": "name",
      "author": "author_name",
      "cover": "cover_path",
      "tags": "tag_list"
    }
  },
  "search": {
    "path": "/v1/comics/search?q={keyword}&page={page}",
    "method": "GET",
    "itemsPath": "data.results",
    "fieldMap": {
      "id": "comic_id",
      "title": "name",
      "subTitle": "author_name",
      "cover": "cover_path",
      "description": "summary"
    }
  },
  "detail": {
    "path": "/v1/comics/{id}",
    "method": "GET",
    "itemsPath": "data.comic",
    "fieldMap": {
      "title": "name",
      "author": "author_name",
      "cover": "cover_path",
      "description": "summary",
      "tags": "tag_groups",
      "chapters": "episodes",
      "chapterId": "ep_id",
      "chapterTitle": "ep_name"
    }
  },
  "pages": {
    "path": "/v1/comics/{id}/chapters/{ep}",
    "method": "GET",
    "itemsPath": "data.images",
    "fieldMap": {
      "url": "image_url"
    }
  }
}
```

---

## 三、原生协议适配器扩展（高级 / 编译期接入）

当目标站点具有以下特征时，建议在源码中实现 `ComicSourceAdapter`：
- 需要动态时间戳签名（如哔咔 HMAC-SHA256）或请求体/响应体加密（如禁漫 AES-ECB）；
- 需要多 API 域名、多图片 CDN 分流容灾与启动自动测速；
- 图片分片乱序存储，需对下载后的图像字节做像素级重组。

### 3.1 适配器契约（`ComicSourceAdapter`）

在 `lib/comic_source/built_in/` 新增适配器类并继承 `ComicSourceAdapter`：

1. **`descriptor`（`SourceDescriptor`）**：声明 `key`、`name`、`version`、`kind: SourceAdapterKind.native`，并通过 `SourceCapabilities` 声明能力开关（`supportsHome`、`supportsCategories`、`supportsSearch`、`supportsComments`、`supportsFavorites`、`requiresLogin`、`hasImageTransform`）。
2. **`buildSource()`**：返回统一 `ComicSource` 实例，绑定分类加载、分页、搜索、详情（含车号/作者/分类/标签/阅读与点赞统计/评论/推荐）、阅读页和收藏回调。
3. **`endpointCandidates` & `applyFastestEndpoints`**：
   - 返回 API 节点与图床节点候选列表（`SourceEndpointCandidate`，区分 `EndpointKind.api` 与 `EndpointKind.image`）；
   - `SourceSpeedTester` 会在启动和手动「一键测速」时并发测量节点延迟，并回调 `applyFastestEndpoints` 自动切换至最快节点。
4. **`registerTransformers()`**：向 `ImageTransformerRegistry.register(type, factory)` 注册字节级图片解码器（`ReaderImageBytesTransformer`），让阅读器与章节缩略图复用同一套解扰管道。
5. **注册入口**：在 `lib/comic_source/built_in/registrar.dart` 中将新适配器加入内置注册表，核心界面无需编写源专属逻辑即可自动发现并展示。

---

## 四、导入验证与常见排查清单

| 报错 / 现象 | 常见原因 | 排查建议 |
| :--- | :--- | :--- |
| 提示「规则源 key 不合法」 | `key` 含大写字母、空格或特殊符号 | 仅使用 `a-z`、`0-9`、`_`、`-`，长度控制在 2–32 位 |
| 提示「baseUrl 必须是有效的 http/https 地址」 | 缺少协议头或 URL 格式错误 | 确保以 `https://` 或 `http://` 开头并包含有效域名 |
| 列表返回成功但页面显示为空 | `itemsPath` 未指向数组，或条目缺少 `id`/`title` | 使用诊断日志查看接口结构，核对 `itemsPath` 与 `fieldMap.id` / `fieldMap.title` |
| 详情能打开但封面/正文图片 403 | 图床校验 `Referer` 或 `User-Agent` | 在顶层 `headers` 中补全目标站点的 `Referer` 与 `User-Agent` |
| 开启图片解扰后未生效 | `imageTransform.type` 未在客户端注册，或节点路径与预期不一致 | 通过「我的 → 诊断日志」筛选 `Reader` 与 `Adapter` 模块导出日志核对参数 |
