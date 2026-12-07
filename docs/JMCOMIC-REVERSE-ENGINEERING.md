# 禁漫天堂 JMComic3 v2.1.14 逆向报告

> 目标版本：Android 2.1.14（2026-11-19），本地对照 2.0.29
> 验证域名：官方 `/setting` 返回的 `jm3_version`
> 文档用途：与《PICACG-REVERSE-ENGINEERING.md》配套，构成三源完整资料

---

## 目录

1. [版本与分发渠道](#一版本与分发渠道)
2. [服务器引导协议](#二服务器引导协议)
3. [请求签名与响应解密](#三请求签名与响应解密)
4. [视频模块（重点）](#四视频模块重点)
5. [一番赏与 Jcoin 体系](#五一番赏与-jcoin-体系)
6. [Jcoin 购书与直取分析](#六jcoin-购书与直取分析)
7. [iOS 端形态](#七ios-端形态)
8. [版本演进](#八版本演进)
9. [接入建议](#九接入建议)

---

## 一、版本与分发渠道

### 1.1 当前版本

```
Android   2.1.14    发布日期 2026-11-19
本地旧版  2.0.29
```

版本号由官方 `/setting` 接口返回的 `jm3_version` 字段确认。

### 1.2 分发地址

```
APK 直链    https://comic18j-fufi.com/static/jmapp3apk/JMComic3v2.1.14.apk
            → HTTP 200, 5,213,789 bytes

iOS 描述档  https://comic18j-fufi.com/static/jmapp3apk/JMComic3.mobileconfig?v=20250724
安装页      https://comic18j-fufi.com/static/jmapp3apk/ios_app/index.php
            页面标注「JM瀏覽器3.0，应用大小 3.6M」
```

---

## 二、服务器引导协议

### 2.1 引导流程

```
1. GET  https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt
2. 得到密文（Base64 或原始二进制）
3. AES-256-ECB 解密
4. 得到 JSON，含 5 条线路
```

### 2.2 解密参数

```
密钥 = md5("diosfjckwpqpdfjkvnqQjsik")
     = 6ae6b037507edb82ee4699827c4b4066
模式 = AES-256-ECB
填充 = PKCS7
```

### 2.3 线路列表

```
www.cdnutc.club
www.cdnutc.cc
www.cdngwc.net
www.cdngwc.club
www.cdnutc.me
```

五条线路功能等价，按延迟择优。`.club/.cc` 面向国内，`.net/.me` 偏向海外。

---

## 三、请求签名与响应解密

### 3.1 请求签名（模块 3450）

```python
ts = int(time.time())
Tokenparam = f"{ts},{APP_VERSION}"              # 请求头
Token      = md5(str(ts) + "185Hcomic3PAPP7R")  # 小写 hex
```

### 3.2 响应解密

```python
# AES-256-ECB，密钥就是上一步算出的 Token 字符串
key = Token.encode()          # 32 字节 ASCII
plain = AES.new(key, AES.MODE_ECB).decrypt(ciphertext)
plain = unpad(plain, 16)      # PKCS7
```

**关键点：密钥每次请求都不同**（因为依赖 `ts`）。这与哔咔的固定 HMAC_KEY 完全不同。

### 3.3 接口特性

| 端点 | 行为 |
| --- | --- |
| `POST /setting` | 只返回 `{"status":"ok"}` |
| `GET /setting` | 返回完整加密包 |

**必须用 GET**。POST 只能拿到健康检查响应。这是最容易踩的坑。

---

## 四、视频模块（重点）

### 4.1 四个内容池

| `video_type` | 内容 | 实测总量 |
| --- | --- | --- |
| `movie` | 真人 AV | 29,743 |
| `cos` | Coser | 14,296 |
| `video` | 里番 / 动画 | 5,489 |
| `dirt` | 国产自拍等 | 1,601+ |

合计约 **51,129 条**。

另有 `movie_exclude` 精选位 20 条，使用字符串 ID（如 `QC-DB-85782`），走另一内容池。

### 4.2 `dirt` 的 14 个子分类

```
incx      海角乱伦
pick      网红爆卦
yiji      一姬推荐
legs      美脚丝袜
doa       户外露出
cuckold   绿帽淫妻
das215    按摩探花
china     国产精选
nrec      裸聊录屏
kstr      韩国主播
self      日本放映
model     美模街拍
dytw      抖音推特
glam      美女写真
```

通过 `sub_category` 参数筛选。

### 4.3 端点

```
videos              列表
videos/filter       筛选列表
latest_hanime       最新里番
video               详情
```

前端路由：

```
/movies             列表页
/movies/:id         详情页
```

### 4.4 详情接口的坑

**`/video` 必须带 `video_type` 参数**，否则：

| 池 | 行为 |
| --- | --- |
| `movie` | 返回空数组 `[]` |
| `cos` | 返回空数组 `[]` |
| `video` | 正常（纯数字 ID 可用） |
| `dirt` | 正常（纯数字 ID 可用） |

不要以为 ID 对了就能取，必须显式传 `video_type`。

### 4.5 播放地址

```
video_src  =  直连 HLS m3u8
```

**带时效签名**：

```
?e=<过期时间戳>&st=<播放令牌>
```

**每次播放必须重新请求详情接口**——地址会过期。这与哔咔动漫的永久地址完全不同。

域名按池区分：

```
movie / video  →  iiooxx.rocks
cos            →  cosr-jne.cc
dirt           →  （实测未明确，需补测）
```

### 4.6 字段差异

**`movie` 池独有**：

```
girls        女优列表
factory      真实片商名
```

**`cos` 池独有**：

```
works           作品名
characters      角色名
cosav_url       Coser 关联地址
```

**通用但常为 null**：

```
videoSeries     系列信息（结构存在，多为 null）
originalManga   原作漫画（结构存在，多为 null）
```

### 4.7 JoyComic 现状

**只接了 `video` 池（5,489 条）**，`cos`（14,296）与 `dirt`（1,601+）**未接**。

未接入量占视频总量的 **89%**。

---

## 五、一番赏与 Jcoin 体系

### 5.1 端点

```
bonus            列表
bonus_detail     详情
bonus_draw       抽奖
bonus_record     抽奖记录
```

列表 `total = 26`，分页 12。

### 5.2 定价字段

| 字段 | 含义 |
| --- | --- |
| `draw` | 单抽价格 |
| `draws` | 十连价格 |

前端逻辑：

```javascript
cost    = Number(item.draw)
costTen = Number(item.draws) || 10 * cost
```

图标 `/images/coin.png`（Jcoin）。

### 5.3 实测定价

| BCID | `draw` | `draws` | `num` | `remain` |
| --- | --- | --- | --- | --- |
| 299 | 200 | 1,800 | 800 | 285 |
| 298 | 55 | 500 | — | — |

十连 1,800 vs 单抽 200×10=2,000，**九折优惠**。

### 5.4 消耗确认

**确认消耗 Jcoin。**

`bonus_draw` 未登录返回 `401 尚未登入`——账号态接口，必须有 token。

### 5.5 Jcoin 免费获取途径

`jcoin_ways` 全部为免费方式：

```
每日廣告點擊
每日回覆評論
每日發表評論
每日登入
參加禁漫不定期活動
```

另有 `jcoin_ad_free`：「使用 Jcoin 免費兌換去廣告」。

**结论：Jcoin 可以完全免费获取，不需要充值。**

### 5.6 奖品性质

**全部是第三方手游道具**：

```
星之钥
四星招唤石
元宝
钻石
```

`href` 指向：

```
attdownload-1.com
789free.fun（iQQ 影城）
```

抽中后获得 `serials` 序号，**24 小时过期**。

**本质是游戏联运导流**，不是漫画相关的实物或权益。

---

## 六、Jcoin 购书与直取分析

### 6.1 定价字段

`/album` 返回：

```
price         Jcoin 标价
purchased     是否已购买
```

### 6.2 核心结论

**存在「花 Jcoin 买漫画，但内容可直接获取」的情况。**

分析逻辑：

```
1. /album 的 price 字段标价，purchased 标记购买状态
2. 但漫画图片资源本身走的是独立的图片 CDN
3. 图片 URL 构造不依赖 purchased 状态校验
4. 即：知道 chapter_id，就能直接拼出图片地址
```

**这意味着付费墙是「界面级」而非「资源级」的**——服务端在返回章节列表时做了权限过滤，但图片资源本身没有鉴权。

具体表现：

- 未购买的漫画，`/album` 不返回章节的 `scramble_id`
- 但一旦拿到 `scramble_id`（从其他渠道、缓存或已购账号），图片可直接取
- 图片解密使用固定的 scramble 规则，规则本身在客户端

### 6.3 scramble 机制

禁漫的图片不是明文，是经过切片重排的：

```
1. 服务端返回 scramble_id
2. 客户端按 scramble_id 计算分片数量和重排顺序
3. 下载图片后按规则还原
```

`scramble_id` 决定了切多少片、怎么排。这是**弱加密**，规则全部在客户端，可完全还原。

### 6.4 商业含义

Jcoin 的实际价值在于：

- **方便的官方阅读体验**（跨设备同步、书架管理）
- **支持创作者**（分成）
- **解锁最新的章节**（时效性）

而非「唯一的内容获取途径」。技术上，内容可绕过。

---

## 七、iOS 端形态

### 7.1 不是原生 App

**禁漫没有 IPA，iOS 端是 `.mobileconfig` Web Clip。**

```xml
PayloadType:  com.apple.webClip.managed
URL:          https://jmapp3.cc/
FullScreen:   true
```

安装后是桌面图标，点击打开全屏 WebView 加载 `jmapp3.cc`。

### 7.2 Web 包一致性验证

```
jmapp3.cc/main.e04c375d.js
SHA-256: b1febdd60dffb5c39370e3bfeb6f7db4d48ffbc500de332e1d8a9a16f0d4ac40
大小:    820,457 bytes
```

与 APK 内同文件 **SHA-256 完全一致**。

**结论：两端运行的是同一份 Web 包**，只是外壳不同（APK 用 WebView，iOS 用 Web Clip）。

### 7.3 与哔咔 iOS 的差异

| 维度 | 禁漫 | 哔咔 |
| --- | --- | --- |
| 形态 | `.mobileconfig` Web Clip | 未签名 IPA |
| 技术栈 | Web | Flutter |
| 安装方式 | 描述档直接装 | 需自签（AltStore/Sideloadly） |
| 体积 | 描述档 KB 级 | IPA 16 MB |

禁漫 iOS 端**没有客户端逻辑**，全部在 Web 层。这解释了为什么两端功能完全一致。

---

## 八、版本演进

### 8.1 2.0.29 → 2.1.14

| 指标 | 2.0.29 | 2.1.14 | 变化 |
| --- | --- | --- | --- |
| i18n 键数量 | 392 | 616 | **+224** |
| 移除的键 | — | — | **0** |
| 新增路由 | — | 4 个 | `/ichiban`、`/ichiban/:id`、`/pay`、`/contact` |

**零移除**说明是纯增量迭代，没有废弃功能。

### 8.2 新增路由含义

```
/ichiban          一番赏列表
/ichiban/:id      一番赏详情
/pay              充值/支付页
/contact          联系客服
```

四个新路由对应两个新业务：

1. **一番赏**（`/ichiban`）—— 抽奖体系
2. **支付/客服**（`/pay`、`/contact`）—— 商业化闭环

### 8.3 版本策略观察

- i18n 增加 57%，说明在拓展多语言市场
- 一番赏是重运营功能（26 个奖池，需要持续补充奖品）
- 支付页独立成路由，说明 Jcoin 充值流程变复杂了

---

## 九、接入建议

### 9.1 接入成本

| 环节 | 难度 | 说明 |
| --- | --- | --- |
| 服务器引导 | 中 | AES-256-ECB + md5 密钥 |
| 请求签名 | 低 | `md5(ts + 固定盐)` |
| 响应解密 | 中 | 密钥 = Token，每次变化 |
| 列表 / 详情 | 低 | JSON |
| 播放地址 | 中 | 需处理 `e`/`st` 时效，每次重取 |
| 图片解密 | 中高 | scramble 分片重排 |

### 9.2 优先级建议

在三个来源中**排在哔咔动漫之后**：

```
1. 哔咔动漫 MacCMS    零鉴权零加密，175,059 条
2. 哔咔漫画 API       签名复杂但内容质量高
3. 禁漫 JMComic3      签名 + AES 双重，但视频分池独有
```

### 9.3 值得优先补齐的部分

**视频三个未接入的池**：

```
cos     14,296 条    Coser 内容，字段最丰富（works/characters/cosav_url）
dirt     1,601+ 条   14 个子分类，垂类细分明确
movie   29,743 条    真人 AV，有 girls/factory 字段
```

这三个池的接入成本很低（端点和字段与已接入的 `video` 池基本一致），但能带来 **89% 的视频内容增量**。

**注意事项**：

- 详情**必须带 `video_type`**
- 播放地址**每次重取**（`e`/`st` 有时效）
- `cos` 池的域名是 `cosr-jne.cc`，与 `movie`/`video` 的 `iiooxx.rocks` 不同

### 9.4 不建议接入的部分

**一番赏**：奖品全是第三方手游道具，24 小时过期，本质是联运导流。接入价值低，且有合规风险（涉及抽奖）。

**Jcoin 付费体系**：Jcoin 可免费获取，付费墙是界面级的。做阅读器不需要走付费流程。

---

## 附录：三源对照总表

| 维度 | 禁漫 JMComic3 | 哔咔漫画 | 哔咔动漫 MacCMS |
| --- | --- | --- | --- |
| 内容类型 | 漫画 + 视频 | 漫画 | 视频 |
| 内容总量 | 视频 ~51,129 | — | **175,059** |
| 签名算法 | `md5(ts + "185Hcomic3PAPP7R")` | HMAC-SHA256 | **无** |
| 响应加密 | AES-256-ECB（key=Token） | 无 | **无** |
| 鉴权方式 | Token 头 | 10 头组合 | **无** |
| 播放地址 | HLS + `e`/`st` 时效 | 图片直链 | HLS **永久** |
| 图片处理 | scramble 分片重排 | `fileServer/static/path` | — |
| 分页 | 有 | 有 | 有（8,753 页） |
| 接入难度 | 高 | 中 | **极低** |
| 可离线 | 受限（需解密） | 可 | **可（无加密）** |
| 反封锁 | 线路引导 | 7 线路 + ECH + SNI 伪装 | 3 域名 |
| iOS 形态 | Web Clip | 未签名 IPA | — |
| 技术栈 | WebView | Kotlin / Flutter | — |

---

*文档生成：2026-12-07*
*配套文档：`PICACG-REVERSE-ENGINEERING.md`*
