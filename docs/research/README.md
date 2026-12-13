# EveryoneNAS · GitHub 功能审查与落地记录

2026-12-13 · 当前工作区 · Windows 预览版

**建议把下一次跨设备联调的时间留给三件事。** 换网后能否自动找到同一台设备，异地备份断线后能否只补缺失内容，换机后能否独立恢复数据。文件、影音和资料工具已经增加了多种入口，这三个问题直接决定用户敢不敢把唯一原件交给系统。

## 范围与证据

取样窗口为 2025-12-13 至 2026-12-13。三份专题共 32 条项目记录，LocalSend、OpenList 跨专题出现，去重后为 30 个。下文又补充 4 个，共 **34 个项目**，其中 **18 个在窗口内创建，17 个新项目达到 1,000 星**。其余 16 个是更早创建且近一年有活动的成熟对照。Vykar 748 星作为同技术栈样本单列。星数是本轮查询的累计值，未计算年度净新增或验证增长质量。取样优先考虑任务相关、可读到具体实现和近期维护，未做全站排行。

- [文件、照片、家庭分享、创作与科研](github-files.md) 收录 10 个项目，包含 RustyFiles、Immich、Nextcloud、DVC、CVAT。
- [互联、备份、存储与扩展](github-infra.md) 收录 12 个项目，包含 Tailscale、AlterSend、restic、Syncthing、rclone、Homedroid。
- [影音、资料助手、自动化](github-media-ai.md) 收录 10 个项目，包含 Silo、ReadAny、KnowNote、Rayburst、Prism。
- [本机传输故障与性能实测](../TRANSPORT_REVIEW_2026-12-13.md) 记录了两个独立进程的验证条件和未覆盖场景。

各专题包含开发期间的初查意见。下表是后续修补后的复核结论，优先用于判断当前状态。只读外部源文件并比较行为，未移入外部项目代码或运行其安装脚本。

### 补充的四个近一年新项目

