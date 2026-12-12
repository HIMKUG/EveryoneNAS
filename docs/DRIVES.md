# Windows 外接存储与快照按需访问

## 新建存储任务

在「总览 → 同步与下载 → 新建同步」选择移动硬盘备份、相机或 SD 卡导入、双向同步等模式。用系统选择器指定来源和目标。应用预填任务名和间隔，确认页给出实际变化与卷序列号。任务创建后在应用运行期间按计划执行。应用退出后，下次打开会检查到期任务。

- 文件中心的 Windows 目录任务会自动记录来源卷、目标卷及各自的卷内相对目录。下载任务固定其保存位置。无需输入 GUID。
- 拔走目标盘后，到期的任务会显示原卷不可用并等待。其他盘占用旧盘符不会自动获得原任务的写入授权。原盘重新连接后，正在等待的任务每 20 秒检查一次。如果盘符发生改变，应用按卷标识重新定位目录。忙碌中的队列会在正在执行的任务结束后继续。
- 缺少卷记录的旧任务、迁入的配置需在「继续」时核对一次。核对下方盘符、卷序列号与目录后才开始绑定。重新格式化或更换设备时，请另建任务，避免误把旧副本历史用于新盘。
- 网络路径沿用系统挂载权限。此项本机卷核验仅覆盖文件中心的计划复制、双向目录任务与队列下载。Rust 存储池、Android SAF、手动另存、已挂载网络共享和第三方云服务有各自的寻址与授权机制。

Windows 实现见 [VolumeRef](../flutter_app/lib/features/library/volume_identity.dart)、[任务队列](../flutter_app/lib/features/library/workspace.dart) 和 [文件操作](../flutter_app/lib/features/library/jobs.dart)。每次执行时读取系统卷 GUID 和格式化卷序列号，重新获取盘符或挂载点。实际写入用 Windows 卷 GUID 路径，避免检查之后旧盘符被分给另一个卷。磁盘拔出时若正在写入，系统可能先返回 I/O 错误并进入普通重试，重新识别卷后再恢复。卷标识用于防止意外换盘，不能识别完整克隆磁盘的物理身份。

## 在资源管理器访问只读快照

1. 打开「总览 → 文件中心 → 存储与设备 → 快照按需盘」。仅有一份快照时自动选择，否则选择期望的快照时间与设备。
2. 电脑已有 WinFsp 时选择「只读盘符」。应用会建议一个空盘符，允许修改。确认后在资源管理器打开该盘。若系统支持 Windows WebClient，也可选择「本机 WebDAV 地址」，将复制的地址粘贴到本机资源管理器中。
3. 浏览目录或读取文件属性只读取目录清单。首次打开或触发资源管理器预览时，应用通过已有的恢复接口取回**完整文件**并校验，随后可以重复读取，支持字节范围。文件很大时首开要等待完整取回，所需空间与原文件大小相关。并发取回上限为两个不同文件，同一文件的并发请求会复用同一次恢复。
4. 点击「管理按需盘 → 断开按需盘」结束会话。退出应用或停止访问后，不会自动重新挂载。已经取回的文件仍可从「文件中心 → 离线副本」访问。选择对应的备份文件可「释放离线副本」。

按需服务只在用户主动启用后监听 IPv4 回环地址和随机端口。每次以随机路径授权单份快照。根目录探测只返回空集合，文件清单不会在未提供路径的情况下公开。该地址可用于访问已授权快照，应视为临时凭据，勿转发。已恢复文件保存在本机应用目录，其他拥有本机文件读取权限的程序也可能读取。断开以后不再接受新请求，已启动的取回任务可能继续写入离线副本。

### 可选组件

- 盘符模式使用应用目录下的 `tools/rclone.exe` 与 [WinFsp](https://winfsp.dev/) 。应用不安装驱动。启动时使用独立临时 WebDAV 配置、只读网络盘参数和关闭的 VFS 磁盘缓存，避免重复缓存已取回文件。Windows 私有作业对象在进程退出时释放挂载助手。缺少组件或系统限制时界面会提示。
- 地址模式无需 rclone，依赖当前系统 WebClient 和本机策略。应用不修改服务设置。WebClient 可能限制单文件大小或响应时间。若不可用，可直接在文件中心取回。
- 只读盘展示选定时点的数据。若快照有 Windows 不接受的文件名、大小写冲突或同一路径同时表示文件与目录，会拒绝挂载并显示原因，不会悄悄丢掉冲突项。

## 参考与检验

- [RustyFiles 卷 GUID 解析](https://github.com/gelenmedya/rustyfiles/blob/7bec491eaa9197e143c234b499738c0738c44e1d/crates/rf-win/src/recycle_settings.rs#L28-L57) 展示了按卷而非固定盘符识别磁盘的做法。EveryoneNAS 同时检查卷序列号和相对目录。Win32 参考 [卷 GUID](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumenameforvolumemountpointw)、[卷挂载路径枚举](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumepathnamesforvolumenamew) 与 [卷序列号](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumeinformationw)。
- 读取 [rclone v1.76.1 的挂载实现](https://github.com/rclone/rclone/blob/d281d507e24271e62fead16024de25dff6bfc945/cmd/cmount/mount.go#L82-L198)、[WebDAV 枚举](https://github.com/rclone/rclone/blob/d281d507e24271e62fead16024de25dff6bfc945/backend/webdav/webdav.go#L861-L922) 和 [字节范围读取](https://github.com/rclone/rclone/blob/d281d507e24271e62fead16024de25dff6bfc945/backend/webdav/webdav.go#L1622-L1652)，通过兼容的本机 WebDAV 服务调用外部工具。参见 [rclone Windows 挂载说明](https://rclone.org/commands/rclone_mount/)。
- [drives_test.dart](../flutter_app/test/drives_test.dart) 使用隔离的临时目录。可在 `flutter_app` 中执行 `flutter test test/drives_test.dart test/library_test.dart`。若 `EN_TEST_RCLONE` 指向本地 rclone.exe，会额外运行真实客户端的递归列目录与区间读取测试。测试不会挂载磁盘、启动 WebClient 或安装驱动。
- 本轮 Windows 主机只在临时目录上验证真实 GUID 读写、复制和下载。误插盘、换盘符、序列号变化通过构造绑定与替换枚举结果模拟。已验证 rclone 访问本机按需服务时，列出含中文与特殊字符的目录不会取回正文，单独读取返回正确字节。未做实际 USB 热插拔、WinFsp 盘符挂载或 Windows WebClient 资源管理器联调。
