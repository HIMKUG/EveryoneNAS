# EveryoneNAS 对照 GitHub 近一年项目 · 互联、备份、存储与生态

**审查基准**为 2026-12-13 的开发工作区，观察窗口为 2025-12-13 至 2026-12-13。建议先保障断点数据一致性、恢复抽检覆盖和离线可用，再做跨网络自动选路、完整应用市场。下列差距描述指阅读时的代码快照，本轮后续修补的实际状态以当前源码和回归记录为准。

## 样本与证据

每类选两个累计超过 2 万星的成熟仓库，另选一个窗口内创建且有直接对照价值的项目。新项目中 Vykar 的星数偏低，因与本项目同为 Rust 去重备份工具而单列为补充。仓库名链接到 GitHub REST 元数据，提交日链接到当时默认分支的固定提交。日期用 UTC，星数于北京时间 2026-12-13 03:21–03:24 查询，使用公开仓库的累计 stargazers_count，未统计期间新增星数。GitHub 可能缓存结果，动态链接中的数字会变动。提交日只证明仓库有活动，可能只是翻译、文档或依赖更新。下方选读文件属于该提交对应的整个代码树，未断言这些功能是在该日首次加入。

| 类别 | 仓库 | 累计星数 | 创建日 | 默认分支提交日 | 窗口分类 | 许可证 |
|---|---|---:|---|---|---|---|
| 设备互联 | [localsend/localsend](https://api.github.com/repos/localsend/localsend) | 103,516 | 2022-12-16 | [2026-12-11](https://github.com/localsend/localsend/commit/6220ad62af652cb72d4cac0b466ef505230877f2) | 成熟活跃 | Apache-2.0 |
| 设备互联 | [tailscale/tailscale](https://api.github.com/repos/tailscale/tailscale) | 40,725 | 2020-01-31 | [2026-12-12](https://github.com/tailscale/tailscale/commit/9579b9d4b6ea7fa9a9c9f8570ffd6657f4f08b02) | 成熟活跃 | BSD-3-Clause |
| 设备互联 | [denislupookov/altersend](https://api.github.com/repos/denislupookov/altersend) | 2,751 | 2026-05-15 | [2026-12-04](https://github.com/denislupookov/altersend/commit/b8d37382af080e263bdd9adab7a30f96fd46ebf6) | 新建 | Apache-2.0 |
| 备份恢复 | [restic/restic](https://api.github.com/repos/restic/restic) | 37,883 | 2014-04-27 | [2026-12-08](https://github.com/restic/restic/commit/57c046da833dc5e0f2215ade845ea54155c82b2c) | 成熟活跃 | BSD-2-Clause |
| 备份恢复 | [syncthing/syncthing](https://api.github.com/repos/syncthing/syncthing) | 91,618 | 2013-11-26 | [2026-12-12](https://github.com/syncthing/syncthing/commit/7d3ae876bfa86248137a36a46eb75769a61ab91d) | 成熟活跃 | MPL-2.0 |
| 备份恢复 | [borgbase/vykar](https://api.github.com/repos/borgbase/vykar) | 748 | 2026-02-11 | [2026-12-12](https://github.com/borgbase/vykar/commit/c0af3a4768042ad124c54e80f9bc08cba862e31f) | 新建补充 | GPL-3.0 |
| 存储网盘 | [rclone/rclone](https://api.github.com/repos/rclone/rclone) | 61,722 | 2014-03-16 | [2026-12-11](https://github.com/rclone/rclone/commit/ef60470c51e7256375de14f0cf7276f2b32e230a) | 成熟活跃 | MIT |
| 存储网盘 | [OpenListTeam/OpenList](https://api.github.com/repos/OpenListTeam/OpenList) | 26,159 | 2025-06-11 | [2026-12-08](https://github.com/OpenListTeam/OpenList/commit/b3061d87af4a3d1c0cf35f93f1634cd5e5c55f12) | 成熟活跃 | AGPL-3.0 |
| 存储网盘 | [caamer20/Telegram-Drive](https://api.github.com/repos/caamer20/Telegram-Drive) | 6,058 | 2026-01-23 | [2026-12-12](https://github.com/caamer20/Telegram-Drive/commit/e73f676f09a9e8ad6c406050ecdedb63770557d5) | 新建 | GPL-3.0 |
| 应用生态 | [coollabsio/coolify](https://api.github.com/repos/coollabsio/coolify) | 68,231 | 2021-01-25 | [2026-12-11](https://github.com/coollabsio/coolify/commit/3d00c4a8e9f1c7c64412f47bf504544a97a142d8) | 成熟活跃 | Apache-2.0 |
| 应用生态 | [IceWhaleTech/CasaOS](https://api.github.com/repos/IceWhaleTech/CasaOS) | 37,853 | 2021-09-26 | [2026-11-09](https://github.com/IceWhaleTech/CasaOS/commit/e099dd6b4982a264663df2536a55bfea2ae5448a) | 成熟活跃 | Apache-2.0 |
| 应用生态 | [sudiptacmd/homedroid](https://api.github.com/repos/sudiptacmd/homedroid) | 3,068 | 2026-09-29 | [2026-12-12](https://github.com/sudiptacmd/homedroid/commit/7b9faa6e2ee319296fdcc368e3eb4466f2042ca3) | 新建 | GPL-3.0 |

仅选读源码和仓库资料，没有安装、运行这些项目，没有复制第三方代码或纳入第三方服务。下方将产品做法、项目现状和建议分开，测试条件是后续验收要求，不代表已经通过。

## 3 · 设备互联

- [LocalSend 进度页](https://github.com/localsend/localsend/blob/6220ad62af652cb72d4cac0b466ef505230877f2/app/lib/pages/progress_page.dart#L229-L250) 用已传字节计算传输速度，约每秒刷新一次预计剩余时间，同时向桌面任务栏报告进度。值得学的是在慢网络下让用户判断该等还是该重试。
- [Tailscale 发送路径](https://github.com/tailscale/tailscale/blob/9579b9d4b6ea7fa9a9c9f8570ffd6657f4f08b02/wgengine/magicsock/endpoint.go#L636-L653) 将直连地址附带有效期，可信且未过期时采用直连。超出有效期时对支持中继的连接保留 DERP 路径。其底层是数据包传输，不能据此在我们的 HTTP 文件提交上盲目重复发送。
- [AlterSend 恢复逻辑](https://github.com/denislupookov/altersend/blob/b8d37382af080e263bdd9adab7a30f96fd46ebf6/packages/core/src/worklet/transfer/orchestrator.ts#L825-L849) 串行处理生命周期事件，恢复时重启发现、将中断项标记为可续传、重新加入会话。源码只说明有可续传提示，不能据此声称它会自动完成续传。

[本地重寻址](../../crates/lanvault-ffi/src/api.rs) 的 `replacement_lan_origin`、`rediscover_lan_peer` 已对活动设备检查设备 ID、端口、同地址族、指纹和发现时间，并在验证新会话后提交。其范围限于私网换址，显式域名和公网地址未参与通用选路。[传输页](../../flutter_app/lib/features/clipboard/clipboard_screen.dart) 有排队和重试提示，建议把每个目标的已确认字节、等待原因和再试时间呈现在同一行，避免用户误以为没响应而重复点击。

**先做**自动重试倒计时。已确认过的分片不算入本次新传字节，剩余时间只在有稳定样本时展示。随后给每个设备分别维护手填端点、近期通过身份验证的地址和中继备选。设备换网时只并发验证候选，仍走一个提交路径。旧会话、过期发现结果和手动编辑不得相互覆盖。

**验收**覆盖公网到家庭 Wi-Fi 切换、手动地址变更与自动重连并发、设备休眠恢复，以及大文件发送过程中并行文字消息。验证接收端没有重复文件、进度不倒退、恢复时无需再次输入 PIN。用真实运营商网络验证延迟，回环吞吐量不能替代。

## 5 · 备份与恢复

- [restic 检查策略](https://github.com/restic/restic/blob/57c046da833dc5e0f2215ade845ea54155c82b2c/cmd/restic/cmd_check.go#L450-L507) 支持按数据包 ID 固定分桶、随机比例或字节预算抽样。固定分桶可轮转，因此比每天随机一个文件更容易解释检查覆盖率。restic 的计量单位是数据包，我们按文件抽样时必须另算文件数和字节数。
- [Syncthing 冲突处理](https://github.com/syncthing/syncthing/blob/7d3ae876bfa86248137a36a46eb75769a61ab91d/lib/model/folder_sendrecv.go#L1920-L1958) 识别已经是冲突副本的对象，防止反复派生，并对旧副本数量设置保留策略。建议借鉴识别和归并，默认交给用户决定保留哪份，避免自动清除仍需人工检查的版本。
- [Vykar 内存预算](https://github.com/borgbase/vykar/blob/c0af3a4768042ad124c54e80f9bc08cba862e31f/crates/vykar-core/src/repo/memory_budget.rs#L408-L445) 按预读的实际字节申请、释放缓冲，并为最先需要提交的记录预留空间。对移动设备比单纯限制并发文件个数更直观。

[抽样恢复](../../flutter_app/lib/features/library/tools.dart) 的 `drill` 原先从最新快照随机选一个文件，检查恢复后的长度。[目录同步](../../flutter_app/lib/features/library/jobs.dart) 有冲突留副本、同一对摘要去重和批量变化暂停。若冲突副本也被再次当作输入，变更可向另一个目录传播。应以任务 ID 和原始路径记录应用生成的冲突副本，不能仅按文件名包含“冲突”识别。

**先做**恢复演练轮换。第一次自动选最近可恢复版本，按快照、来源、规则记录已检对象，按摘要稳定分组，优先检查未覆盖的部分。用户可编辑流量预算。显示本次读了多少、未覆盖多少、失败在哪一步，区分内容校验和单纯长度相符。再做低内存并发预算，针对 Android 后台分别测读盘、压缩、待上传分块所占内存。

**验收**对不变快照连续执行完整轮次时，各桶覆盖并集与文件清单一致。快照变化、空文件、超大文件、损坏块和中途断电均有结果说明。双方同时修改文件，再连续运行同步三次，不得产生冲突副本链或覆盖任一原件。

## 7 · 存储与网盘

- [rclone 选择临时文件策略](https://github.com/rclone/rclone/blob/ef60470c51e7256375de14f0cf7276f2b32e230a/fs/operations/copy.go#L89-L118) 先检查后端的移动与部分上传能力，再决定是否使用临时目标。[完成路径](https://github.com/rclone/rclone/blob/ef60470c51e7256375de14f0cf7276f2b32e230a/fs/operations/copy.go#L356-L387) 先核验副本，再发布为最终名称，并针对异常清理失败副本。需要续传时应区分可恢复的半成品和无效的占位文件。
- [OpenList 存储接口](https://github.com/OpenListTeam/OpenList/blob/b3061d87af4a3d1c0cf35f93f1634cd5e5c55f12/internal/driver/driver.go#L10-L82) 把列目录、获取资源链接列为基础能力，创建、移动、改名、复制、删除等分别声明。对只读存储可以根本不显示不可用操作。
- [Telegram-Drive 离线包](https://github.com/caamer20/Telegram-Drive/blob/e73f676f09a9e8ad6c406050ecdedb63770557d5/app/src/services/offlinePacks.ts#L6-L45) 定义排队、等待、就绪、过期等状态，按文件键去重，区分已下载和还需容量，可按单项重试。只参考任务界面和状态管理，不需要接入 Telegram。

[现有下载器](../../flutter_app/lib/features/library/jobs.dart) 的 `download` 使用 Range、If-Range、ETag 与内容范围校验。[文件中心](../../flutter_app/lib/features/library/workspace.dart) 的 `materialize` 会检查离线副本摘要，[文件辅助](../../flutter_app/lib/features/library/files.dart) 的 `uniqueFile` 排除重名覆盖。现有 WebDAV 导入只列当前层，外部 SMB/NFS 主要依赖系统已挂载目录，尚不能等同于原生多后端读写驱动。

**先做**断点与落盘一致性。旧临时文件续传时若对端以 200 返回新版本，必须在保存新 ETag 之前清除旧前缀，避免中途退出后将新版本接到旧版本上。可以使用每版独立临时文件并原子切换记录。改名失败时保留可恢复的内容，不能遗留看似已完成的空文件。继续补可用空间预估、仅 Wi-Fi 与逐项重试。驱动按能否列出、读取、续传、写入、原子改名、服务端复制分别声明能力。

**验收**模拟旧临时前缀、内容变化、新的 200 响应、写完检查点后进程退出，再次启动必须得到完整新内容。还要覆盖错误 206、416、重定向、磁盘写满、重名及目标被其他进程占用。输出目录不得出现空壳文件，已完成文件不重传。

## 11 · 应用生态

- [Coolify 发布任务](https://github.com/coollabsio/coolify/blob/3d00c4a8e9f1c7c64412f47bf504544a97a142d8/app/Jobs/ApplicationDeploymentJob.php#L3512-L3567) 在启动宽限期后检查容器状态，记录尝试次数和日志，并区分成功、失败与仍在启动。这里最适合借鉴的是让用户看得见依赖是否真正就绪。
- [CasaOS 启动注册](https://github.com/IceWhaleTech/CasaOS/blob/e099dd6b4982a264663df2536a55bfea2ae5448a/main.go#L143-L176) 在服务启动时分别注册路由和消息事件。EveryoneNAS 可先把相册、存储、备份变成内部能力提供者，不必立即安装完整容器运行环境。
- [Homedroid 路由规划](https://github.com/sudiptacmd/homedroid/blob/7b9faa6e2ee319296fdcc368e3eb4466f2042ca3/app/src/main/java/dev/homedroid/TailscaleServeCore.kt#L99-L138) 先验证应用是否完成登录初始化、是否占用已有端口，再决定发布。重新保存时尽量保留原来的可用端口，减少用户重新配置。

[媒体分析](../../flutter_app/lib/features/library/media.dart)、[本地模型](../../flutter_app/lib/features/library/jobs.dart)、[分享授权](../../flutter_app/lib/features/library/portal.dart) 已分别处理多种工具和权限。仍建议集中展示“可用、缺少依赖、尚未启动、版本不兼容、需授权”，区分找到可执行文件、模型可用和一次实际操作成功。

**先做**可选工具体检。自动检测本机 OCR、FFmpeg、Python 与 OpenCV、PDF 文本提取和本机模型接口，标出影响范围、最近一次检查时间与修复动作。检测只查询状态，不擅自下载模型、启用外部访问、上传资料或改变系统设置。后续若开放插件，给每个插件独立授权目录、事件订阅和资源配额，保留可用版本供回退。

**验收**拔掉一个依赖后本机文件搜索和备份仍可用。模型服务启动慢时显示等待并支持重新检测，工具失败不影响其他功能。撤销授权后旧会话不能读取新内容。

## 优先级

**同轮代码回看**（北京时间 03:26）。[抽检入口](../../flutter_app/lib/features/library/tools.dart) 已改为按快照清单轮换，保存成功检查数量和字节。它按清单顺序前进，仍可扩展为多来源轮转和流量预算。[下载器](../../flutter_app/lib/features/library/jobs.dart) 已加入强 ETag 筛选、保存检查点前截断旧前缀、可选 SHA-256 校验及失败分类。[发布函数](../../flutter_app/lib/features/library/files.dart) 已在改名抛错后尝试清理专用空占位。这是静态复核，进程被强制中止、并发持久化和实际磁盘故障仍需单独验证。

| 顺序 | 变更 | 首个可观察结果 |
|---|---|---|
| 1 | 下载断点与原子落盘 | 重启后不产生拼接错误和空壳文件 |
| 2 | 快照轮换演练、冲突归并 | 明确哪些文件真的可恢复，冲突数量停止增长 |
| 3 | 传输等待与端点选择 | 各目标显示自动重试时间，手动设置有优先级 |
| 4 | 离线包与工具健康检查 | 取回前可见还需容量，缺失依赖有替代路径 |
| 5 | 统一驱动和可选插件 | 每个后端只展示支持的操作，插件按目录授权 |

许可证字段为仓库元数据标注。若未来要直接复用源码、依赖或资源，还需检查对应版本中具体文件的许可和署名要求。