| 项目及证据 | 累计星数 | 创建 / 推送日（UTC） | 参考范围 |
|---|---:|---|---|
| [Mister Download Manager](https://github.com/anefzaoui/misterdownloadmanager/blob/f2a030442ce76933d17ea9b5a12f39c7e2493fe6/crates/app/src/checksum.rs#L16-L112) · GPL-3.0 | [23,778](https://api.github.com/repos/anefzaoui/misterdownloadmanager) | 2026-10-29 / 12-12 | 读校验对话框与断点测试。预期摘要可留空，有摘要时只发布匹配的文件。 |
| [TwinDesk](https://github.com/InukaAsith/TwinDesk#readme) · GPL-3.0 | [6,308](https://api.github.com/repos/InukaAsith/TwinDesk) | 2026-10-14 / 12-08 | 核对 README 的手机相册备份、待发送文件架和电视入口。作为第 2、3、4 类交互补充，未实测其设备。 |
| [Songloft](https://github.com/songloft-org/songloft/blob/7976f7b9b215508a0972513de657d6bec7b4c871/internal/services/playlist_progress_service.go#L38-L97) · Apache-2.0 | [2,916](https://api.github.com/repos/songloft-org/songloft) | 2026-02-06 / 12-11 | 读播放进度服务和转码服务。校验当前媒体及版本，避免旧设备覆盖新进度。 |
| [DockPanel](https://github.com/ovexro/dockpanel/blob/main/FEATURES.md) · AGPL-3.0 | [1,095](https://api.github.com/repos/ovexro/dockpanel) | 2026-03-23 / 12-12 | 核对 README 与功能说明中的 S3/SFTP、备份编排和恢复，作为第 5、11 类补充。未验证其灾备效果。 |

## 逐类审查

| 功能类 | 值得参考的实现 | 已在本工作区实现或改善 | 仍有差距 |
|---|---|---|---|
| 1 文件管理 | [RustyFiles 枚举](https://github.com/gelenmedya/rustyfiles/blob/7bec491eaa9197e143c234b499738c0738c44e1d/crates/rf-win/src/listing.rs#L38-L112)、[Strata 预览](https://github.com/lgse/strata/blob/ec418e0ddc66f4c340c1471a5f7f1651f3b7e3a0/crates/strata-fs/src/adapters/local_preview/load.rs#L74-L135) | 收录目录时先展示首批，扫描中继续更新，移除来源后丢弃迟到结果。可跨本机和已连接设备的快照搜索，点开再取回 | 全目录仍在内存，慢盘会延后其他来源。缺少任意在线远端目录写入和 Windows 占位文件驱动 |
| 2 智能相册 | [Immich 重复组](https://github.com/immich-app/immich/blob/4ffb74c5d41d7fa1929941229b255db7dee31960/server/src/services/duplicate.service.ts#L119-L189)、[PhotoPrism 堆叠](https://github.com/photoprism/photoprism/blob/a17e8bca43a6de815e8d37955d7e3d098e3c3826/internal/photoprism/index_mediafile.go#L151-L207)、TwinDesk | 64 位 dHash 分五段筛候选，再计算真实位差。目录内实况、RAW 与伴随文件手动确认。同名同大小的独立副本核验 SHA-256 后才能清理 | 未按拍摄 ID 自动还原实况组合，未做大图库原图基准。人物分组未用真人评估 |
| 3 互联 | [AlterSend 阶段反馈](https://github.com/denislupookov/altersend/blob/b8d37382af080e263bdd9adab7a30f96fd46ebf6/packages/core/src/worklet/transfer/connect-progress.ts#L51-L88)、[Tailscale 选路](https://github.com/tailscale/tailscale/blob/9579b9d4b6ea7fa9a9c9f8570ffd6657f4f08b02/wgengine/magicsock/endpoint.go#L636-L653) | 扫码和发现自动带入地址及指纹，已配对局域网设备通过校验后更新地址。大文件分片与短消息独立调度，远程桌面短时故障重试状态查询 | 暂不支持自动公网打洞、中继自动选路、普遍多地址竞速。真实 DHCP 换址和 Android 熄屏待测 |
| 4 家庭分享 | [Nextcloud 投递回归](https://github.com/nextcloud/server/blob/5bed127da1e704be25f223b52e1af987f512b1da/tests/playwright/e2e/files_sharing/public-share/file-drop.spec.ts#L26-L122)、[LocalSend 保存](https://github.com/localsend/localsend/blob/6220ad62af652cb72d4cac0b466ef505230877f2/packages/localsend_isolates/lib/src/task/server/file_saver.dart#L15-L111) | 临时 HTTPS 访问、家庭账号、选中内容授权、长辈和儿童视图。只上传的投递箱按在途请求预留空间，失败退还；页面展示进度，只重试未完成文件。同会话同编号重复投递只计一次 | 链接受应用进程和局域网限制。儿童视图不能防止保存可见内容。没有长期公网分享网关或完整团队 ACL |
| 5 备份恢复 | [restic 抽检](https://github.com/restic/restic/blob/57c046da833dc5e0f2215ade845ea54155c82b2c/cmd/restic/cmd_check.go#L450-L507)、[Syncthing 冲突副本](https://github.com/syncthing/syncthing/blob/7d3ae876bfa86248137a36a46eb75769a61ab91d/lib/model/folder_sendrecv.go#L1920-L1958) | 轮换抽检记录已验证项数与字节。按规则对比快照，选择恢复、保留独立目标、锁定期限、批量变化暂停。新同步任务记录冲突副本，阻止回流 | 快照保护仅约束应用清理。双向同步使用可见目录，不替代原生远端镜像。未实现跨站存储级不可变保留 |
| 6 影音 | [Silo 字幕](https://github.com/Silo-Server/silo-server/blob/80b6c9869284438aac11cf7262c474d5114a13bd/internal/naming/subtitle.go#L17-L35)、Songloft、Jellyfin | 识别同目录的多语言 SRT/VTT，支持连续播放和倍速。带版本写回播放进度，拒绝迟到回执，完播归零。支持本地封面和用户确认的 TVmaze 剧集匹配 | 依赖浏览器解码。FFmpeg 导出需要外部工具。没有原生 TV 客户端、通用投屏、字幕库和实时自适应硬转码 |
| 7 存储与网盘 | [rclone 临时发布](https://github.com/rclone/rclone/blob/ef60470c51e7256375de14f0cf7276f2b32e230a/fs/operations/copy.go#L89-L118)、[OpenList 抽象](https://github.com/OpenListTeam/OpenList/blob/b3061d87af4a3d1c0cf35f93f1634cd5e5c55f12/internal/driver/driver.go#L10-L82) | 只读 WebDAV 与 API，云端文件导入，加密文件导出及取回。发布失败时清理本次预留的空文件，保留可重试的下载分片 | SMB、NFS 依赖操作系统挂载。尚未实现多云供应商 API、阵列迁移和自动卷身份校验 |
| 8 资料助手 | [KnowNote 分段](https://github.com/mrsibe/KnowNote/blob/afbd1a51f6da2c78ae1a0f28caf8fd391d7c1d1a/src/main/services/ChunkingService.ts#L37-L103)、[ReadAny 检索](https://github.com/codedogQBY/ReadAny/blob/0ae7b6b28330dbb046279af7ac189821ca3b8bda/packages/core/src/rag/search.ts#L237-L301) | 分段保留字符偏移，按中文二元词和英文数字词相关度排序，每文件最多两段。未命中直接说明，模型不可用时展示可核查片段，重新检查文件版本后可打开原件 | 仅在已索引范围内检索，每份最多 32,000 字符，PDF 最多前 60 页。摘要模式只取开头。尚无向量与关键词联合排序 |
| 9 下载自动化 | [Prism 断点](https://github.com/FortoGraphy/prism-download-manager/blob/7a413e581576d5ff87fc05fb6ac05c9824edbd7c/crates/prism-engine/src/http/mod.rs#L364-L367)、[Rayburst 错误分类](https://github.com/AnInsomniacy/rayburst/blob/e0334ececef2ca0054526900308b38b768dc3281/src/shared/aria2ErrorCodes.ts#L12-L38)、Mister Download Manager | 只用强 ETag 续传，完整响应先截断旧前缀再保存验证标签，支持 SHA-256。授权或地址错误暂停供编辑，暂时失败按 Retry-After 和退避重试。独立下载与目录调度、速度和预计时间 | 退出应用后任务需重启续跑。目录扫描与下载同路径竞态、磁盘写满和拔盘仍需专项测试。未做独立常驻下载守护进程 |
| 10 创作与科研 | [DVC 差异](https://github.com/treeverse/dvc/blob/b59add99ee667f2b352cc1be337619f965fe3fea/dvc/repo/diff.py#L19-L87)、[CVAT 路径](https://github.com/cvat-ai/cvat/blob/73c5102cb6aebbf5d06afef13ecc9239cb504178/cvat/apps/dataset_manager/bindings.py#L884-L915) | 只将非空、同大小且摘要一一对应的增删对识别为重命名。清单分配匿名来源编号，保存相对路径、文件 SHA-256，支持重新映射目录复核 | 清单只描述内容，不含原件。批注和代理为基础实现，未做完整团队审片、数据标注平台 |
| 11 扩展 | [Homedroid 挂载状态](https://github.com/sudiptacmd/homedroid/blob/7b9faa6e2ee319296fdcc368e3eb4466f2042ca3/app/src/main/java/dev/homedroid/StorageCore.kt#L15-L47)、[Coolify 发布](https://github.com/coollabsio/coolify/blob/3d00c4a8e9f1c7c64412f47bf504544a97a142d8/app/Jobs/ApplicationDeploymentJob.php#L3512-L3567) | 新增本机扩展检查入口，查找 FFmpeg、OCR、PDF、Python、人物模型缓存及两个本地模型接口。只读 API 限时授权，可撤销 | 找到程序不代表已成功解码或推理。未做应用市场、虚拟化、容器编排或 iOS/macOS 原生发行 |

## 这轮最重要的验证

- [Flutter 回归](../../flutter_app/test/library_test.dart) 及现有全套共 90 项通过，`dart analyze lib test` 无问题。测试覆盖了断点检查点故障、错误摘要不发布、授权失败不计额度、重复投递、两端进度冲突、完播归零、同名清单和文末检索。
- [两进程快照测试](../../scripts/test_library.py) 使用 Windows 发布 DLL，验证两端目录一致、保护期不可提前缩短、非法选择被拒绝、重复选择还原到独立位置。Rust 工作区测试通过。系统自身的会话校验、存储保留和真实硬件故障仍应分开验证。
- [相似度基准](../../flutter_app/tool/benchmark_similarity.dart) 在 flutter_app 下运行 `dart run tool/benchmark_similarity.dart`。同一次本机 JIT 测量，1,010 个合成指纹逐对比较 1,454 ms，分桶 27 ms，两个集合均命中 20 项且完全一致。10,010 个合成指纹分桶 172 ms，未做逐对基准。这些数据不含磁盘、原图解码、索引构建或真实图库的偏斜分布，不能推算整库提速。
- Windows 发布版使用独立目录启动并确认窗口响应。Android 系统未找到 SDK，当前只验证了 Flutter 层的资源打包与窄屏布局。尚未做 Android APK 安装、外网多端或真实多日运行测试。

## 下一轮优先级

1. **先避免错误写入。** 绑定外接卷身份，跨任务串行保护重叠路径。拔掉移动硬盘、插入同盘符的另一块盘时必须停止写入，待原盘恢复后自动续跑。
2. **再补真实弱网恢复。** 完成设备组离线目标的逐目标补偿，验证跨网切换、Android 熄屏和两个运营商之间的传输。已完成目标不能因另一台重试而重复写入。
3. **最后扩展媒体和 AI。** 以同一份只读媒体目录供电视端与移动端消费。先做媒体格式探测、索引范围可见、引文页码和能力可用性判断，再决定是否引入持续转码服务。
