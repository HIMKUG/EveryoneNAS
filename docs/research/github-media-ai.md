# EveryoneNAS · 私人影音、资料助手与下载自动化

2026-12-13，按第 6、8、9 类需求对照当前工作树。建议优先让播放器自动选择正确字幕、让资料问答能定位原文、让异常下载给出下一步操作。三项都能复用现有入口。

## 筛选与核验

按北京时间 2025-12-13 至 2026-12-13 取近一年窗口，截至 2026-12-13 03:24。主表筛选窗口内新建、累计至少 1,000 星且有窗口内代码提交的仓库，选取 7 个与实际功能相符的样本。另列 3 个更早创建且窗口内仍活跃的成熟项目。没有对所有 GitHub 仓库做全量排名。

累计星数、创建时间和最近推送来自 [GitHub 仓库查询](https://api.github.com/search/repositories?q=repo%3ASilo-Server%2Fsilo-server%20repo%3Abjarneo%2Fcliamp%20repo%3Amrsibe%2FKnowNote%20repo%3AcodedogQBY%2FReadAny%20repo%3AFortoGraphy%2Fprism-download-manager%20repo%3AAnInsomniacy%2Frayburst%20repo%3Ajellyfin%2Fjellyfin%20repo%3Anashsu%2Fllm_wiki%20repo%3Ainfiniflow%2Fragflow%20repo%3Ayt-dlp%2Fyt-dlp) 的单次响应，服务器时间为 2026-12-12 19:24:08 UTC。星数会变化，不能据此推算年度新增星数。表中各日期按 UTC 显示，推送日期可能来自非默认分支。提交日期取 GitHub 插件返回的提交记录，SHA 链接及源码链接均含完整 40 位哈希。许可证来自对应提交的根目录 LICENSE，打包组件单独核对。

### 窗口内新建

| 类别 | 项目 | 累计星数 | 创建日期 | 最近推送 | 取样提交日期及 SHA | 仓库许可 |
| --- | --- | ---: | --- | --- | --- | --- |
| 6 | [bjarneo/cliamp](https://github.com/bjarneo/cliamp) | 4,792 | 2026-02-24 | 2026-12-12 | 2026-12-12 · [`974ee2911a`](https://github.com/bjarneo/cliamp/commit/974ee2911af1492356dd01208f78eca6475a4223) | [MIT](https://github.com/bjarneo/cliamp/blob/974ee2911af1492356dd01208f78eca6475a4223/LICENSE) |
| 6 | [Silo-Server/silo-server](https://github.com/Silo-Server/silo-server) | 1,371 | 2026-05-23 | 2026-12-12 | 2026-12-12 · [`80b6c98692`](https://github.com/Silo-Server/silo-server/commit/80b6c9869284438aac11cf7262c474d5114a13bd) | [AGPL-3.0-or-later †](https://github.com/Silo-Server/silo-server/blob/80b6c9869284438aac11cf7262c474d5114a13bd/LICENSE) |
| 8 | [nashsu/llm_wiki](https://github.com/nashsu/llm_wiki) | 22,225 | 2026-04-08 | 2026-10-21 | 2026-10-21 · [`e08cfce65a`](https://github.com/nashsu/llm_wiki/commit/e08cfce65aad8b76b13546a081c1a8d4422b70c3) | [GPL-3.0 ‡](https://github.com/nashsu/llm_wiki/blob/e08cfce65aad8b76b13546a081c1a8d4422b70c3/LICENSE) |
| 8 | [codedogQBY/ReadAny](https://github.com/codedogQBY/ReadAny) | 3,080 | 2026-02-25 | 2026-12-02 | 2026-12-01 · [`0ae7b6b283`](https://github.com/codedogQBY/ReadAny/commit/0ae7b6b28330dbb046279af7ac189821ca3b8bda) | [GPL-3.0-or-later ‡](https://github.com/codedogQBY/ReadAny/blob/0ae7b6b28330dbb046279af7ac189821ca3b8bda/LICENSE) |
| 8 | [mrsibe/KnowNote](https://github.com/mrsibe/KnowNote) | 1,180 | 2025-12-15 | 2026-10-02 | 2026-10-02 · [`afbd1a51f6`](https://github.com/mrsibe/KnowNote/commit/afbd1a51f6da2c78ae1a0f28caf8fd391d7c1d1a) | [GPL-3.0](https://github.com/mrsibe/KnowNote/blob/afbd1a51f6da2c78ae1a0f28caf8fd391d7c1d1a/LICENSE) |
| 9 | [AnInsomniacy/rayburst](https://github.com/AnInsomniacy/rayburst) | 11,948 | 2026-03-04 | 2026-12-07 | 2026-12-07 · [`e0334ecece`](https://github.com/AnInsomniacy/rayburst/commit/e0334ececef2ca0054526900308b38b768dc3281) | [MIT](https://github.com/AnInsomniacy/rayburst/blob/e0334ececef2ca0054526900308b38b768dc3281/LICENSE) |
| 9 | [FortoGraphy/prism-download-manager](https://github.com/FortoGraphy/prism-download-manager) | 4,332 | 2026-10-15 | 2026-12-11 | 2026-12-10 · [`7a413e5815`](https://github.com/FortoGraphy/prism-download-manager/commit/7a413e581576d5ff87fc05fb6ac05c9824edbd7c) | [MIT](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/LICENSE) |

† [Silo 的许可说明](https://github.com/Silo-Server/silo-server/blob/80b6c9869284438aac11cf7262c474d5114a13bd/README.md#L203-L209)另列平台 SDK 例外及商标说明。‡ GitHub 的 SPDX 字段对 LLM Wiki 和 ReadAny 均返回 NOASSERTION，分别按根许可正文中的 GPL v3 和明确的 v3 或以后版本列示。[Prism 说明](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/README.md#L213-L217)区分自身代码与第三方组件。

### 更早创建的活跃项目

| 类别 | 项目 | 累计星数 | 创建日期 | 最近推送 | 取样提交日期及 SHA | 仓库许可 |
| --- | --- | ---: | --- | --- | --- | --- |
| 6 | [jellyfin/jellyfin](https://github.com/jellyfin/jellyfin) | 60,425 | 2018-12-09 | 2026-12-11 | 2026-12-11 · [`645b8138e9`](https://github.com/jellyfin/jellyfin/commit/645b8138e9a5619627a0a14fbdd4e9187b23d749) | [GPL-2.0](https://github.com/jellyfin/jellyfin/blob/645b8138e9a5619627a0a14fbdd4e9187b23d749/LICENSE) |
| 8 | [infiniflow/ragflow](https://github.com/infiniflow/ragflow) | 95,479 | 2023-12-12 | 2026-12-12 | 2026-12-12 · [`1d0326ddf3`](https://github.com/infiniflow/ragflow/commit/1d0326ddf313fc0f4e8fe42b7c5738bf5f198648) | [Apache-2.0](https://github.com/infiniflow/ragflow/blob/1d0326ddf313fc0f4e8fe42b7c5738bf5f198648/LICENSE) |
| 9 | [yt-dlp/yt-dlp](https://github.com/yt-dlp/yt-dlp) | 214,950 | 2020-10-26 | 2026-12-12 | 2026-12-12 · [`232f3b1321`](https://github.com/yt-dlp/yt-dlp/commit/232f3b1321b3b92f493940593e25cb40efa48f82) | [Unlicense](https://github.com/yt-dlp/yt-dlp/blob/232f3b1321b3b92f493940593e25cb40efa48f82/LICENSE) |

[yt-dlp 的发布说明](https://github.com/yt-dlp/yt-dlp/blob/232f3b1321b3b92f493940593e25cb40efa48f82/README.md#L139-L144)指出部分打包的二进制含有不同授权的依赖。本文仅提炼产品机制，未导入外部项目代码、模型或发布包，未进行安装性能横测。

## 6　私人影音

### 识别媒体及其外部字幕

[Silo 的文件名匹配](https://github.com/Silo-Server/silo-server/blob/80b6c9869284438aac11cf7262c474d5114a13bd/internal/naming/subtitle.go#L17-L35)逐个检查点号边界并忽略大小写比较完整片名，避免把 `MovieExtra` 当成 `Movie` 的字幕，也能正确处理带点号的片名。[字幕标记解析](https://github.com/Silo-Server/silo-server/blob/80b6c9869284438aac11cf7262c474d5114a13bd/internal/naming/subtitle.go#L90-L127)逐词识别语言、强制显示及听障标记，允许标记在语言之前。单独的 `hi` 可表示印地语，和已识别语言共存时才作听障提示。[Jellyfin 的外部流解析](https://github.com/jellyfin/jellyfin/blob/645b8138e9a5619627a0a14fbdd4e9187b23d749/MediaBrowser.Providers/MediaInfo/MediaInfoResolver.cs#L97-L135)会遍历候选媒体流，合并文件名与探测到的流标记。

本地 [files.dart](../../flutter_app/lib/features/library/files.dart) 的 `subtitleLanguage` 已限制同目录、完整片名及点号边界，[portal.dart](../../flutter_app/lib/features/library/portal.dart) 已生成多个网页字幕轨并转换小型 SRT。现有处理要求语言处于第一段，默认选首个匹配，未把强制和听障标记独立作为选择条件。建议先按用户上次选择和当前语言排序，再考虑显式默认轨，其余轨保留手动切换。自动匹配不得扩大共享范围。

### 跨端继续播放

[cliamp 的播放状态](https://github.com/bjarneo/cliamp/blob/974ee2911af1492356dd01208f78eca6475a4223/internal/resume/resume.go#L15-L71)记录媒体路径、进度、播放列表、上下文及当前位置，原子写入，读取失败返回空状态。可复用这种“内容 + 播放环境”的思路。我们的 [actions.dart](../../flutter_app/lib/features/library/actions.dart) 支持按系列浏览、片段跳转、调用 FFmpeg 生成文件，[media.dart](../../flutter_app/lib/features/library/media.dart) 可匹配本地封面与 TVmaze 剧集。网页播放已处理完播归零及多端进度冲突，后续可把播放队列、当前项、倍速和上次字幕选择同存。按成员和媒体版本隔离，不把绝对路径暴露给浏览器。当前离线转换与按客户端能力实时转码分别验收。

**建议用例**　同一目录放入 `A.B.mp4`、`A.B.zh-Hans.srt`、`A.B.forced.en.vtt`、`A.BExtra.en.srt`，只出现两条正确字幕。手机暂停，电脑继续，手机旧页面晚到的写入不得回退进度。重复播放已结束视频应从零开始。

## 8　AI 私人资料助手

### 把命中的句子带回原文

[ReadAny 的分段器](https://github.com/codedogQBY/ReadAny/blob/0ae7b6b28330dbb046279af7ac189821ca3b8bda/packages/core/src/rag/chunker.ts#L29-L121)按章节和文本段累积内容，达到预算后保留上下文重叠。[片段记录](https://github.com/codedogQBY/ReadAny/blob/0ae7b6b28330dbb046279af7ac189821ca3b8bda/packages/core/src/rag/chunker.ts#L126-L146)保存书籍、章节、首尾定位符和段内定位符。这样在回答处点击引用，阅读器能回到对应段落。[混合检索](https://github.com/codedogQBY/ReadAny/blob/0ae7b6b28330dbb046279af7ac189821ca3b8bda/packages/core/src/rag/search.ts#L237-L301)分别扩大两路候选范围，按片段 ID 汇合向量及 BM25 排名，使用倒数排名融合。[模型身份校验](https://github.com/codedogQBY/ReadAny/blob/0ae7b6b28330dbb046279af7ac189821ca3b8bda/packages/core/src/rag/search.ts#L34-L67)会拒绝不匹配的向量索引，混合模式在向量检索失败时保留 BM25 结果，并说明不可用原因。

[RAGFlow 的回答分句和相似度计算](https://github.com/infiniflow/ragflow/blob/1d0326ddf313fc0f4e8fe42b7c5738bf5f198648/internal/service/citation.go#L122-L166)将答案句子与证据段比较。[引用输出](https://github.com/infiniflow/ragflow/blob/1d0326ddf313fc0f4e8fe42b7c5738bf5f198648/internal/service/citation.go#L197-L239)用本次候选列表中的位置标识证据。借鉴时要区分能跳回原文和真正支持结论这两件事，自动相似度不能证明回答正确。

[LLM Wiki 的增量导入](https://github.com/nashsu/llm_wiki/blob/e08cfce65aad8b76b13546a081c1a8d4422b70c3/src/lib/ingest-cache.ts#L67-L99)核对源内容摘要和上次生成文件是否仍然存在。[KnowNote 的检索评测](https://github.com/mrsibe/KnowNote/blob/afbd1a51f6da2c78ae1a0f28caf8fd391d7c1d1a/docs/eval/retrieval-v1.6.md#L5-L21)在验证集选策略，再用留出的测试集报告效果。可借鉴实验方法，不能把其分数视为本项目的准确率。

### 当前工作树与建议

[tools.dart](../../flutter_app/lib/features/library/tools.dart) 的 `analyze` 目前每份最多保留开头 32,000 字符，[files.dart](../../flutter_app/lib/features/library/files.dart) 的 PDF 抽取有 60 页上限。当前 [retrieval.dart](../../flutter_app/lib/features/library/retrieval.dart) 已按约 820 个 UTF-16 单元切片，步长 720，按中文二元词和英文数字词打分，每份至多取两段，总计八段。问答无命中时不发给模型，模型失败可读原文。摘要模式目前仅从每份的第一段抽取，容易漏掉末尾结论。

1. 先标注索引覆盖率和截断位置。片段携带文件版本、页码或章节、原文范围。点击引用前重新检查该成员的访问权和当前版本，文档变化后标记引用过期。模型返回超范围编号时不生成链接。
2. 摘要模式优先选标题、开头、结论和末尾，资料过多时说明抽样范围。对相同内容的重叠结果去重。无模型时继续显示匹配段和对应位置。
3. 保留本地关键词检索，语义检索按需启用。索引写入模型、维数、文档摘要和解析器版本。模型切换时仅重建受影响的索引。[jobs.dart](../../flutter_app/lib/features/library/jobs.dart) 的 `localAI` 会探测本机 Ollama 和 LM Studio，建议显示选用的模型并允许改选。仅凭回环地址和名称不能确认后端一定离线执行。
4. 对照组固定使用现有关键词评分，比较加入语义召回后中文同义表达、准确编号和无答案问题的表现。记录前五名命中率、引用定位正确率、无答案误答率和延迟分位数，同时保留少量不参与调参的测试问题。

**建议用例**　将答案放在文档末尾、索引截断之后以及两个文件的同名章节中，分别检查摘要覆盖、截断提示和精确跳转。撤销目录授权后，旧引用不得继续读取原件。

## 9　下载与自动化

### 断点验证和失败分类

[Prism 的范围解析](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/crates/prism-engine/src/http/mod.rs#L282-L305)检查区间顺序、总长和溢出，[强 ETag 筛选](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/crates/prism-engine/src/http/mod.rs#L364-L367)排除弱标签。[恢复流程](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/crates/prism-engine/src/http/download.rs#L517-L545)根据断点和剩余空间决定能否继续，优先使用强 ETag，其次是 Last-Modified。两者均缺失时，[重叠校验](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/crates/prism-engine/src/http/download.rs#L584-L622)从本机已落盘分段中选取可比较部分，与远端对应字节核对，发生差异即中断。局部相同无法证明整个文件一致，NAS 仍应保留最终摘要校验。

[Prism 的重试逻辑](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/crates/prism-engine/src/http/download.rs#L83-L108)区分永久和临时错误，按服务器建议或退避延迟重试，停止操作可打断等待。[Rayburst 的错误映射](https://github.com/AnInsomniacy/rayburst/blob/e0334ececef2ca0054526900308b38b768dc3281/src/shared/aria2ErrorCodes.ts#L12-L38)区分网络超时、磁盘满、文件冲突、打开失败等，方便给出用户能执行的操作。

[yt-dlp 的断点处理](https://github.com/yt-dlp/yt-dlp/blob/232f3b1321b3b92f493940593e25cb40efa48f82/yt_dlp/downloader/http.py#L120-L146)会检查服务端是否真正返回所需字节范围。其[部分 416 处理逻辑](https://github.com/yt-dlp/yt-dlp/blob/232f3b1321b3b92f493940593e25cb40efa48f82/yt_dlp/downloader/http.py#L149-L181)在特定场景容忍小于 100 字节的长度差。NAS 的备份与资料下载应要求精确长度，不能照搬该兼容策略。

### 当前工作树与建议

[tools.dart](../../flutter_app/lib/features/library/tools.dart) 的 `newDownload` 已自动带入文件名、上次保存目录和限速，允许延迟执行及输入可选 SHA-256。[jobs.dart](../../flutter_app/lib/features/library/jobs.dart) 的 `download` 已限制 URL 类型，临时文件配合强 ETag、If-Range、206 范围和长度校验，摘要不符时阻止发布。[workspace.dart](../../flutter_app/lib/features/library/workspace.dart) 的 `tick` 已区分暂停、永久 HTTP 错误与可退避错误，读取 Retry-After，并在本应用运行时执行下载及目录自动化。

1. 使用独立的网络队列和目录任务队列，先各保留一个执行位，避免单个大下载拖住照片归档。并发写入同一目标目录时按路径串行处理，留意同名文件。界面显示当前速度、已接收量和预计下次尝试时间。
2. 服务器确认不支持 Range 时一次性退回从头获取。对 416 先核对总长和可信摘要，无法确认则清除断点并完整重试一次，重复失败提示更新来源。没有可靠校验值时沿用保守的重新下载。
3. 将磁盘已满、不可写、外接盘暂时离线分开处理。前两种提示换目录或清理空间，离线盘保留任务等待重连。重新挂载时验证卷身份，不仅比较盘符。校验失败时保留原因，提供更新摘要或换源并重新验证的入口。
4. 远程投递的下载请求仍需由拥有目标目录权限的用户确认。系统可以代填目标和限速，不能凭分享链接自动扩大访问范围。

**建议用例**　模拟 206 起点不符、200 忽略范围、416、429 附等待时间、磁盘满、下载中暂停和目标盘重新接入。用错摘要时不能出现成品，正确重试后只生成一份。下载大文件期间，独立相册归档任务仍应按计划运行。

## 核验边界

当前功能按本轮开发中的 Flutter 代码静态对照，代码链接定位文件，文中函数名定位实现。外部项目按表中提交实际阅读源码。上述测试用例是后续验收建议，未在外部项目或 EveryoneNAS 上执行。
