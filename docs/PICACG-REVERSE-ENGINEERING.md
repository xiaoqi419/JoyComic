# 哔咔漫画 (PicACG) v2.6.80 完整逆向报告

> 反编译对象：`picacg-v2.6.80.apk`（10,465,086 bytes）
> IPA 参考：`PicACG-v2.5.85-unsigned.ipa`（16,365,340 bytes，Flutter）
> 反编译工具：jadx 1.5.0，全量 6,069 个类
> 签名算法：**已实测验证通过**（2026-12-07）
> 文档用途：交付功能设计与接入实施

---

## 目录

1. [技术栈构成](#一技术栈构成)
2. [签名算法（已实测验证）](#二签名算法已实测验证)
3. [请求头完整规范](#三请求头完整规范)
4. [设备标识生成机制](#四设备标识生成机制)
5. [完整 API 端点表](#五完整-api-端点表)
6. [数据模型结构](#六数据模型结构)
7. [图片地址拼接规则](#七图片地址拼接规则)
8. [线路与抗封锁体系](#八线路与抗封锁体系)
9. [线上动漫模块（MacCMS）](#九线上动漫模块maccms)
10. [AI 角色模块](#十ai-角色模块)
11. [应用路由与功能模块清单](#十一应用路由与功能模块清单)
12. [本地数据库结构](#十二本地数据库结构)
13. [接入实施建议](#十三接入实施建议)

---

## 一、技术栈构成

### Android 端（v2.6.80）

**原生 Kotlin，非 Flutter。**

```
classes.dex     9,472,440 bytes    主逻辑 + Kotlin 标准库
classes2.dex      260,160 bytes
classes3.dex    3,550,896 bytes    网络层 / DNS 抗封锁 / 数据模型
lib/                264 KB         仅 androidx.graphics.path + datastore_shared_counter
assets/             152 KB         无 flutter_assets
```

关键特征：

- 无 `libflutter.so`，无 `assets/flutter_assets`
- 使用 **Hilt** 依赖注入 + **Kotlin 协程**
- UI 层为 **Jetpack Compose**（`androidx.compose` 大量引用）
- 播放器为 **androidx.media3**（ExoPlayer）
- 本地存储 **Room**（`PicaComicDatabase_Impl`）+ **DataStore**

### iOS 端（v2.5.85）

**Flutter 应用，与 Android 代码库不共享。**

```
Info.plist:
  CFBundleIdentifier            com.picacomic.picacg.picacg
  CFBundleShortVersionString    2.5.85
  CFBundleVersion               2026050502
  CFBundleDisplayName           Picacg
  MinimumOSVersion              15.0

Frameworks/App.framework/App    11 MB   Dart AOT 快照
Frameworks/                     30 个原生插件
```

原生插件清单（反映 iOS 端功能范围）：

```
device_info_plus         设备信息
flutter_inappwebview     内嵌浏览器
flutter_secure_storage   安全存储（token）
gal                      相册保存
image_cropper            图片裁剪
image_picker_ios         图片选择
package_info_plus        包信息
path_provider_foundation 路径
share_plus               分享
shared_preferences       偏好
sqflite_darwin           SQLite
url_launcher_ios         外链
video_player_avfoundation 视频播放
wakelock_plus            屏幕常亮
```

**两端差异说明**：Android 用 Media3 播放动漫，iOS 用 `video_player_avfoundation`。功能有交集但实现独立，做接入时需分别处理。

---

## 二、签名算法（已实测验证）

### 2.1 源码位置

`defpackage/nw4.java` —— 类名 `PicaAuthInterceptor`，125 行，实现 `qk3`（OkHttp Interceptor）。

### 2.2 完整数据流

```
gc3.b()  = "/comics"                 从 https:// 之后截到 ? 或 # 前，含前导 /
hm6.m0() = removePrefix(_, "/")      去掉前导斜杠 → "comics"
gc3.d()  = "page=1"                  ? 之后到 # 之前的部分
str      = m0 + "?" + d()            有 query 才拼接，无则只用 m0

msg      = str + ts + nonce + method + API_KEY
msg      = msg.toLowerCase()         整串转小写（Locale.ROOT）

sig      = hex(HMAC-SHA256(HMAC_KEY, msg))     hex 为小写，%02x 格式
```

### 2.3 Java 源码原样（`nw4.java:38-63`）

```java
String m0 = hm6.m0(((gc3) h00Var.b).b(), "/");
String d3 = ((gc3) h00Var.b).d();
String str = (d3 != null && d3.length() != 0) ? cw0.j(m0, "?", d3) : m0;
String str6 = (String) h00Var.g;                        // HTTP method
StringBuilder sb = new StringBuilder(str);
sb.append(currentTimeMillis);                           // 秒级时间戳
sb.append(str4);                                        // nonce
String k = cw0.k(sb, str6, "C69BAF41DA5ABD1FFEDC6D2FEA56B");
String lowerCase = k.toLowerCase(Locale.ROOT);
Mac mac = Mac.getInstance("HmacSHA256");
byte[] bytes = "~d}$Q7$eIni=V)9\\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn".getBytes(charset);
mac.init(new SecretKeySpec(bytes, "HmacSHA256"));
byte[] doFinal = mac.doFinal(lowerCase.getBytes(charset));
String I0 = zz.I0(doFinal, "", new eh4(28), 30);        // %02x 小写 hex
```

### 2.4 密钥常量

**API_KEY**（`nw4.java:50, 85`，dex offset `0x3049a7`）：

```
C69BAF41DA5ABD1FFEDC6D2FEA56B
```

**HMAC_KEY**（`nw4.java:56`，dex offset `0x335af9`，NUL 终止）：

```
~d}$Q7$eIni=V)9\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn
```

- 长度：**63 字节**
- 全部可打印 ASCII（0x21–0x7e），无控制字符、无高位字节
- 注意第 10 个字符是单个反斜杠 `\`，在 Python 字面量中需写成 `\\`

### 2.5 编码实现确认

`zz.I0(byte[], String, ez2, int)` 编码器，配合 `eh4(28)` 的 case 28：

```java
case 28:
    Byte b = (Byte) obj;
    b.byteValue();
    return String.format("%02x", Arrays.copyOf(new Object[]{b}, 1));
```

**`%02x` 强制小写**，每字节两位，补零。Java `String.format` 的 `%02x` 对 byte 负值会正确输出（如 `-1` → `ff`）。

### 2.6 实测验证结果

测试端点 `POST /auth/sign-in`，固定错误凭据，仅更换密钥：

| 密钥 | 签名模式 | HTTP | 响应 | 判定 |
| --- | --- | --- | --- | --- |
| **正确密钥** | 无 query | **400** | `{"code":400,"error":"1004","message":"invalid email or password"}` | ✅ 签名通过 |
| 错误密钥 | 无 query | 200 | `{"code":200,"message":"success"}` | ❌ 兜底 |
| 正确密钥 | 带无关 query | 200 | `{"code":200,"message":"success"}` | ❌ 多算 query 导致签名错 |
| 错误密钥 | 带无关 query | 200 | `{"code":200,"message":"success"}` | ❌ |

**判定依据**：`1004 invalid email or password` 说明服务端已完成签名校验与请求头解析，进入凭据验证阶段。签名错误时返回 `{"code":200,"message":"success"}` 这个无 data 的空壳响应。

### 2.7 易踩的四个坑

1. **签名串必须包含 query** —— 请求 `/comics?page=1` 时，签的是 `comics?page=1`，不是 `comics`
2. **前导斜杠要去掉** —— 请求 URL 里是 `/comics`，签名串里是 `comics`
3. **整串转小写** —— 包括 API_KEY。`C69BAF41...` 参与签名时变成 `c69baf41...`
4. **HMAC_KEY 区分大小写，不能小写化** —— 只有 `msg` 转小写，key 保持原样

### 2.8 Python 完整实现

```python
import time, uuid, hashlib, hmac, secrets

API_KEY  = "C69BAF41DA5ABD1FFEDC6D2FEA56B"
HMAC_KEY = b"~d}$Q7$eIni=V)9\\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn"
BASE     = "https://picaapi.picacomic.com"

_device_nonce = None
_device_uuid  = uuid.uuid4().hex

def get_nonce():
    """对应 dy4.c()：首次生成 32 位字母数字，之后持久化不变"""
    global _device_nonce
    if _device_nonce is None:
        _device_nonce = "".join(
            secrets.choice("0123456789abcdefghijklmnopqrstuvwxyz")
            for _ in range(32))
    return _device_nonce

def sign(path: str, query: str, ts: int, nonce: str, method: str) -> str:
    p   = path.lstrip("/")                          # 去前导斜杠
    s   = f"{p}?{query}" if query else p            # 有 query 才拼
    msg = f"{s}{ts}{nonce}{method}{API_KEY}".lower()
    return hmac.new(HMAC_KEY, msg.encode(), hashlib.sha256).hexdigest()

def headers(path, query="", method="GET", token=None):
    ts, nonce = int(time.time()), get_nonce()
    h = {
        "accept":            "application/vnd.picacomic.com.v1+json",
        "time":              str(ts),
        "nonce":             nonce,
        "signature":         sign(path, query, ts, nonce, method),
        "api-key":           API_KEY,
        "app-channel":       "1",
        "app-version":       "2.3.1.20241111",
        "app-uuid":          _device_uuid,
        "app-platform":      "android",
        "app-build-version": "20250144",
        "User-Agent":        "okhttp/3.8.1",
    }
    if token and path not in ("/auth/sign-in", "/auth/register"):
        h["authorization"] = token
    return h
```

### 2.9 签名白名单

`nw4.java:5`：

```java
Set<String> d = Set.of("auth/sign-in", "auth/register");
```

这两个路径**不携带 `authorization` 头**（第 69–73 行跳过），但**仍然需要签名**。

### 2.10 401 销号机制

`nw4.java:97-122`，收到 401 时按 token epoch 去重：

```java
if (f.m == 401 && d2 != null) {
    long epoch = d2.b;
    synchronized (uy6Var.b) {
        if (uy6Var.c.a != null && uy6Var.c.b == epoch) {
            dy4Var2.c.a();              // 清空本地 token
            uy6Var.a(null);
            z = true;                   // 标记本次真正销号
        }
    }
    if (z) dy4Var2.b.a.trySend(d57.a);  // 广播登出事件
    Log.w("PicaAuthInterceptor",
          "intercept: 收到401 path=" + m0 + " epoch=" + epoch + " 销号=" + z);
}
```

**epoch 用于防止并发误杀**：多个请求同时遇到 401，只有 epoch 仍匹配的第一个会真正清 token，后续请求 epoch 已变，不会重复触发。

---

## 三、请求头完整规范

`nw4.java:79-92`，共 10 个固定头 + 1 个可选：

| 头名 | 值 | 说明 |
| --- | --- | --- |
| `accept` | `application/vnd.picacomic.com.v1+json` | 固定 |
| `time` | 秒级 Unix 时间戳 | 每次请求变化 |
| `nonce` | 32 位 `[0-9a-z]` | **设备级持久化**，非随机 |
| `signature` | HMAC-SHA256 小写 hex | 见第二节 |
| `api-key` | `C69BAF41DA5ABD1FFEDC6D2FEA56B` | 固定 |
| `app-channel` | `1` | `IcyHeaders.REQUEST_HEADER_ENABLE_METADATA_VALUE` |
| `app-version` | `2.3.1.20241111` | **非真实版本号** |
| `app-uuid` | 32 位无连字符 hex | 设备级持久化 |
| `app-platform` | `android` | 固定 |
| `app-build-version` | `20250144` | 固定 |
| `User-Agent` | `okhttp/3.8.1` | 固定 |
| `image-quality` | 可选 | 来自请求配置，默认取 `this.c.b` |
| `authorization` | token | 白名单外路径携带 |

**重要发现**：`app-version` 上报的是 `2.3.1.20241111`，而 App 实际版本是 `2.6.80`。客户端**刻意上报旧版本号**，说明服务端不做严格版本校验。

`app-channel` 的来源是 `androidx.media3.extractor.metadata.icy.IcyHeaders.REQUEST_HEADER_ENABLE_METADATA_VALUE`，实测常量值为字符串 `"1"`。

---

## 四、设备标识生成机制

### 4.1 nonce（对应 `dy4.c()`，第 140–170 行）

```java
SharedPreferences sp = context.getSharedPreferences("pica_nonce_prefs", 0);
String cached = sp.getString("pica_nonce", null);
if (cached != null) return cached;              // 命中缓存直接返回

// 未命中：生成 32 位
for (int i = 0; i < 32; i++) {
    // 字符集 = ('0'..'9') ∪ ('a'..'z')
    chars.add(random pick);
}
sp.edit().putString("pica_nonce", result).apply();
return result;
```

**关键：nonce 不是每次随机，而是首次生成后永久持久化。**

字段名虽然叫 nonce，实际是**设备指纹**。只有清应用数据或重装才会更换。这意味着：

- 服务端可以长期追踪同一设备
- 重放防护窗口极大（唯一变化的是 `time`）
- 做多账号时，nonce 相同会被关联

### 4.2 app-uuid（对应 `v12.a()`）

```java
public static String a() {
    String uuid = UUID.randomUUID().toString();
    return om6.P(uuid, "-", "");          // 去掉所有连字符
}
// 存储 key: "device_uuid"
// 存储位置: DataStore("device_info")
```

32 位 hex，无连字符，首次生成后持久化。

### 4.3 二者区别

| 标识 | 存储 | 长度 | 字符集 | 用途 |
| --- | --- | --- | --- | --- |
| nonce | SharedPreferences `pica_nonce_prefs` | 32 | `0-9a-z` | 参与签名 |
| app-uuid | DataStore `device_info` | 32 | `0-9a-f` | 请求头标识 |

`app-uuid` 是纯 hex（只用 16 个字符），`nonce` 用满 36 个字符。从分布上可区分。

---

## 五、完整 API 端点表

从 5 个 Retrofit 接口提取：`mw4`（主接口）、`fp5`（推荐）、`f54`（动漫）、`ch6`（DNS）、`a9`（AI）。

### 5.1 漫画核心

| 方法 | 路径 | 参数 | 说明 |
| --- | --- | --- | --- |
| GET | `comics` | `?page&s&category&tag` | 列表（`@m85` 动态 Map） |
| GET | `comics/{comicId}` | — | 详情 |
| GET | `comics/{comicId}/eps` | — | 章节列表 |
| GET | `comics/{comicId}/comments` | `?page` | 评论 |
| GET | `comics/{comicId}/order/{order}/pages` | — | 章节分页图片 |
| POST | `comics/{comicId}/favourite` | body Map | 收藏 |
| POST | `comics/{comicId}/like` | body Map | 点赞 |
| GET | `comics/random` | `@jr6 qh4`（自定义转换器） | 随机 |
| GET | `comics/leaderboard` | — | 漫画榜 |
| GET | `comics/knight-leaderboard` | — | 骑士榜 |
| POST | `comics/advanced-search` | `?page` + `AdvancedSearchBody` | 高级搜索 |
| GET | `collections` | — | 合集 |

### 5.2 用户

| 方法 | 路径 | 参数 | 说明 |
| --- | --- | --- | --- |
| GET | `users/profile` | — | 个人资料 |
| PUT | `users/profile` | `SloganUpdateRequest` | 修改签名档 |
| PUT | `users/avatar` | `AvatarUpdateRequest` | 修改头像 |
| GET | `users/favourite` | `?page&s` | 收藏列表 |
| GET | `users/my-comments` | `?page` | 我的评论 |
| POST | `users/punch-in` | — | **签到（新增）** |
| POST | `auth/sign-in` | `SignInRequest` | 登录 |
| POST | `auth/register` | `RegisterRequest` | 注册 |

### 5.3 评论

| 方法 | 路径 | 参数 |
| --- | --- | --- |
| GET | `comments/{commentId}/childrens` | `?page` |
| POST | `comments/{commentId}/like` | body Map |
| POST | `comments/{commentId}/report` | body Map |

### 5.4 游戏

| 方法 | 路径 | 参数 |
| --- | --- | --- |
| GET | `games` | — |
| GET | `games/{gameId}` | — |
| GET | `games/{gameId}/comments` | `?page` |
| POST | `games/{gameId}/comments` | `ContentBody` |
| POST | `games/{gameId}/like` | body Map |

### 5.5 其他

| 方法 | 路径 | 参数 | 说明 |
| --- | --- | --- | --- |
| GET | `categories` | — | 分类 |
| GET | `keywords` | — | 关键词 |
| GET | `announcements` | `?page&platform` | 公告 |
| GET | `app/picacomic/dns/resolve` | `?domain` | 线路下发 |
| GET | `picacomic/rec/{comicId}` | `?limit` | 相关推荐 |
| POST | `picacomic/rec/track` | `RecTrackRequest` | 推荐追踪 |
| GET | `api/gva/characterExternalMapping/checkMappingMulti` | `?externalId` | AI 角色映射 |

### 5.6 端点鉴权状态实测

| 端点 | 未登录响应 |
| --- | --- |
| `GET /comics` | `401 {"code":401,"error":"1005","message":"unauthorized"}` |
| `GET /comics/random` | `401 1005 unauthorized` |
| `GET /categories` | `401 1005 unauthorized` |

**这三个通常被认为免登录的接口，实际全部需要 token。**

---

## 六、数据模型结构

### 6.1 统一响应外壳

```java
PicaResponse<T> {
    int code;
    String message;
    T data;
}
```

### 6.2 登录

```java
LoginData { String token; }
```

### 6.3 漫画列表项

```java
ComicItem {
    String id;
    String title;
    String author;
    List<String> categories;
    ImageInfo thumb;
    Integer totalLikes;
    Integer totalViews;
}
```

### 6.4 漫画详情

```java
ComicDetail {
    String id;
    String title;
    String author;
    String description;
    String chineseTeam;
    String createdAt;
    List<String> categories;
    List<String> tags;
    ImageInfo thumb;
    Creator creator;
    int epsCount;
    int pagesCount;
    Integer likesCount;
    Integer commentsCount;
    boolean finished;
    boolean isFavourite;
    boolean isLiked;
    boolean allowComment;
    boolean allowDownload;
}
```

`allowDownload` 是服务端下发的开关，控制该漫画是否允许下载。

### 6.5 章节与分页

```java
Episode {
    String id;
    int order;
    String title;
    String updatedAt;
}

PagesInfo / PageItem {
    String id;
    ImageInfo media;
}

ChapterPagesData { ... }
```

### 6.6 图片信息

```java
ImageInfo {
    String fileServer;
    String originalName;
    String path;
}
```

### 6.7 用户

```java
UserProfile {
    String id;
    String name;
    String email;
    String gender;
    String birthday;
    String title;
    String slogan;
    ImageInfo avatar;
    List<String> characters;
    int exp;
    Integer level;
    boolean verified;
    boolean isPunched;
    String createdAt;
}
```

`isPunched` 直接反映今日是否已签到。

### 6.8 签到

```java
PunchInData {
    String lastDay;
    String status;
}
```

### 6.9 公告

```java
Announcement {
    String _id;        // 注意带下划线
    String title;
    String content;
    ImageInfo thumb;
}
```

### 6.10 分类

```java
CategoryItem {
    String id;
    String title;
    String description;
    String link;
    ImageInfo thumb;
    boolean active;
    boolean isWeb;
}
```

`isWeb` 为 true 表示点进去是网页而非原生页面。

### 6.11 游戏

```java
GameItem {
    String id;
    String title;
    String publisher;
    String version;
    ImageInfo icon;
    List<String> androidLinks;
    List<String> iosLinks;
    boolean adult;
    boolean android;      // f3android
    boolean ios;
    boolean picaLink;
    boolean suggest;
}
```

### 6.12 榜单

```java
LeaderboardComic {
    String id;
    String title;
    String author;
    List<String> categories;
    List<String> tags;
    ImageInfo thumb;
    int epsCount;
    int pagesCount;
    int likesCount;
    int totalLikes;
    int totalViews;
    boolean finished;
}

KnightLeaderboardUser {
    String id;
    String name;
    String character;
    ImageInfo avatar;
    int level;
    int comicsUploaded;     // 上传数，骑士榜核心指标
}
```

### 6.13 请求体

```java
SignInRequest   { String email; String password; }

RegisterRequest {
    String email; String password; String name;
    String birthday; String gender;
    String question1; String answer1;
    String question2; String answer2;
    String question3; String answer3;
}

AdvancedSearchBody {
    String keyword;
    List<String> categories;
    String sort;
}

ContentBody   { String content; }
SloganUpdateRequest  { ... }
AvatarUpdateRequest  { ... }
```

注册需要**三个密保问题**，说明账号体系有找回机制。

### 6.14 推荐

```java
RecTrackRequest { String fromId; String toId; }
RecTrackResponse { ... }
RecRecommendResponse {
    int code;
    int count;
    List<String> recommendations;    // 只有 ID 列表
}
```

推荐接口只返回 ID，需要二次请求拿详情。

---

## 七、图片地址拼接规则

### 7.1 拼接公式

```java
url = fileServer + "/static/" + path
```

源码依据（多处一致）：

```java
// ax0.java:607
str = cw0.j(fileServer, "/static/", avatar.getPath());

// hs5.java:1192
str = comicDetail.getThumb().getFileServer() + "/static/" + comicDetail.getThumb().getPath();

// jv0.java:78, vw0.java:1980, uy0.java:567, ky.java:352
```

### 7.2 示例

```json
{
  "fileServer": "https://storage1.picacomic.com",
  "path": "comics/xxxxx.jpg",
  "originalName": "xxxxx.jpg"
}
```

拼接结果：

```
https://storage1.picacomic.com/static/comics/xxxxx.jpg
```

`originalName` 不参与 URL 拼接，仅作展示或保存文件名用。

---

## 八、线路与抗封锁体系

这是哔咔最复杂的部分，也是 manhuabika 网页版"分流 1~6"的来源。

### 8.1 线路枚举（`com/picacg/domain/model/RouteTarget.java`）

```java
OFFICIAL  "官方"   picacomic.com
PROXY_1   "分流1"  go2778.com
PROXY_2   "分流2"  part26.art
PROXY_3   "分流3"  part26.click
PROXY_4   "分流4"  part26.help
PROXY_5   "分流5"  part26.sbs
PROXY_6   "分流6"  part26.top
```

附带两个派生列表：

- `DOMAINS` = 全部 7 个域名
- `PROXY_DOMAINS` = 除 OFFICIAL 外的 6 个

### 8.2 内置 IP 硬编码（`dc2.java`）

绕 DNS 污染的兜底方案：

```java
BUILTIN_IPV4 = {
  "sl2608p.top"        : ["104.21.45.238", "172.67.220.187"],
  "cloudflare-ech.com" : ["104.18.10.118", "104.18.11.118"],
  "picaapi.go2778.com" : ["104.21.42.75",  "172.67.159.59"]
}

BUILTIN_IPV6 = {
  "sl2608p.top"        : ["2606:4700:3032::6815:2dee", "2606:4700:3031::ac43:dcbb"],
  "cloudflare-ech.com" : ["2606:4700::6812:a76",       "2606:4700::6812:b76"],
  "picaapi.go2778.com" : ["2606:4700:3034::ac43:9f3b", "2606:4700:3030::6815:2a4b"]
}
```

官方域名 IP（`nl2.java`）：

```java
{"picacomic.com": ["172.66.173.71", "104.20.42.9"]}
```

### 8.3 IP 来源优先级（`dc2.a()`）

```
HINT（外部提示）
  ↓
SYSTEM（系统 DNS）
  ↓
BUILTIN（内置硬编码）
  ↓
去重 → 过滤 IPv6（除非 allowIpv6 为 true）
```

### 8.4 抗封锁技术栈

从 dex 提取的中文日志揭示了完整设计意图：

```
域名级阻断
边缘节点拒绝为该域名服务
与域名无关
差别只剩域名本身
这是明文 被识别的直接证据
恰好把这个字符串藏起来
隐藏的是域名
外层公共名
报障域名的小响应与大图都通
```

**核心思路是差分判定**：用"对照域名"请求同一个小文件。

```
1. 对照域名能通 + 目标域名不通  → 确认域名级阻断
2. 对照域名也不通               → 日志提示「先确认网络本身可用再重跑」
```

具体技术：

| 技术 | 实现依据 |
| --- | --- |
| **SNI 伪装** | 字符串 `SNI=sl2608p.top`，TLS ClientHello 中填入无关域名 |
| **ECH** | `ClientHello` / `ECH` / `HPKE` / `sni=` 完整链路，日志有 `## 4.` `## 5.` 分段 |
| **DoH 解析** | 三路解析器并行 |
| **污染 IP 识别** | `pollutedIps` 字段 + `解析异常` / `解析超时` / `丢弃过期探测结果` |
| **线路优选** | `分流优选` / `线路测速` / `单次探测受瞬时抖动影响较大` |

### 8.5 DoH 解析器（`mb2.java`）

```java
[
  ("1.1.1.1",        "https://1.1.1.1/dns-query",             true ),
  ("cloudflare-dns", "https://cloudflare-dns.com/dns-query",  true ),
  ("dns.google",     "https://dns.google/resolve",            false)
]
```

第三个布尔值表示是否支持 JSON 格式。`dns.google` 用标准 DNS-JSON，前两个用 RFC 8484 二进制格式。

### 8.6 线路下发接口（`ch6.java`）

```java
@GET("app/picacomic/dns/resolve")
Object a(@Query("domain") String domain);
```

响应结构：

```json
{
  "code": 200,
  "message": "...",
  "data": {
    "domain": "picaapi.picacomic.com",
    "clientIp": "1.2.3.4",
    "clientCountry": "CN",
    "degraded": false,
    "fromCache": false,
    "lines": {
      "<域名>": {
        "status": "ok",
        "ips": ["1.2.3.4", "5.6.7.8"],
        "pollutedIps": ["<被污染的IP>"]
      }
    }
  }
}
```

**污染识别的落地方式**在 `SmartDnsLine.getCleanIps()`：

```java
List<String> clean = new ArrayList();
for (String ip : this.ips) {
    if (!this.pollutedIps.contains(ip)) {
        clean.add(ip);
    }
}
return clean;
```

从 `ips` 中剔除 `pollutedIps`，剩下的才是可用 IP。

状态快照（`SmartDnsStatusSnapshot`）：

```java
boolean active;             // 是否启用
String  clientCountry;      // 客户端国家
boolean degraded;           // 降级标志
int     lineCount;          // 线路数
int     optimizedIpCount;   // 优选 IP 数
```

### 8.7 子域名体系

`Subdomain` 枚举：

```java
API         "picaapi"
IMG         "img"
STORAGE_1   "s1"
STORAGE_2   "s2"
STORAGE_3   "s3"
STRONG      "strong"
DATA        "data"
```

拼法 `{prefix}.picacomic.com`。图片默认走 `img`，另有 `s1/s2/s3` 三个存储节点。

---

## 九、线上动漫模块（MacCMS）

**这是本次逆向最重要的发现：一个独立的、175,059 条内容、完全无鉴权的视频接口。**

### 9.1 接口基址

`os1.java:455`：

```java
"https://" + d54.a.get(0) + "/maccms/json/baofeng/"
// d54.a = ["macapi1.com", "macapi2.com", "macapi3.top"]
// 实际 → https://macapi1.com/maccms/json/baofeng/
```

`d54.java`：

```java
public abstract class d54 {
    public static final List<String> a = List.of("macapi1.com", "macapi2.com", "macapi3.top");
    public static final AtomicInteger b = new AtomicInteger(0);   // 轮换计数器，当前未使用
}
```

**实测三个域名返回完全一致的 46,746 字节**，同一后端的三入口。当前实现固定用 `get(0)` 即 `macapi1.com`，轮换计数器 `b` 定义了但没启用。

### 9.2 接口定义（`f54.java`）

所有方法路径都是 `"."`，直接拼基址，参数名极短：

```java
@GET(".")
Object a(@Query("ac") String ac, @Query("ids") String ids);

@GET(".")
Object b(@Query("ac") String ac);

@GET(".")
Object c(@Query("ac") String ac, @Query("t") Integer t, @Query("pg") Integer pg,
         @Query("wd") String wd, @Query("h") Integer h, @Query("ids") String ids,
         @Query("level") Integer level, @Query("area") String area,
         @Query("year") String year, @Query("lang") String lang,
         @Query("letter") String letter, @Query("by") String by,
         @Query("sort") String sort, @Query("random") String random);

@GET(".")
Object d(@Query("ac") String ac, @Query("t") int t, @Query("pg") int pg);

@GET(".")
Object e(@Query("ac") String ac, @Query("ids") int ids);
```

**`ac` 是唯一必需参数**，标准 MacCMS v10 协议。

### 9.3 参数对照

| 参数 | 含义 | 示例 |
| --- | --- | --- |
| `ac` | 动作 | `list` / `detail` / `videolist` |
| `ids` | 内容 ID | `170864` 或 `1,2,3` |
| `t` | 分类 ID | `32` |
| `pg` | 页码 | `1` |
| `wd` | 搜索关键词 | `镀金时代` |
| `h` | 时间范围（小时） | `24` |
| `level` | 等级 | `0` |
| `area` | 地区 | `美国` |
| `year` | 年份 | `2026` |
| `lang` | 语言 | `英语` |
| `letter` | 首字母 | `D` |
| `by` | 排序字段 | `time` |
| `sort` | 排序方向 | `desc` |
| `random` | 随机 | `1` |

### 9.4 列表响应实测

```bash
GET https://macapi1.com/maccms/json/baofeng/?ac=list
→ HTTP 200, 46,746 bytes
```

```json
{
  "code": 1,
  "msg": "数据列表",
  "page": 1,
  "pagecount": 8753,
  "limit": 20,
  "total": 175059,
  "list": [ ... 20 条 ... ],
  "class": [ ... 48 个分类 ... ]
}
```

**总量 175,059 条，8,753 页，每页 20 条。**

注意：分类字段名是 **`class`**，不是 `categories`。而 `MacCmsResponse.java` 声明的是 `categories`——**客户端这个字段很可能是空的**。

### 9.5 分类结构

```json
{ "type_id": "32", "type_id_1": 30, "type_name": "欧美剧" }
```

- `type_id_1` 是父分类
- `type_id` 是子分类
- 两级结构

共 48 个分类。

### 9.6 单条数据结构

```json
{
  "work_id": "4de539fe05e34e63af65998ff9da36ab",
  "work_revision": 1,
  "detail": {
    "kind": "movies_work",
    "source": null,
    "id": "4de539fe05e34e63af65998ff9da36ab"
  },
  "vod_id": "170864",
  "type_id": "32",
  "type_id_1": 30,
  "group_id": 0,
  "vod_name": "镀金时代 第四季",
  "vod_sub": "",
  "vod_en": "dujinshidaidisiji",
  "vod_status": 1,
  "vod_letter": "D",
  "vod_pic": "https://p.bfp261112.com/upload/vod/20261123-1/fc127c....webp",
  "vod_actor": "凯莉·库恩,克里斯汀·芭伦斯基,辛西娅·尼克松,...",
  "vod_director": "",
  "vod_blurb": "Bertha Russell改变了上流社会的格局，但也付出了代价...",
  "vod_remarks": "更新至第6集",
  "vod_area": "美国",
  "vod_lang": "英语",
  "vod_year": "2026",
  "vod_score": "0.0",
  "vod_douban_id": 37344496,
  "vod_douban_score": "0.0",
  "vod_play_from": "bfzym3u8",
  "vod_time": "2026-12-07 10:41:26",
  "vod_time_add": 1793587014,
  "group_key": "wk:movies"
}
```

**字段全部下划线命名**（`vod_name`），而 `VideoDto.java` 声明的是驼峰（`getVodName`）。说明 Retrofit 用了 `@SerialName` 映射或全局命名策略。

`work_id` / `work_revision` / `detail` 这三个字段是标准 MacCMS 没有的，属于该接口的扩展，用于内容版本管理。

### 9.7 播放地址解析（三级，核心）

**第一级：按 `$$$` 拆分播放源**

```java
List<String> from = vodPlayFrom.split("$$$");   // ["bfzym3u8"]
List<String> urls = vodPlayUrl.split("$$$");
```

`vod_play_from` 与 `vod_play_url` 按索引一一对应。多源时如 `"bfzym3u8$$$lzm3u8"` 对应两段。

**第二级：按 `#` 拆分集数**（`r45.java:127-152` 的 `G()` 方法）

```java
public static ArrayList G(String str) {
    ArrayList result = new ArrayList();
    if (!isBlank(str)) {
        for (String seg : str.split("#")) {
            if (!isBlank(seg)) {
                List<String> pair = seg.split("$");

                if (pair.size() == 2 && !isBlank(pair.get(1))) {
                    // 格式 A："第1集$https://..."  → 名称 + 地址
                    String name = pair.get(0).trim();
                    String url  = pair.get(1).trim();
                    if (url.startsWith("//")) url = "https:" + url;
                    result.add(new Episode(name, url));

                } else if (pair.size() == 1 && !isBlank(pair.get(0))) {
                    // 格式 B：只有地址，自动编号
                    String url = pair.get(0).trim();
                    if (url.startsWith("//")) url = "https:" + url;
                    if (url.contains(".") && (url.startsWith("http") || url.startsWith("//"))) {
                        result.add(new Episode("第" + (result.size() + 1) + "集", url));
                    }
                }
            }
        }
    }
    return result;
}
```

实测数据：

```
第1集$https://v.fengbao14.com/video/dujinshidaidisiji/e58068032dc8/index.m3u8
第2集$https://v.fengbao14.com/video/dujinshidaidisiji/2b7ea5788955/index.m3u8
第3集$https://v.fengbao14.com/video/dujinshidaidisiji/d2c5595ef396/index.m3u8
第4集$https://v.fengbao14.com/video/dujinshidaidisiji/599e7678f492/index.m3u8
第5集$...
第6集$...
```

**第三级：线路缺失容错**（`r45.java:233-242`）

```java
if (result.isEmpty() && !isBlank(vodPlayUrl)) {
    ArrayList fallback = G(vodPlayUrl);
    if (!fallback.isEmpty()) {
        String name = from.isEmpty() ? "默认线路" : from.get(0);
        result.add(new Line(name, fallback));
    }
}
```

`vod_play_from` 解析为空但 `vod_play_url` 有内容时，降级为单线路，名称取 `"默认线路"`。

### 9.8 播放地址实测：完全无加密

```
GET https://v.fengbao14.com/video/dujinshidaidisiji/e58068032dc8/index.m3u8
→ HTTP 200, 29,003 bytes
```

```
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXT-X-PLAYLIST-TYPE:VOD
#EXT-X-MEDIA-SEQUENCE:0
#EXTINF:5,
0000000.ts
#EXTINF:3.12,
0000001.ts
#EXTINF:1.52,
0000002.ts
...
```

**没有 `EXT-X-KEY`，零加密。** 分片为相对路径，直接拼基址：

```
GET https://v.fengbao14.com/video/dujinshidaidisiji/e58068032dc8/0000000.ts
→ HTTP 200, 1,478,808 bytes
→ Content-Type: video/mp2t
→ 文件头 47 40 11 10（TS 同步字节 0x47）✅ 标准 MPEG-TS
```

- 1,139 个分片，单集约 1.6 GB
- **无需鉴权、无需签名、无时效 token**
- 地址永久有效，可缓存、可批量预下载

合并为 MP4：

```bash
ffmpeg -i "https://v.fengbao14.com/video/dujinshidaidisiji/e58068032dc8/index.m3u8" \
       -c copy -bsf:a aac_adtstoasc output.mp4
```

**与禁漫的关键差异**：禁漫的 HLS 地址带 `e`/`st` 时效签名，每次播放需重新请求详情页；动漫这边地址是静态的。

### 9.9 播放器路由参数

`AnimeRoute$Player`：

```java
int animeId;        // 对应 vod_id
int sourceIndex;    // 线路索引，默认 -1
int episodeIndex;   // 集数索引，默认 -1
```

默认值 -1 表示由播放器自行决定起始位置。使用 `androidx.media3`（ExoPlayer）。

### 9.10 接入难度评估

| 环节 | 难度 | 说明 |
| --- | --- | --- |
| 列表 | 极低 | 一个 GET，无鉴权 |
| 详情 | 极低 | 一个 GET |
| 播放地址解析 | 低 | 两层字符串分割 |
| 播放 | 极低 | 标准 HLS，ExoPlayer 直接支持 |
| 加密处理 | **无需** | 无任何加密 |

**这是三个来源中接入成本最低的一个。**

---

## 十、AI 角色模块

### 10.1 接口

```
基址   https://www.aibika.site/
接口   api/gva/characterExternalMapping/checkMappingMulti?externalId=
分享   https://www.aibika.site/profile?id={id}&inviteCode=5CAF9545
```

源码：`a9.java`、`os1.java:428`、`w45.java:1137`

`inviteCode=5CAF9545` 是**所有用户共享的写死推广码**。

### 10.2 数据结构

```java
CheckMappingResponse { ... }
CheckMappingData {
    boolean exists;
    List<AiBikaCharacter> characters;
}
```

```json
{
  "exists": true,
  "characters": [ { ... } ]
}
```

### 10.3 已知局限

从 `aibika` 包只有 3 个类（`AiBikaCharacter` / `CheckMappingData` / `CheckMappingResponse`）判断，**这部分功能在客户端实现非常薄**，主要逻辑在服务端或 WebView 中。要做完整还原需要抓包或逆向 `aibika.site` 本身。

---

## 十一、应用路由与功能模块清单

### 11.1 完整路由表（`AppRoute`）

```
Home                    首页
ComicHome               漫画首页
ComicList               漫画列表
ComicDetail             漫画详情
Category                分类
Search                  搜索
Reader                  阅读器
ReaderTutorial          阅读器教程
ImageViewer             图片查看器
Favorites               收藏
FavoritesBatchCenter    批量收藏中心
Bookshelf               书架
BookshelfSettings       书架设置
History                 历史
DownloadManagement      下载管理
CommentScreen           评论页
MyComments              我的评论
Profile                 个人中心
Settings                设置
About                   关于
AnnouncementList        公告列表
BlockKeyword            屏蔽关键词
BlockedUsers            屏蔽用户
KnightLeaderboard       骑士榜
Leaderboard             排行榜
GameDetail              游戏详情
WebBrowser              内嵌浏览器
SplashAd                开屏广告
AnimeDisguise           动漫伪装入口
CalculatorDisguise      计算器伪装
WeatherDisguise         天气伪装
```

### 11.2 伪装模块

```
AnimeRoute$Main          动漫首页
AnimeRoute$List          列表
AnimeRoute$Detail        详情
AnimeRoute$Search        搜索
AnimeRoute$History       观看历史
AnimeRoute$Download      下载
AnimeRoute$Player        在线播放
AnimeRoute$LocalPlayer   本地播放
```

**三种伪装入口**：

- `AnimeDisguise` → `AnimeRoute` 是真功能（MacCMS 看视频）
- `CalculatorDisguise` → 计算器壳
- `WeatherDisguise` → 天气壳

后两个是纯壳，无实际业务。

### 11.3 功能模块（UiState 类反映）

```
HomeUiState              首页
ComicListUiState         漫画列表
ReaderUiState            阅读器
SearchUiState            搜索
FavoritesUiState         收藏
FavoritesBatchUiState    批量收藏
BookshelfUiState         书架
BookshelfSettingsUiState 书架设置
DownloadManagementUiState 下载管理
BlockKeywordUiState      屏蔽词
AnnouncementListUiState  公告
```

### 11.4 阅读器能力（`ReaderViewModel` / `ReaderUiState`）

从事件类可看出交互设计：

```
TouchEvent               触摸
DragEvent                拖拽
KeyEvent                 按键
VolumeKeyTurnPage        音量键翻页
KeyboardTurnPage         键盘翻页
MotionEvent              手势
PointerEvent             指针
JumpToPage               跳转到页
UpToPage / StartPage / EndPage / PersistRoute / NavigateToRoute
FitScreen                适屏
RevealPage               露出翻页
HomeBannerSettledPage    横幅稳定
InitialPage              初始页
```

`VolumeKeyTurnPage` 和 `KeyboardTurnPage` 是差异化功能点。

### 11.5 本地数据库（Room）

`PicaComicDatabase` 包含以下实体：

```
ComicEntity                     漫画
ChapterEntity                   章节
ChapterReadProgressEntity       阅读进度
FavoriteEntity                  收藏
CustomCategoryEntity            自定义分类
HistoryRecordEntity             历史记录
DownloadTaskEntity              下载任务
BookshelfGroupEntity            书架分组
BookshelfItemEntity             书架条目
AnimeDownloadEntity             动漫下载
AnimeFavoriteEntity             动漫收藏
AnimeWatchHistoryEntity         动漫观看历史
```

**书架分组**（`BookshelfGroup`）和**自定义分类**（`CustomCategory`）是本地增强功能，不在服务端 API 中。

### 11.6 备份能力

```
FavoriteBatchBackup / FavoriteBatchBackupItem    收藏批量备份
ShelfBackup / ShelfBackupGroup / ShelfBackupItem 书架备份
```

支持收藏和书架的导入导出。

---

## 十二、接入实施建议

### 12.1 三个来源对比

| 维度 | 禁漫 JMComic3 | 哔咔漫画 | 哔咔动漫 MacCMS |
| --- | --- | --- | --- |
| 内容类型 | 漫画 + 视频 | 漫画 | 视频 |
| 总量 | 5,489 视频 | — | **175,059** |
| 鉴权 | Token 头 | 6 头 + HMAC | **无** |
| 签名 | `md5(ts + "185Hcomic3PAPP7R")` | HMAC-SHA256 | **无** |
| 响应加密 | AES-256-ECB | 无 | 无 |
| 播放地址 | HLS + `e`/`st` 时效 | 图片直链 | HLS **无时效** |
| 分页 | 有 | 有 | 有（8,753 页） |
| 接入难度 | 高 | 中 | **极低** |

### 12.2 优先级建议

**第一优先：哔咔动漫（MacCMS）**

理由：

- 零鉴权、零签名、零加密
- 内容量最大（175,059 条）
- 播放地址永久有效，可实现离线缓存
- 一个 HTTP client 即可完成，无需维护签名逻辑

实施路径：

```
1. GET  https://macapi1.com/maccms/json/baofeng/?ac=list&pg=1
2. GET  https://macapi1.com/maccms/json/baofeng/?ac=detail&ids={vod_id}
3. 解析  vod_play_from.split("$$$")  与  vod_play_url.split("$$$")  配对
4. 对每段  split("#")  得到集数，每集  split("$")  得到（名称, 地址）
5. 交给 ExoPlayer / media_kit 播放 m3u8
```

**第二优先：哔咔漫画 API**

理由：

- 封面、详情、评论等元数据质量高
- 有完整社交功能（评论、点赞、骑士榜）
- 但需要维护签名逻辑，且必须登录

注意事项：

- nonce 必须**持久化**，不能每次随机（否则可能被判异常）
- `app-version` 上报 `2.3.1.20241111`，不要改成真实版本
- 图片需要 `fileServer + "/static/" + path` 拼接

**第三优先：禁漫**

理由：签名 + AES 双重加密，接入成本最高。但内容（特别是视频分池）是独有资源。

### 12.3 网络层注意事项

**DNS 污染问题真实存在**。本次实测环境：

```
91porn.com        DNS 污染 → Dropbox IP，TLS 握手 RST
manhuabika.com    DNS 污染 → Tumblr IP 段
picaapi.picacomic.com   可直连（172.66.173.71 / 104.20.42.9）
macapi1.com              可直连
v.fengbao14.com          可直连
```

哔咔主域和动漫接口目前**可直连**，但历史上有过大规模污染。建议内置 IP 兜底（客户端的做法就是 `dc2.java` 里的硬编码 IP）。

**可复用的 IP 清单**：

```
picaapi.picacomic.com   172.66.173.71, 104.20.42.9
picaapi.go2778.com      104.21.42.75, 172.67.159.59
sl2608p.top             104.21.45.238, 172.67.220.187
cloudflare-ech.com      104.18.10.118, 104.18.11.118
```

### 12.4 播放器选型

客户端用 `androidx.media3`（ExoPlayer）。Flutter 侧建议：

```
media_kit       推荐。基于 libmpv，格式支持广，HLS 稳定，跨平台一致
video_player    官方插件，HLS 支持有限，复杂清单易出问题
better_player   已停止维护，不建议
```

`media_kit` 对无加密 HLS 的支持最稳，且支持倍速、字幕、硬解。

### 12.5 需要留意的服务端行为

**签名错误时的静默兜底** —— 服务端对签名错误不返回明确错误，而是返回：

```json
{"code": 200, "message": "success"}
```

**没有 `data` 字段**是判断签名错误的关键信号。正常响应一定带 `data`。

排查清单：

```
响应是 {"code":200,"message":"success"} 且无 data
  → 签名错误（99% 是这四种原因）
    1. 漏了 query
    2. 多了前导斜杠
    3. 忘了转小写
    4. HMAC_KEY 抄错

响应是 1005 unauthorized
  → 签名正确，缺 token

响应是 1004 invalid email or password
  → 签名正确，凭据错误（登录接口）
```

---

## 附录 A：关键源码文件索引

反编译产物位于 `/tmp/jadxout/sources/`，共 6,069 个类。

| 功能 | 文件 | 说明 |
| --- | --- | --- |
| 签名拦截器 | `defpackage/nw4.java` | 125 行，完整签名逻辑 |
| hex 编码 | `defpackage/zz.java:71-101` + `eh4.java:192` | `%02x` 实现 |
| 字符串拼接 | `defpackage/cw0.java:43-51` | `j()` / `k()` |
| 去前导斜杠 | `defpackage/hm6.java:461` | `m0()` |
| URL 解析 | `defpackage/gc3.java:37-66` | `b()` path / `d()` query |
| nonce 生成 | `defpackage/dy4.java:140-170` | 32 位持久化 |
| uuid 生成 | `defpackage/v12.java:29-33` | UUID 去连字符 |
| 线路枚举 | `com/picacg/domain/model/RouteTarget.java` | 7 条线路 |
| 内置 IP | `defpackage/dc2.java:5-7` | IPv4 + IPv6 |
| IP 优先级 | `defpackage/dc2.java:9-30` | HINT→SYSTEM→BUILTIN |
| DoH 列表 | `defpackage/mb2.java:5` | 三路解析器 |
| 线路下发 | `defpackage/ch6.java` | `dns/resolve` |
| 动漫接口 | `defpackage/f54.java` | MacCMS |
| 动漫基址 | `defpackage/os1.java:455` | `maccms/json/baofeng/` |
| 播放解析 | `defpackage/r45.java:127-152` | `G()` 方法 |
| 主 API | `defpackage/mw4.java` | 全部端点 |
| 子域名 | `com/picacg/domain/model/Subdomain.java` | 7 个前缀 |
| 伪装路由 | `com/picacg/ui/screens/disguise/AnimeRoute*.java` | 8 个路由 |

## 附录 B：实测样本

| 文件 | 内容 | 大小 |
| --- | --- | --- |
| `anim.json` | MacCMS 列表响应 | 46,746 bytes |
| `det.json` | MacCMS 详情响应 | 3,954 bytes |
| `ep1.m3u8` | 单集 HLS 清单 | 29,003 bytes |
| `seg0.ts` | 单个 TS 分片 | 1,478,808 bytes |

## 附录 C：验证状态汇总

| 项目 | 状态 | 证据 |
| --- | --- | --- |
| HMAC_KEY 提取 | ✅ 已验证 | dex 字节级比对 + 网络实测 |
| API_KEY 提取 | ✅ 已验证 | dex 原文 + 签名通过 |
| 签名算法 | ✅ 已验证 | `1004` 响应 |
| 签名含 query | ✅ 已验证 | 加 query 后签名失效 |
| 前导斜杠处理 | ✅ 已验证 | 源码 + 双向对照 |
| nonce 持久化 | ✅ 已确认 | 源码 `SharedPreferences` |
| 线路枚举 | ✅ 已确认 | 源码枚举值 |
| 内置 IP | ✅ 已确认 | 源码常量 |
| MacCMS 接口 | ✅ 实测可用 | HTTP 200 |
| 动漫总量 | ✅ 实测确认 | 175,059 条 |
| HLS 无加密 | ✅ 实测确认 | 无 `EXT-X-KEY` |
| TS 直下 | ✅ 实测确认 | 0x47 同步字节 |
| AI 模块 | ⚠️ 部分 | 仅 3 个类，需抓包补充 |
| iOS 端功能 | ⚠️ 未深入 | Flutter AOT，需专用工具 |

---

*文档生成：2026-12-07*
*反编译目标：PicACG v2.6.80 (versionCode 20250144)*
