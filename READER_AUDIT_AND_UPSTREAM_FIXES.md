# 阅读功能问题审查与上游更新参考

**审查日期：** 2026-12-03  
**审查范围：** `/reader` 生产路由、ReaderV2 阅读视口、章节/页码状态、阅读记录及离线下载回读  
**结论：** 确认 3 项问题，另有 3 项需进一步复现的风险。下文只提炼上游项目的定位思路和修复方向，不移植其实现。

## 上游项目近期更新

### HaKa Comic

[1.2.8](https://github.com/raoxwup/haka_comic/releases/tag/1.2.8) 于 2026-12-03 发布。与阅读功能相关的改动包括：

- 阅读页的“下一章”按钮可长按后拖动到合适位置。相关提交 [179cf81](https://github.com/raoxwup/haka_comic/commit/179cf81) 同时补了手势测试，验证长按前的普通滑动不会误移动按钮。
- 深色主题下可调暗漫画画面，默认开启，并可在阅读设置中关闭。相关提交 [d66af7e](https://github.com/raoxwup/haka_comic/commit/d66af7e)。
- 同一版本还更新了 Flutter SDK；近期提交也包含桌面标题栏跟随主题、Android/Windows/Linux 构建修复等内容。这些属于平台适配，不是本次发现的阅读缺陷。

其中可供 JoyComic 评估的是交互需求和回归测试边界；可拖动按钮、暗色蒙层属于功能改进，不应与当前 BUG 混为一类。

### PicaComic

截至审查日，最新 Release 为 [v4.2.11](https://github.com/Pacalini/PicaComic/releases/tag/v4.2.11)，于 2026-04-06 发布；更新说明包括修复 JM 搜索、修复 nhentai 若干功能、修复下载预期页数与实际页数不符，以及改进 Hitomi 语言筛选。

Release 后主分支还有 2026-05-18 的 [a9c896d](https://github.com/Pacalini/PicaComic/commit/a9c896d)：修复 JM 漫画图片书签的 `RangeError`，改动针对的是以列表索引代替章节顺序造成的边界问题。可借鉴的定位原则是检查“位置索引”和“业务顺序”是否被混用。

较早的 [7ece585](https://github.com/Pacalini/PicaComic/commit/7ece585) 处理空下载数据：空响应不应被写成可用的下载页。JoyComic 当前新下载请求已经检查空响应；仍需补查旧数据恢复和已有文件校验。

## JoyComic 审查结果

优先级说明：**P1** 表示会阻断主要阅读路径或某种正式支持的阅读模式；**P2** 表示特定模式、异常状态或恢复路径下会损坏体验/状态。

| 编号 | 问题现象 | 涉及文件/模块 | 可能原因 | 影响范围 | 参考修复思路 | 处理优先级 |
|---|---|---|---|---|---|---|
| R-01 | **已确认：双页模式到达最后一屏后，再翻页可能停在末屏而不切换下一章。**双页进度滑块也存在屏号/单页号的换算不对称。 | `lib/views/reader/providers/reader_provider.dart:208-212, 661, 706-741`；`lib/views/reader_v2/viewports/reader_v2_paged.dart:90-91` | `_pageNo` 保存原始单页索引；双页模式的 `pageNo` 与 `pageCount` 是屏号/屏数。但末屏判断把原始索引 `_pageNo` 与屏数 `pageCount` 比较，末屏通常无法命中切章分支。滑块输入屏号，而 `onPageNoChanged` 按原始页号保存。 | 三种双页模式；章节末尾手动翻页、键盘翻页和自动翻页；滑块拖动后的页码/恢复点。 | 明确区分“原始单页索引”和“双页屏号”，集中处理两者换算；末屏判断统一在屏号语义下进行。用 1、2、奇数和偶数页数覆盖最后一屏、切章与滑块回读。参考 PicaComic #260 的索引/业务顺序排查思路，不复制代码。 | **P1** |
| R-02 | **已确认：生产阅读路由没有缩放/平移手势。** | `lib/main.dart:181-190`；`lib/views/reader_v2/viewports/reader_v2_paged.dart`；`lib/views/reader_v2/viewports/reader_v2_vertical.dart`；`lib/views/reader_v2/widgets/reader_v2_page_image.dart:190` | `/reader` 使用 ReaderV2；两个视口最终显示普通 `Image`，没有缩放/平移手势处理。仓库 README 将缩放列为阅读能力，当前生产路径与该说明不一致。 | 所有阅读模式；手机上放大细小文字、局部画面或查看双页内容。 | 在生产使用的页面渲染器中恢复缩放与平移，并明确与横向翻页、竖向滚动、点击工具栏之间的手势优先级；分别测试单页、双页和连续模式。 | **P2** |
| R-03 | **已确认：切章后阅读历史的总页数可能短暂或持续显示上一章的页数。** | `lib/views/reader/providers/reader_provider.dart:470-481, 510-528`；`lib/views/history/history_page.dart:180-182` | `go()` 将章节改为目标章节后立即安排阅读记录保存，但旧 `_images` 会保留到新章节加载成功；记录构造直接使用 `_images.length`。新章节加载超过 debounce 时间或失败时，目标章节记录可能带上旧章节页数。 | 阅读历史里的当前页/总页数；慢网络、章节加载错误或加载期间退出阅读器时更明显。 | 让页数与对应章节的成功加载状态绑定；切章时重置该章节页数，或按章节身份维护已加载页数。补测慢加载、失败、快速成功和 dispose 时的记录内容。 | **P2** |
| R-04 | **疑似：横向自动翻页遇到章节加载错误后，可能继续操作已脱离视口的 PageController。** | `lib/views/reader/providers/reader_provider.dart:727-748, 801-808`；`lib/views/reader_v2/reader_v2.dart:172-183` | 定时翻页只在 `loading` 状态暂停，没有排除 `error`；ReaderV2 出错时以错误页替换翻页视口。下一次定时回调仍可能调用 `nextPage()`，而 `pageTurnForHorizontal()` 未先检查 PageController 是否仍有客户端。判断基于状态转换路径，尚未用 Widget 测试复现异常。 | 开启自动翻页后，在横向模式切章且新章节请求失败的场景；单页和双页模式。 | 明确加载中/错误态的自动翻页生命周期；无有效视口时暂停或停止，重试成功后再按产品预期恢复。增加“自动翻页 → 切章 → 网络失败 → 定时器回调”的 Widget/Provider 回归测试。 | **P2（疑似）** |
| R-05 | **疑似：竖向连续模式恢复较后页时，图片尺寸加载后可能引起页位漂移。** | `lib/views/reader_v2/viewports/reader_v2_vertical.dart:68-101, 188-209`；`lib/views/reader_v2/reader_v2_controller.dart:64-82`；`lib/views/reader_v2/widgets/reader_v2_page_image.dart:175-180` | 恢复位置按每页高度估算并累加；未取得尺寸时使用默认比例，图片解码后又以真实比例更新列表高度。滚动位置按像素保存，尺寸变化可能改变同一像素位置对应的页索引。现有视口测试使用固定比例图片，不能排除混合长宽比章节中的漂移，因此标记为疑似。 | 竖向模式恢复阅读进度、跳转到较后页，以及页面长宽比差异较大的章节。 | 用“页索引 + 页内偏移”作为恢复锚点；图片尺寸更新后保持阅读锚点，而非只保留绝对像素偏移。增加混合长图/横图和恢复到中后段页码的测试。 | **P2（疑似）** |
| R-06 | **疑似：离线下载恢复可能把旧空文件或损坏文件当作完整页，导致离线阅读反复失败且不触发重下。** | `lib/foundation/download_manager.dart:234-286, 369-380, 426-468, 669-692`；`lib/views/reader/state/comic_state.dart:84-105` | 新下载流程已拒绝空响应，但 `_contiguousPageCount()` 只看文件是否存在，`_hasAllPages()` 据此认定章节完整；旧版单文件迁移也没有验证文件内容。旧数据、迁移数据或本地损坏文件可能被当成有效页。该路径需要用实际旧数据/损坏文件进一步复现。 | 旧版下载迁移、任务恢复、已完成任务文件损坏后再次离线阅读。 | 对恢复时已有文件校验长度及可识别的图片内容；无效文件应失效并重新下载，而不是继续标为完成。参考 PicaComic 对空下载数据的防护方向；JoyComic 新下载响应的空值检查应保留。 | **P2（疑似）** |

## 建议处理顺序

1. **先修 R-01**：双页阅读在章节边界无法前进，直接阻断正式支持的阅读模式。
2. **随后处理 R-02、R-03**：恢复生产阅读页缩放能力，并修正切章后阅读记录的页数来源。
3. **验证 R-04**：以自动翻页和章节请求失败组合测试确认是否会操作脱离的 PageController；若复现，加入状态门控。
4. **针对 R-05、R-06 补针对性测试**：用混合图像比例验证垂直恢复锚点，用空/损坏的历史下载验证恢复与重试策略；确认后再定实现范围。

## 已执行的验证

审查期间运行了以下现有测试文件：

```sh
flutter test test/reader_provider_test.dart test/reader_v2_viewport_test.dart test/reader_v2_scheduler_test.dart test/reader_v2_image_test.dart test/reader_v2_route_test.dart test/download_manager_logic_test.dart
```

- `test/reader_provider_test.dart`
- `test/reader_v2_viewport_test.dart`
- `test/reader_v2_scheduler_test.dart`
- `test/reader_v2_image_test.dart`
- `test/reader_v2_route_test.dart`
- `test/download_manager_logic_test.dart`

**结果：47 个测试通过。** 这些通过结果说明现有覆盖范围内未发现回归；它们没有验证 R-01 的双页末屏章节切换、R-02 缩放手势，也未验证 R-04 至 R-06 标注的异常状态和恢复场景。

## 参考链接

- [HaKa Comic 1.2.8 发布说明](https://github.com/raoxwup/haka_comic/releases/tag/1.2.8)
- [HaKa Comic：深色模式调暗漫画](https://github.com/raoxwup/haka_comic/commit/d66af7e)
- [HaKa Comic：长按拖动下一章按钮及手势测试](https://github.com/raoxwup/haka_comic/commit/179cf81)
- [PicaComic v4.2.11 发布说明](https://github.com/Pacalini/PicaComic/releases/tag/v4.2.11)
- [PicaComic：修复 JM 书签图片越界](https://github.com/Pacalini/PicaComic/commit/a9c896d)
- [PicaComic：空下载数据不写入文件](https://github.com/Pacalini/PicaComic/commit/7ece585)
