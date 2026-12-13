# EveryoneNAS 文件、相册、家庭分享和素材库对照

调研日为 2026-12-13（上海）。近一年按 2025-12-13 至 2026-12-13 取样。以下是高关注且功能可迁移的项目，按使用场景选取。新建项目在窗口内创建，成熟项目更早创建且窗口内有提交。日期采用 GitHub UTC 原始日期。累计星数为 2026-12-13 03:21 左右获取的 GitHub REST `stargazers_count` 快照，点击数字会看到实时值。本轮未取历史星数，不能据此排序年度增量。提交列是本次读取源码使用的具体版本。

| 类别 | 仓库 | 创建日 | 累计 stars | 核查提交日 | 根仓库许可线索 |
|---|---|---|---:|---|---|
| 1 文件 | [gelenmedya/rustyfiles](https://github.com/gelenmedya/rustyfiles) | 2026-11-07 · 新建 | [7,433](https://api.github.com/repos/gelenmedya/rustyfiles) | [2026-12-12](https://github.com/gelenmedya/rustyfiles/commit/7bec491eaa9197e143c234b499738c0738c44e1d) | MIT |
| 1 文件 | [lgse/strata](https://github.com/lgse/strata) | 2026-08-28 · 新建 | [1,853](https://api.github.com/repos/lgse/strata) | [2026-12-11](https://github.com/lgse/strata/commit/ec418e0ddc66f4c340c1471a5f7f1651f3b7e3a0) | MIT |
| 1 文件 | [OpenListTeam/OpenList](https://github.com/OpenListTeam/OpenList) | 2025-06-11 · 成熟 | [26,159](https://api.github.com/repos/OpenListTeam/OpenList) | [2026-12-08](https://github.com/OpenListTeam/OpenList/commit/b3061d87af4a3d1c0cf35f93f1634cd5e5c55f12) | AGPL-3.0 |
| 2 相册 | [immich-app/immich](https://github.com/immich-app/immich) | 2022-02-03 · 成熟 | [121,274](https://api.github.com/repos/immich-app/immich) | [2026-12-12](https://github.com/immich-app/immich/commit/4ffb74c5d41d7fa1929941229b255db7dee31960) | AGPL-3.0 |
| 2 相册 | [photoprism/photoprism](https://github.com/photoprism/photoprism) | 2018-01-27 · 成熟 | [40,536](https://api.github.com/repos/photoprism/photoprism) | [2026-12-12](https://github.com/photoprism/photoprism/commit/a17e8bca43a6de815e8d37955d7e3d098e3c3826) | [根文件是 AGPL v3](https://github.com/photoprism/photoprism/blob/a17e8bca43a6de815e8d37955d7e3d098e3c3826/LICENSE)，API 未判定 |
| 4 家庭分享 | [nextcloud/server](https://github.com/nextcloud/server) | 2016-06-02 · 成熟 | [37,811](https://api.github.com/repos/nextcloud/server) | [2026-12-12](https://github.com/nextcloud/server/commit/5bed127da1e704be25f223b52e1af987f512b1da) | AGPL-3.0 |
| 4 家庭分享 | [localsend/localsend](https://github.com/localsend/localsend) | 2022-12-16 · 成熟 | [103,516](https://api.github.com/repos/localsend/localsend) | [2026-12-11](https://github.com/localsend/localsend/commit/6220ad62af652cb72d4cac0b466ef505230877f2) | Apache-2.0 |
| 10 创作 | [storytold/photocraft](https://github.com/storytold/photocraft) | 2026-09-30 · 新建 | [84,260](https://api.github.com/repos/storytold/photocraft) | [2026-12-12](https://github.com/storytold/photocraft/commit/d26138e5a011f74b6e6b028d2fcdbe508be014df) | Apache-2.0 |
| 10 科研 | [treeverse/dvc](https://github.com/treeverse/dvc) | 2017-03-04 · 成熟 | [16,040](https://api.github.com/repos/treeverse/dvc) | [2026-11-06](https://github.com/treeverse/dvc/commit/b59add99ee667f2b352cc1be337619f965fe3fea) | Apache-2.0 |
| 10 科研 | [cvat-ai/cvat](https://github.com/cvat-ai/cvat) | 2018-06-29 · 成熟 | [17,293](https://api.github.com/repos/cvat-ai/cvat) | [2026-12-12](https://github.com/cvat-ai/cvat/commit/73c5102cb6aebbf5d06afef13ecc9239cb504178) | MIT |

搜索涵盖 GitHub 上的文件管理、照片、文件分享、素材管理等关键词。窗口内新建项目优先考虑累计过千的直接相关项目。纯相册管理与家庭分享两类没有在本次新建样本中找到两个兼具关注度和直接相关性的项目，故采用持续维护的成熟项目。LocalSend 补充收件体验，PhotoCraft 只参考编辑历史。另查到 [File Browser](https://api.github.com/repos/filebrowser/filebrowser) 累计 35,813 星，但仓库已归档，未列入优选。后续扩大取样时 GitHub REST 已返回限流，未核实星数的候选不计入表格。

以下基于本次读取的源码，未运行第三方软件。工作树在并行开发，差距以检查时状态为准。建议先复用交互规则和测试方法，用本项目现有 Flutter、Rust 和 SQLite 接口独立实现。各仓库许可可能存在目录差异，未复制第三方代码、模型或图标。

## 1　文件中心

**优先让第一个可用目录尽早显示，随后在后台补齐其余设备。** 用户打开文件中心的常见目标是取回一份东西，无须等待整个媒体库扫描完成。

- [RustyFiles 的 Windows 枚举](https://github.com/gelenmedya/rustyfiles/blob/7bec491eaa9197e143c234b499738c0738c44e1d/crates/rf-win/src/listing.rs#L38-L112) 分批交付目录条目，在批次边界检查取消意图。[缩略图管理](https://github.com/gelenmedya/rustyfiles/blob/7bec491eaa9197e143c234b499738c0738c44e1d/crates/rf-app/src/thumb_cache.rs#L1-L25) 区分应用内解码缓存、磁盘缓存和系统维护的缓存。可优先处理可见范围，再空闲预取。清理时只动自己维护的副本。
- [Strata 预览加载](https://github.com/lgse/strata/blob/ec418e0ddc66f4c340c1471a5f7f1651f3b7e3a0/crates/strata-fs/src/adapters/local_preview/load.rs#L74-L135) 为取消、预览结果和缓存分开建模，PDF 阅读器已持有的后续页面避免再次放入全局预览缓存。适合我们处理大 PDF、漫画和相册切换。
- [OpenList 文件列表](https://github.com/OpenListTeam/OpenList/blob/b3061d87af4a3d1c0cf35f93f1634cd5e5c55f12/server/handles/fsread.go#L80-L128) 先核对访问和强制刷新权限，再向存储层列目录，最后分页返回总量。它在这一层先取得对象集合才分页，无法单独解决大目录首次扫描耗时。可借鉴来源权限和返回结构。

**本项目的改进点。** [本机扫描](../../flutter_app/lib/features/library/files.dart) 的 `scan` 递归累积整份列表。[刷新](../../flutter_app/lib/features/library/workspace.dart) 的 `Library.refresh` 逐个等待来源并重建列表。[Rust 快照索引](../../crates/lanvault-ffi/src/api.rs) 的 `snapshot_index` 返回完整清单。建议将每次扫描绑定目录和请求编号，首批完成即展示，用户切换目录后丢弃旧批次。保留最后可用目录并标记离线。远端快照清单按快照 ID 固定，已解析结果可按容量限额复用，撤权时清除对应项。

**验收建议。** 10 万个条目的本机目录叠加慢网络盘，记录首次可点文件时间、完成时间、峰值内存。扫描过程中移除来源、切换目录，旧结果不能重新出现。打开 300 页 PDF 后关闭，检查全局缓存有无持续增长。

## 2　智能相册

- [Immich 保留项建议](https://github.com/immich-app/immich/blob/4ffb74c5d41d7fa1929941229b255db7dee31960/server/src/utils/duplicate.ts#L15-L60) 以文件字节数、EXIF 丰富度等指标辅助选择。[重复组处理](https://github.com/immich-app/immich/blob/4ffb74c5d41d7fa1929941229b255db7dee31960/server/src/services/duplicate.service.ts#L119-L189) 对组内项目、移除权限、保留与丢弃集合做检查，满足条件时整理相册和标签关系。可将「建议保留」和「依据」展示给用户。文件较大也可能源于低效编码，应保留人工调整。
- [PhotoPrism 堆叠规则](https://github.com/photoprism/photoprism/blob/a17e8bca43a6de815e8d37955d7e3d098e3c3826/internal/photoprism/index_mediafile.go#L151-L207) 处理同目录文件名、唯一标识、拍摄时间和地点及相机序列号，并对同名归组处理并发访问。适合避免把两台手机同号的 IMG_0001 自动当作实况照片。

**本项目的改进点。** [相似图检测](../../flutter_app/lib/features/library/tools.dart) 的 `duplicates(true)` 本轮初查会对已见视觉指纹逐个比较，10 万个不同指纹最坏约 50 亿次比较。对 [64 位视觉指纹](../../flutter_app/lib/features/library/files.dart) 和距离阈值 4，可切成 5 个互不重叠的位段，先找至少一段相同者再算真实距离。至多四位不同，至少有一段完全相同。此为本项目的算法建议，图库出现大量纯色图时仍应监测大桶并分批处理。结果按组列出，字节完全一致和视觉相似使用不同操作文案。保留现有独立副本复核步骤。

[实况与原片配对](../../flutter_app/lib/features/library/media.dart) 的 `matchLive` 当前按目录和文件主名查找。建议以设备源为边界，先匹配可核验的伴随标识，再将时间相近且格式互补的文件列为待确认组合。只有一个候选时可提前选中，允许取消。原件、RAW、短片与侧车文件可一起导出，拆组不删除文件。

**验收建议。** 用小样本全量两两比对作为正确性基线，覆盖距离 0、4、5、完全相同的多份文件和跨设备同名文件。批量预览和撤销后验证收藏、标签、来源和选定原件不丢失。

## 4　家庭空间与访客投递

- [Nextcloud 分享策略](https://github.com/nextcloud/server/blob/5bed127da1e704be25f223b52e1af987f512b1da/lib/private/Share20/Manager.php#L225-L268) 将授权对象、操作和资源分别核对。[投递回归测试](https://github.com/nextcloud/server/blob/5bed127da1e704be25f223b52e1af987f512b1da/tests/playwright/e2e/files_sharing/public-share/file-drop.spec.ts#L26-L122) 检查访客看不到已存在文件、只显示上传动作、反馈进度，以及上传后仅显示本次成功项而不回读目标目录。可直接转化为我们自己的验收场景。
- [LocalSend 保存目标](https://github.com/localsend/localsend/blob/6220ad62af652cb72d4cac0b466ef505230877f2/packages/localsend_isolates/lib/src/task/server/file_saver.dart#L15-L111) 区分文件路径、Android 文档 URI 与写入句柄。[保存到相册失败时的处理](https://github.com/localsend/localsend/blob/6220ad62af652cb72d4cac0b466ef505230877f2/packages/localsend_isolates/lib/src/task/server/file_saver.dart#L121-L155) 将已有缓存转到正常收件目录，并让应用获知真正位置。这样接收者不必要求发送者重发。

**本项目的改进点。** [访客入口](../../flutter_app/lib/features/library/portal.dart) 已有会话、到期、仅上传、只读目录和临时文件。初查时失败的投递也会占用链接数量和字节额度；复核时已看到在上传前预留配额，成功落盘后才计入已用量，并在 finally 释放预留，应再测取消、断线、磁盘写满、链接撤销时是否释放。另建议将上传按钮、逐文件进度、失败重试、同名自动另存结果做成独立状态。访客只见本次提交项，不回显服务器已有列表或实际存储路径。跨设备协作时保留明确操作授权。

**验收建议。** 两个请求同时占用最后一个文件额度，最多一个被接收。让已占位请求在中途取消，下一次应可重新提交。收件目录中预置同名原件，核对原件保持完整且成功回执只对应一份新内容。Android 失去相册写权限时检查仍有可访问副本。

## 10　创作与科研素材库

- [PhotoCraft 编辑历史](https://github.com/storytold/photocraft/blob/d26138e5a011f74b6e6b028d2fcdbe508be014df/crates/engine-core/src/session/history.rs#L22-L74) 在处理撤销时区分元数据、实际内容修改与后台任务占用。可将评分、批注、时间码作为版本旁的独立记录，只撤销标记操作，保持原片不变。
- [DVC 数据集差异](https://github.com/treeverse/dvc/blob/b59add99ee667f2b352cc1be337619f965fe3fea/dvc/repo/diff.py#L19-L87) 区分新增、删除、变更、重命名和缓存缺失，并为重命名保留两个路径。我们可在同一来源内，只把大小与摘要相同且新旧路径一一对应的文件提示为可能改名。多候选时保留分开的新增与删除，避免误判。
- [CVAT 路径映射](https://github.com/cvat-ai/cvat/blob/73c5102cb6aebbf5d06afef13ecc9239cb504178/cvat/apps/dataset_manager/bindings.py#L884-L915) 先做路径匹配，可加入根目录提示。[项目级映射](https://github.com/cvat-ai/cvat/blob/73c5102cb6aebbf5d06afef13ecc9239cb504178/cvat/apps/dataset_manager/bindings.py#L1347-L1350) 加入子集上下文，避免同名图片混入别的划分。遇到多个标签候选应列出来让人判断。

**本项目的改进点。** [清单导出](../../flutter_app/lib/features/library/jobs.dart) 的 `freeze` 初查只记录相对名、字节数、摘要和类型。建议为不同根目录分配不含本机地址的稳定来源编号，补充清单版本号、图像与标注配对、缺失项和导入复核。用户挑两个目录里同名的 `images/01.jpg`，应能分别追溯。快照索引中的摘要由分块标识序列计算，清单 SHA-256 针对原文件字节，二者必须分别标注。跨密钥、压缩策略、分块策略或存储池时，不能直接用前者认定两个原件相同。需要比对内容时使用已解密文件的相同算法。

**验收建议。** 选择同名异内容、同内容异名、缺失标注、跨子集重名和已移动文件，清单能逐项复核并给出明确数量。对未改动数据重复生成，仅允许生成时间与明确标注为非稳定的字段变化。清单本身无法替代内容备份。
