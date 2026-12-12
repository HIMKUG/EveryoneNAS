# EveryoneNAS 云盘

Windows 桌面版提供「云盘」入口。文件中心的「同步与下载 → 导入 WebDAV」仍可独立使用。本模块通过本机 rclone 访问多种后端，不依赖 NAS 管理页面或中继服务。

## 接入与使用

1. **已有配置**。启动页面后自动寻找应用旁的 `tools/rclone.exe`，其次查找 PATH 中的程序。若均不存在，可手动选择可信的 rclone.exe。程序列出应用配置和系统配置中的连接。点击名称才读取远端目录。
2. **没有云盘账号**。点击「添加文件夹连接」，选择普通目录、已挂载的 NAS 共享、网盘同步文件夹或外接盘。应用根据目录生成可编辑的名称，通过 rclone alias 保存访问入口。不会复制文件或把此目录发布到网络。
3. **临时 WebDAV**。点击「快速连接 WebDAV」，输入 HTTPS 目录地址。服务要求授权时再填账号和应用专用密码。地址不接受内嵌密码、查询串或片段。除本机回环测试外不接受 HTTP。点击「断开连接」会停止该会话的上传与下载，清除其连接参数与任务记录。
4. **需要长期保存的云服务**。点击「配置云盘」并确认，开启 rclone 官方交互配置。输入 `n` 新建，按提示选 Google Drive、OneDrive、S3、WebDAV 等后端并登录。配置结束后用 `q` 退出，界面自动刷新。不同服务的授权、访问范围和资费由服务商决定。仅在自己信任的设备中操作，不公开配置窗口或其中的令牌。
5. **传输**。进入目录后可以筛选、逐层浏览、创建目录、查询容量、上传文件与文件夹。点文件或下载按钮，确认预填的本机路径即可取回。清空路径后继续会打开目录选择器。已有同名对象时建议另存为副本。查看「传输」可见进度、速率和重试倒计时，可以取消或手动重试。
6. **回到其他页面**。当前应用进程内继续执行云盘队列。此队列与快传、历史快照及双向同步队列独立。退出应用后不会恢复未完成任务，重新加入原任务时已存在的目标内容按 rclone 规则处理。

## 数据与权限边界

- 默认发现的系统配置仅用于列连接和对选中连接执行用户操作。EveryoneNAS 不解析系统配置中的口令和令牌。云服务的 OAuth 刷新可能由 rclone 写回其配置。应用配置位于 `%LOCALAPPDATA%\EveryoneNAS\Cloud\rclone.conf`。连接名称有「应用配置」「系统配置」「临时连接」来源标识。
- 临时 WebDAV 将密码经标准输入交给 [rclone obscure](https://rclone.org/commands/rclone_obscure/)，通过限定到当前子进程的环境变量传入参数。命令行不带该地址、账号及密码，临时账号不写入配置文件，不在界面或应用日志回显子进程原始错误。obscure 可以逆转，不能代替加密。具有本机进程读取权限的人可能接触进程环境和内存。普通云盘持久配置的保护应参阅 [rclone 配置加密](https://rclone.org/docs/#configuration-encryption)。
- 使用当前用户的云盘授权，文件不会自动应用 EveryoneNAS 快照加密。若需额外保护，可先在文件中心执行加密导出，或在 rclone 中设置 [crypt](https://rclone.org/crypt/) 后端。不建议把包含云盘配置、浏览器凭据或应用数据库的目录整包上传。
- 文件传输采用 [copyto](https://rclone.org/commands/rclone_copyto/)，文件夹采用 [copy](https://rclone.org/commands/rclone_copy/)，没有镜像删除操作。以 `--immutable --checksum` 保护已有内容，检测到不同版本时报告冲突。若两端无共同哈希，rclone 可能只比较大小，不能由此断言内容一致。文件夹复制不保证保留空目录。取消会停止当前传输进程，已完成项目保留，后端可能暂留未完成分片。未实现各云厂商统一的崩溃恢复或字节级断点承诺。
- 每个应用队列同时调度一个作业，目录内最多两路传输。rclone 执行底层有限重试，应用对可识别的瞬态故障额外按 2、5、15 秒重试。账号授权、同名冲突、空间不足等错误需要修正后重试。某些后端不能报告剩余配额或原子改名。单层目录的 rclone JSON 列表读取上限为 32 MiB。
- 移动端不启动 Windows 云盘程序。各设备上已登录的账号不跨设备分发。

## Windows 发布包

本轮从 [官方版本入口](https://downloads.rclone.org/version.txt) 读取的稳定版本为 [rclone v1.76.1](https://github.com/rclone/rclone/releases/tag/v1.76.1)。对照 [SHA256SUMS](https://downloads.rclone.org/v1.76.1/SHA256SUMS) 校验了 [Windows AMD64 ZIP](https://downloads.rclone.org/v1.76.1/rclone-v1.76.1-windows-amd64.zip)。本次是 SHA-256 对比，未另作签名验证。MIT 许可与版权声明来自 [该版本 COPYING](https://github.com/rclone/rclone/blob/90b51bb9bccc1df9ab0edb9524b30345315ab00b/COPYING)。

| 文件 | SHA-256 |
|---|---|
| 官方下载 ZIP | `dd427474e0cdb8bf1461c742340c893f153ec7bede92e5c1c80659248ec1dfa8` |
| 解压后 rclone.exe | `a85e45ea173c71fba29698c784a2af6173a3baafc522e67b409c3de6c4ad80c7` |

将下列两个文件放在发布目录的 `tools` 子目录中，发布压缩包也须保留许可证。不要把测试配置或系统配置复制进发布包。

```text
lanvault_app.exe
tools/
  rclone.exe
  rclone-LICENSE.txt
```

实现选读了上游 [listremotes 的机器可读输出](https://github.com/rclone/rclone/blob/90b51bb9bccc1df9ab0edb9524b30345315ab00b/cmd/listremotes/listremotes.go#L166-L180) 和 [先校验再发布的复制路径](https://github.com/rclone/rclone/blob/90b51bb9bccc1df9ab0edb9524b30345315ab00b/fs/operations/copy.go#L350-L389)。本项目通过命令行调用官方程序，不包含其源码副本。

## 验证

在 Flutter 应用目录设置当前测试进程的可执行文件路径，运行下列测试。未设置该变量时，真实 rclone 集成组会明确跳过。

```powershell
$env:EVERYONENAS_TEST_RCLONE = 'E:\AI\tools\en-test-3.50.3\nas-tools\rclone\rclone.exe'
flutter test --no-pub test/cloud_test.dart
```

本轮在 E 盘隔离副本中运行。测试配置和临时数据独立于真实账号，子进程不继承原有 rclone 连接变量。覆盖空状态、360 与 1240 像素布局、两处本地别名和预配置连接、中文路径、上传下载、冲突保护、递归复制、取消限速传输后重试以及 SHA-256 核验。WebDAV 故障用例在本机端口尚未监听时发起请求，自动重试时启动临时服务并完成实际读写。另用本机 WebDAV 响应器核验临时账号授权、配置文件内容不变化及断开后拒绝继续使用。

未验证真实 Google Drive、OneDrive、S3 等账号登录、运营商网络和外部 HTTPS WebDAV 服务。没有启动用户的真实交互配置窗口或接触现有云盘文件。
