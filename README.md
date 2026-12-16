<div align="center">

<img src="https://img.shields.io/badge/EveryoneNAS-0.2.2-6C7BFF?style=for-the-badge&labelColor=0B0D17" alt="EveryoneNAS" />

# EveryoneNAS

**把每一台设备，变成你自己的私有云。**

跨端 · 零知识 · 增量备份 · 抗比特腐烂 · 局域网/公网互联

`Windows` · `Android` — 一个仓库，一套 Rust 内核，一个 Flutter 工作台。

[![Rust](https://img.shields.io/badge/Rust-1.88%2B-CE422B?logo=rust&logoColor=white&style=flat-square)](https://www.rust-lang.org/)
[![Flutter](https://img.shields.io/badge/Flutter-3.24%2B-02569B?logo=flutter&logoColor=white&style=flat-square)](https://flutter.dev/)
[![Axum](https://img.shields.io/badge/Axum-0.8-6C7BFF?style=flat-square)](https://github.com/tokio-rs/axum)
[![License](https://img.shields.io/badge/License-MIT%20OR%20Apache--2.0-3DA639?style=flat-square)](#许可证)

</div>

<div align="center">
<img src="docs/promo/01-hero-devices.png" alt="EveryoneNAS：一台笔记本、一部手机、一台迷你主机，由同一层加密环连成一个私有存储平面" />
</div>

<div align="center">

> **你的照片不该成为别人的训练数据。**
> **你的备份不该依赖别人的机房。**
> **你的局域网，本来就够快。**

</div>

---

## 目录

- [项目概览](#项目概览)
- [核心能力](#核心能力)
- [系统架构](#系统架构)
- [安全设计](#安全设计)
- [数据管线：从字节到块](#数据管线从字节到块)
- [存储引擎与版本](#存储引擎与版本)
- [v2 设备组、差异备份与镜像同步](#v2-设备组差异备份与镜像同步)
- [跨端工作台](#跨端工作台)
- [互联：局域网、公网、中继与临时邀请](#互联局域网公网中继与临时邀请)
- [同步传输、双向目录与断点续传](#同步传输双向目录与断点续传)
- [公网接入与逐次授权远程桌面](#公网接入与逐次授权远程桌面)
- [电视、投屏与硬件转码](#电视投屏与硬件转码)
- [云盘（rclone）](#云盘rclone)
- [外接存储与快照按需盘](#外接存储与快照按需盘)
- [本机插件接口 v1](#本机插件接口-v1)
- [REST / WebSocket API](#rest--websocket-api)
- [Flutter ↔ Rust FFI 契约](#flutter--rust-ffi-契约)
- [Android 四级保活与 Windows 服务](#android-四级保活与-windows-服务)
- [构建与运行](#构建与运行)
- [项目结构](#项目结构)
- [验证与测试](#验证与测试)
- [文档索引](#文档索引)
- [已知限制](#已知限制)
- [许可证](#许可证)

---

## 项目概览

EveryoneNAS（内部代码代号 `lanvault`）是一套自托管的私有存储与设备协作工具，当前源码版本为 **0.2.2**：

- **Rust 工作区**（`crates/`）承载全部加密、分块、存储、同步、服务端、中继、Windows 服务和 FFI；
- **Flutter 工作台**（`flutter_app/`）是 Windows 桌面与 Android 上唯一的图形客户端，通过 `lanvault-ffi` 调用 Rust 内核；
- 原有的静态 **Web 管理台** 已在 v0.2.2 归档到 `archive/web-ui-2026-11-26/`，不再编入客户端二进制。服务端只保留 `/api/*` 与 `/ws` 接口，供 Flutter 端、Android 后台进程和第三方客户端使用；
- `tools/peerlink/` 是独立的 QUIC 临时邀请穿透助手；
- 仓库约 4.2 万行 Rust 与 4.0 万行 Dart（含测试），无运行时占位逻辑。

它假定局域网不可信、硬盘会静默损坏、手机后台会被系统杀掉，并分别用端到端加密、后台巡检自愈和四级保活来应对。

---

## 核心能力

<div align="center">
<img src="docs/promo/06-three-forms.png" alt="一个内核，多种形态：桌面窗口、手机、后台服务" width="640" />
<br /><sub>同一套加密与同步内核，装进 Windows 服务、桌面工作台、Android 应用与后台守护进程</sub>
</div>

<table>
<tr>
<td width="50%" valign="top">

### 🔐 零知识加密
- 每个 Vault 独立派生块密钥（BLAKE3 KDF 域隔离）
- XChaCha20-Poly1305 AEAD，确定性 nonce 支持加密去重
- 客户端分块、压缩、加密后才出网
- 服务端只保存密文与不透明元数据

</td>
<td width="50%" valign="top">

### ⚡ 增量备份
- FastCDC 内容定义分块：256 KiB / 1 MiB / 4 MiB
- 文件内位移不破坏后续块边界
- 服务端按密文 BLAKE3 哈希去重
- 令牌桶限速、并发上传与省电/网络策略门控

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 🛡 抗比特腐烂
- 后台多线程（最多 16 路）全量块校验
- 镜像池下自动从健康副本修复
- 修复失败时向可信对端请求健康字节
- 结果以 `bit_rot_alert` 事件推送

</td>
<td width="50%" valign="top">

### 🗂 GFS 快照与历史版本
- 每小时 / 每日 / 每周 / 每月 / 置顶 五级保留
- 引用计数 GC，统一保护快照与 v2 目录分块
- 快照清单以 BLAKE3 根哈希锚定
- v2 目录版本可按路径分页查询并恢复

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 🔍 双通道发现与安全配对
- mDNS-SD（`_lanvault._tcp.local.`）零配置发现
- UDP 7843 广播兜底
- 6 位 PIN + X25519 密钥交换 + Ed25519 身份签名
- 设备 TLS 1.3 自签证书 + 32 位指纹校验，长期会话可续期、可吊销

</td>
<td width="50%" valign="top">

### 🌐 公网、中继与临时邀请
- 局域网直连、公网 IPv4 / IPv6 / DNS 直连
- 自建 `lanvault-relay` 只服务单台 NAS，客户端不持有中继密钥
- 临时 8 小时 QUIC 邀请（`everyonenas-peerlink`，基于 iroh）
- 已配对目录支持双向同步与双方修改冲突保护

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 📺 媒体与投屏
- 电视/浏览器局域网播放、遥控与进度控制
- FFmpeg 按需分段转码，HLS 与硬件编码（NVENC/QSV/AMF）回退
- DLNA / Google Cast 发现与投放
- 音乐、视频库浏览与部分本机影片直接投放

</td>
<td width="50%" valign="top">

### 🧩 工作台、云盘、远程与扩展
- Flutter 新拟态工作台：总览、设备、备份、存储、传输、设置
- rclone 云盘接入（已有配置 / 临时 WebDAV / 本机目录）
- 逐次授权、可随时中断的远程桌面查看/控制
- Windows 卷身份校验、快照按需只读盘
- 本机插件接口 v1：文件清单、按次授权读取与标签建议

</td>
</tr>
</table>

---

## 系统架构

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                              用户设备（任意组合）                              │
│                                                                              │
│   ┌────────────────────┐   ┌────────────────────┐   第三方客户端 / 脚本        │
│   │  Windows 桌面/服务  │   │   Android 手机      │   └ REST + WebSocket        │
│   │  flutter_app       │   │  flutter_app       │                              │
│   │  lanvault-server   │   │  lanvault-ffi      │                              │
│   │  lanvault-win-svc  │   │  Kotlin 保活层     │                              │
│   └─────────┬──────────┘   └─────────┬──────────┘                              │
│             │                        │                                          │
│             └────────────┬───────────┘                                          │
│                          │  局域网 / 公网 / 中继（HTTPS、WSS、mDNS、UDP 广播）    │
└──────────────────────────┼───────────────────────────────────────────────────┘
                           │
        ┌──────────────────┴───────────────────┐
        │                                      │
┌───────▼─────────┐                  ┌─────────▼────────┐
│  lanvault-server│                  │  lanvault-client │
│  · VaultStore   │◄──── chunks ─────│  · Watcher       │
│  · Scrubber     │◄── snapshots ────│  · Scanner       │
│  · GfsGc        │◄─ catalog/leases ▶│  · SyncEngine    │
│  · Auth / TLS   │                  │  · MirrorEngine  │
│  · Axum HTTP/WS │                  │  · Outbox        │
│  · 配对目录/桌面 │                  │  · Reconnect     │
└───────┬─────────┘                  └─────────┬────────┘
        │                                      │
        └──────────────┬───────────────────────┘
                       │
              ┌────────▼────────┐
              │  lanvault-core  │
              │  crypto  chunker│
              │  db  db_v2      │
              │  discovery 协议  │
              └─────────────────┘
```

### Crate 边界

| Crate / 目录 | 职责 | 关键模块 |
| :--- | :--- | :--- |
| `crates/lanvault-core` | 领域模型、密码学、分块压缩、SQLite v1/v2、发现、协议、路径规范化、WOFF2 解码 | `crypto.rs` `chunker.rs` `db.rs` `db_v2.rs` `discovery.rs` `protocol.rs` `path_norm.rs` |
| `crates/lanvault-server` | 存储池、巡检、GC、鉴权与 TLS、Axum HTTP/WS、配对目录、远程桌面、设备组与目录版本 | `vault.rs` `scrub.rs` `gc.rs` `auth.rs` `tls.rs` `web/mod.rs` `web/paired_folder.rs` `web/desktop.rs` |
| `crates/lanvault-client` | 监听、对账、增量同步、镜像、出站队列、重连、剪贴板、TLS 传输 | `watcher.rs` `scanner.rs` `sync_engine.rs` `mirror_engine.rs` `outbox.rs` `clipboard.rs` `transport.rs` `reconnect.rs` |
| `crates/lanvault-ffi` | FRB v2 + C-ABI JSON + Android JNI、后台任务、选路、配对目录、桌面宿主 | `api.rs` `api_v2.rs` `c_abi.rs` `routes.rs` `paired_sync.rs` `desktop.rs` `desktop_windows.rs` |
| `crates/lanvault-relay` | 单 NAS 专用公网中继（注册端口 + 客户端端口） | `lib.rs` `main.rs` |
| `crates/lanvault-win-svc` | Windows SCM Session 0 服务、防火墙、Volume GUID | `main.rs` `firewall.rs` `volume_guid.rs` |
| `tools/peerlink` | 临时 QUIC 邀请助手（iroh 1.7，独立 workspace） | `src/main.rs` |
| `flutter_app` | Windows / Android 工作台、桥接、主题、媒体与 TV、云盘、远程桌面、插件 | `lib/**` `android/**/*.kt` |

---

## 安全设计

### 威胁模型

EveryoneNAS 假定**局域网是不可信的**：同网段的任何设备都可能尝试读取、篡改或重放流量。因此加密不是传输层可选项，而是数据落盘前的最后一步。公网访问在此基础上叠加设备 TLS 1.3 与 Ed25519 指纹校验。

<div align="center">
<img src="docs/promo/02-zero-knowledge.png" alt="同一份照片，一侧被溶解成不可读的噪声，另一侧被封存在玻璃保险库" width="300" />
<br /><sub>客户端完成分块、压缩、加密后才出网；服务端拿到的只是密文块</sub>
</div>

### 密钥层级

```
          ┌──────────────────────────────┐
          │   Vault Master Key (256-bit)  │  ← 首次创建时 CSPRNG 生成
          └──────────────┬───────────────┘
                         │ BLAKE3 derive_key("lanvault.vault.chunk.key.v1")
                         ▼
          ┌──────────────────────────────┐
          │  Vault Chunk Key (256-bit)    │  ← 每 Vault 独立
          └──────────────┬───────────────┘
                         │ BLAKE3 derive_key("lanvault.chunk.nonce.v1")
                         ▼
          ┌──────────────────────────────┐
          │  Deterministic Nonce Key      │  ← 用于 SIV 式确定性 nonce
          └──────────────────────────────┘
```

- **同一明文永远产生同一密文**：这是“加密去重”能够成立的前提。
- 确定性 nonce 由 `(nonce_key, 明文 BLAKE3)` 派生，而不是随机数——随机 nonce 会让相同内容产生不同密文，去重失效；固定 nonce 则会灾难性破坏 AEAD 安全性。SIV 式派生同时满足两者。
- 域隔离字符串（`lanvault.session.*`、`lanvault.vault.*`、`lanvault.pair.*`）保证不同用途派生的密钥永不重合。
- 设备身份为 Ed25519 密钥对，公钥指纹为 32 位十六进制；TLS 证书由设备身份派生，客户端核对指纹后才建立可信会话。配对 PIN 通过二维码或手输传递，不经网络，并参与 KDF 绑定握手 transcript。

### 鉴权与恢复

| 机制 | 实现 |
| :--- | :--- |
| 密码存储 | Argon2id（`argon2` crate，带随机盐） |
| 会话 Cookie | `lv_session`，Ed25519 签名载荷令牌（`<payload_hex>.<signature_hex>`），`HttpOnly; SameSite=Strict; Path=/`，局域网下 `Secure` |
| 设备凭证 | 已配对设备长期 Ed25519 私钥，经 challenge/renew 换取 24 小时 peer 会话；吊销设备后立即失去续期与访问权限 |
| 会话上限 | 256 条，LRU 淘汰 |
| 防暴力破解 | 连续 3 次失败锁定该 IP **60 秒**；锁定表上限 4096 条 |
| 密钥备份 | 支持带口令的 Vault 密钥导出/导入，恢复灾难场景重建能力 |
| 越界错误映射 | `LanVaultError` → HTTP 状态码集中映射，不泄露内部信息 |

---

## 数据管线：从字节到块

<div align="center">
<img src="docs/promo/03-cdc-dedup.png" alt="上下两层玻璃块序列，少数块被点亮并由光丝从下层复制到上层" width="720" />
<br /><sub>内容定义分块：只有真正变化的块才需要重新上传</sub>
</div>

一次增量同步的生命周期：

```
 ┌──────────────┐
 │ 磁盘文件变更  │  notify 监听，500ms 防抖 + 溢出回调
 └──────┬───────┘
        ▼
 ┌──────────────┐
 │ 元数据对账    │  rel_path / size / mtime_ns / file_id 全量 Diff
 └──────┬───────┘
        ▼
 ┌──────────────┐
 │ FastCDC 分块  │  256 KiB – 1 MiB – 4 MiB，流式读取（有界 4 块在途）
 └──────┬───────┘
        ▼
 ┌──────────────┐
 │ zstd 压缩     │  level 3，押注局域网吞吐而非极限压缩率
 └──────┬───────┘
        ▼
 ┌──────────────┐
 │ 确定性加密    │  XChaCha20-Poly1305 + SIV 式 192-bit nonce
 └──────┬───────┘
        ▼
 ┌──────────────┐
 │ BLAKE3 哈希   │  密文哈希 → 去重键（服务端不可反推明文）
 └──────┬───────┘
        ▼
 ┌──────────────┐
 │ PUT /chunks  │  令牌桶限速 + 并发上传 + 客户端去重缓存
 └──────┬───────┘
        ▼
 ┌──────────────┐
 │ 快照/目录提交 │  快照清单根哈希 BLAKE3 锚定，或目录增量事务提交
 └──────────────┘
```

### 为什么是 FastCDC

固定大小分块在文件头部插入一个字节时，会让后续**所有**块边界平移，去重率归零。FastCDC 用内容指纹决定边界，插入只影响局部块，其余块哈希不变。

### 流式处理与内存上界

大文件不会 `read_to_end`。分块生产者跑在 `spawn_blocking` 线程里，通过有界通道向异步消费者交付，压缩加密在独立阻塞线程池中完成，内存上界与文件大小解耦。

### 场景化省电门控

| 策略 | 行为 |
| :--- | :--- |
| `wifi_only` | 非 Wi-Fi 环境直接 `PolicyBlocked` |
| `allowed_ssids` | 只允许指定 SSID 下同步 |
| `require_charging` | 未充电时暂停 |
| `max_kbps` | 令牌桶限速，`0` 表示不限 |

门控**在文件之间复检**，而不是只在开始时检查一次——中途拔掉电源或切到移动网络会立刻暂停。

---

## 存储引擎与版本

### Vault 与存储池

| 池模式 | 语义 |
| :--- | :--- |
| `single` | 单卷，最简单 |
| `striped` | 多卷条带，容量与吞吐叠加 |
| `mirror_raid1` | 多卷镜像，任一份健康即可读取，是 Bit-Rot 自愈的前提 |

每个 Vault 独立配额、独立加密开关、独立卷集合；卷以 Win32 Volume GUID 绑定，换盘符后自动修正挂载路径。

### 快照模型

快照不是文件副本，而是一份**清单（manifest）**：

```json
{
  "snapshot_id": "uuid",
  "device_id": "…",
  "root_tree_hash": "blake3(rel_path ‖ 0 ‖ size ‖ mtime_ns ‖ chunk_hashes …)",
  "retention_tier": "daily",
  "files": [
    { "rel_path": "Photos/2026/a.jpg", "size": 5242880, "mtime_ns": 0, "chunk_hashes_hex": ["…", "…"] }
  ]
}
```

- 只存元数据，不复制块——同一内容跨快照只占一份空间。
- 根哈希可以快速判断“两个快照是否完全相同”，无需逐文件比对。
- 下载按流式回放，大文件不会整块进内存；支持清单浏览、保存占用（snapshot holds）与按选择恢复。

### Bit-Rot 巡检

<div align="center">
<img src="docs/promo/04-bitrot-selfheal.png" alt="上方完好副本将健康字节注入下方受损分片" width="420" />
</div>

```
触发 → 分片到 N 个线程（N ≤ 16）→ 逐块 BLAKE3 校验
                                        │
                         ┌──────────────┴──────────────┐
                         ▼                             ▼
                   校验通过                       校验失败
                         │                             │
                         │                   ┌─────────┴─────────┐
                         │                   ▼                   ▼
                         │            镜像副本健康？        向可信对端
                         │                   │              请求健康字节
                         │                   ▼                   │
                         │            从健康卷重写  ◄────────────┘
                         │                   │
                         └─────────┬─────────┘
                                   ▼
                        批量事务写入 scrub_status
                        推送 bit_rot_alert 事件
```

所有状态更新走**单次批量事务**（`update_chunk_scrub_statuses_batch`），避免 N 次 fsync。

### GFS 保留与统一 GC

| 层级 | 默认保留 |
| :--- | :--- |
| `hourly` | 按策略滚动 |
| `daily` | 7 天 |
| `weekly` | 4 周 |
| `monthly` | 6 月 |
| `pinned` | 永不删除 |

过期判定在**每个桶内只保留最新一份**，而不是简单按时间裁剪。

`chunks.ref_count` 同时由 v1 `snapshot_chunks` 与 v2 `catalog_chunk_refs` 事务维护；只有两者皆无引用时才删除物理分块。镜像归档默认保留 30 天，过期后由统一 GC 回收。

---

## v2 设备组、差异备份与镜像同步

`GET /api/capabilities` 协商 `protocol_version: 2`，开启设备组、增量目录、镜像同步与消息幂等能力；旧版 v1 客户端仍可使用原有接口。

- **设备组与成员**：`/api/groups`、`/api/groups/{id}/members`；移除成员或吊销设备会立即停用绑定并作废活跃同步租约，递增组修订号。
- **组规则与目标绑定**：`/api/groups/{id}/rules`、`/api/rules/{rule_id}/bindings`、`/api/mirror-roots`；规则和绑定变更前检查拓扑冲突（同机路径重叠、同根、相互镜像、有向环），冲突返回 `409`。
- **租约与单调栅栏**：`POST /api/bindings/{binding_id}/leases` 申请/续期租约，校验成员资格与 `group_revision`。
- **增量目录提交**：`POST /api/bindings/{binding_id}/catalog/commit` 以 `operation_id` 幂等提交，先校验分块落盘，再在写锁内单事务提交目录索引与引用计数；丢响应后可查询已提交结果。
- **目录与版本恢复**：游标分页查询目录与历史版本，`GET .../versions/{version_id}/download` 流式恢复历史文件，恢复在新目录写入并校验后同卷发布。
- **镜像同步保护**：拒绝跟随符号链接/重解析点与逃逸路径；镜像中断后先恢复日志再扫描目标；目标被外部修改时保留文件并阻塞，不推进修订号。
- **离线补偿**：设备组差异备份会为离线目标记录待补偿状态，恢复后按设备、规则和目标绑定隔离检查点执行。

细节见 [架构与接口契约](docs/ARCHITECTURE_CONTRACTS.md) 与 [自动选路/设备组补偿](docs/NETWORK_STATUS.md)。

---

## 跨端工作台

Flutter 应用（`flutter_app/`）按平台自适应导航，桌面固定入口为：**总览、设备、备份、存储、传输、设置**；手机保留底部主导航，细分功能在各自页面展开。主要能力页面：

| 模块 | 能力 |
| :--- | :--- |
| **总览 / 总览工作台** | 剩余配额、我的设备、备份任务、存储池、健康状态、保活等级、实时吞吐；电视与投屏、同步与下载入口 |
| **设备与配对** | mDNS 发现、二维码/PIN 配对、手动地址（IPv4/IPv6/域名/端口）、设备指纹确认、待处理配对请求、更改连接地址、连接与双向目录 |
| **备份** | 同步规则、实时/每日/手动计划、设备组规则与绑定、策略门控、进度流、暂停与重试 |
| **存储 / Vault** | 创建与查看存储池（单卷 / 串联 / 镜像）、配额与加密开关、快照巡检、密钥备份、快照清单与恢复 |
| **传输 / 剪贴板** | 文字与文件快传、大文件分片队列、收发历史、设备在线态、暂停与重试 |
| **文件中心 / 历史版本** | 本机与远端文件浏览、媒体库、计划复制/下载队列、卷身份保护、离线副本、快照浏览与选择恢复、导入 WebDAV、异地互联入口 |
| **云盘** | 已有 rclone 连接、临时 WebDAV、本机目录连接、目录浏览、上传下载与独立云盘队列 |
| **电视与投屏** | 媒体收录、电视网页服务、DLNA/Google Cast 搜索与投放、按需转码设置、遥控与播放状态 |
| **远程桌面** | 共享本机桌面、逐次授权请求、仅查看/请求控制、会话面板 |
| **插件接口** | 导入插件清单、按次授权文件与目录、查看/接受/拒绝标签建议、撤销授权 |
| **设置** | 服务与诊断、角色模式（`client_only` / `server_only` / `dual`）、IPv6 双栈、开机自启、Web 密码、备份存储位置、外观与皮肤、动效偏好、开场片头、语言与主题 |

### 外观与可访问性

- 随包携带三档真实 OpenType/CFF WOFF2 字重（Normal 350 / Medium 500 / Bold 700），由 Rust 解码后注册，避免系统仿粗；
- 24 枚线性 SVG 图标系统，深/浅主题与内置单色/双色皮肤共用；
- 全窗口共享斜入射光场，指针/触摸改变光场位置，开启“减少动态效果”时关闭位移与流光；
- 键盘焦点可见、`Semantics` 语义合并、可点卡片具备按钮语义、破坏性操作二次确认；
- 开场片头默认前 5 次播放 3 秒，可在“外观与动效”中跳过或修改偏好；
- 设计规范详见 [DESIGN.md](DESIGN.md) 与 [PRODUCT.md](PRODUCT.md)。

---

## 互联：局域网、公网、中继与临时邀请

### 自动发现与配对

- **mDNS-SD**（`_lanvault._tcp.local.`）零配置发现；
- **UDP 7843 广播**兜底，路由器屏蔽 mDNS 时仍可用；
- 6 位 PIN 配对 + X25519 ECDH + Ed25519 身份签名；二维码传递 PIN 与指纹；
- 配对入口在“设备 → 配对新设备”，支持局域网、公网 IPv4、IPv6、DNS 与中继；接收方可在主机上核对请求后同意/拒绝。

### 自动选路与故障切换

`crates/lanvault-ffi/src/routes.rs` 为已配对设备维护最多 8 条端点（直连或中继），仅并发探测无副作用的 HTTPS 请求：优先直连，同级按本次响应耗时排序；验证设备身份、签名续期、前一个端点与授权状态后才切换活动路径。同一文件写请求不会同时发到多条路径。自动重连开启时每 15 秒检查备用连接；局域网 DHCP 换址时要求设备 ID、指纹、地址族、端口一致并重新校验 TLS 指纹后才替换。

### 自建中继

每个中继实例服务一台 NAS，客户端连接端口与 NAS 注册端口分离，客户端不持有中继密钥：

```sh
cargo build --locked --release -p lanvault-relay
umask 077
./target/release/lanvault-relay keygen > "$HOME/.everyonenas-relay.key"
export EVERYONENAS_RELAY_KEY="$(cat "$HOME/.everyonenas-relay.key")"
./target/release/lanvault-relay 0.0.0.0:17841 0.0.0.0:17842
```

在 NAS 端通过 `EVERYONENAS_RELAY_ADDR` 与 `EVERYONENAS_RELAY_KEY` 环境变量指定注册地址和密钥；未设置时不会联系任何中继。中继只转发字节，设备 TLS 仍建立在客户端与 NAS 之间。详见 [公网传输与远程桌面](docs/REMOTE_ACCESS.md)。

### 异地互联 · 临时邀请

Windows 独立的 `everyonenas-peerlink.exe`（`tools/peerlink`）提供基于 iroh 1.7 的临时 QUIC 邀请：

- 主机“生成临时邀请”（含设备编号、指纹、临时连接信息与地址，不含备份密钥）；
- 对方“粘贴邀请 → 连接并验证设备”，主机核对后再使用传输、备份等页面；
- 会话最长 8 小时，进程退出后连接失效；不会自动撤销已建立的设备配对。

构建：`cargo build --locked --release --manifest-path tools/peerlink/Cargo.toml`。详见 [PEERLINK.md](docs/PEERLINK.md)。

---

## 同步传输、双向目录与断点续传

### 大文件快传与出站队列

- 大于 5 MiB 的文件自动进入 2 MiB 分片队列，单文件上限 16 GiB，保留原始文件名；
- 流式复制同时计算 BLAKE3，暂存完成后持久化目标；重启沿用消息 ID，向接收端查询分片清单，仅补缺失分片；
- 文字/小附件与大文件分通道调度，目标级瞬态失败按 2、5、15、30、60、120 秒退避（封顶 120 秒，最多 36 次），过期会话尝试续签一次；
- 出站队列与快传、历史快照、双向同步队列相互独立。

### 配对目录双向同步

两端在“设备 → 设备详情 → 连接与双向目录”分别授权/绑定独立工作目录：

- 接收端只接受已配对 TLS 设备会话；授权与设备公钥、配对时间、随机授权 ID 和目录身份绑定；
- 远端只提交相对路径，没有远程授权、删除或改名命令；拒绝符号链接、Windows 重解析点、逃逸路径与暂存区越界；
- 分段 2 MiB，最终写入前 BLAKE3 校验，旧件保存在目录下 `.everyonenas-sync` 作为历史；
- 客户端比对上次一致摘要、当前本地摘要与远端摘要：单方变化更新另一方，双方都改则保留原件并列出冲突路径；删除不传播，改名可能导致旧名重现；
- 最多扫描 20,000 条目，单文件至多 16 GiB，单次清单接收上限 32 MiB；每方向每 60 秒检查一次。

### 镜像中断恢复

已授权本机镜像在下次运行、源扫描完整后先恢复日志，再扫描目标；遇到目标外部修改或无法确认的副本时保留文件、标记阻塞并停止推进修订号，待用户处理一致后继续。

---

## 公网接入与逐次授权远程桌面

### 连接方式

| 场景 | 服务端 | 查看端或发送端 |
| :--- | :--- | :--- |
| 同一局域网 | 保持原有设置 | 扫描或手动输入局域网地址 |
| 公网 IPv4 | 需要可从外部到达的 TCP 端口（默认 7842） | 输入公网 IPv4 或 DNS/DDNS 域名与外部端口 |
| IPv6 直连 | 在“设置 → 服务与诊断”开启“IPv6 直连”，重启后台服务 | 输入可达 IPv6 或域名，端口单独填写 |
| 两端均无法接收入站连接 | NAS 主动连接自建中继注册端口 | 填写中继主机和客户端端口 |
| 已有虚拟网络 | 确认虚拟网内两台设备互访 | 填虚拟 IP 和 NAS 服务端口 |

独立服务可在配置中设置 `bind_addr = "dual"`（Windows 服务另支持 `LANVAULT_BIND_ADDR=dual`）监听 IPv4/IPv6 双栈。管理员登录与管理会话限回环、私有或链路本地来源；中继始终只接受设备访问。应用不会自动配置路由器、运营商映射或防火墙。

### 远程桌面

- 被控端使用普通权限运行 Windows 桌面应用并启动内置服务，在“设备 → 共享本机桌面”开启；
- 查看端从已主动配对设备进入“远程桌面”，选择仅查看或请求控制；
- 被控端在 45 秒内拒绝、仅允许查看或允许查看和控制，仅查看不能升级权限；一次只接收一个请求或会话；
- 分享整个主屏幕，画面按需轮询，长边不超过 1440 像素的 JPEG，约 150 ms 调度采集；支持点按、鼠标、滚轮与常用键盘按键，远端无法操作 EveryoneNAS 自身；
- 被控端可随时“立即停止共享”，离开页面、最小化、锁屏、吊销配对或查看端断开都会结束会话；宿主/查看端心跳期限 3/8 秒，单次授权最长 30 分钟，重连需再次授权；
- 当前不含音频、剪贴板联动、多显示器选择或无人值守。

详见 [REMOTE_ACCESS.md](docs/REMOTE_ACCESS.md)。

---

## 电视、投屏与硬件转码

1. 在“总览 → 电视与投屏”收录本机媒体文件夹，或勾选部分本机影片“投到电视”；
2. 开启电视端服务，默认端口 7846（占用自动换端口），多网卡可选局域网地址，平板可扫码打开；
3. 电视浏览器显示六位号码，主机核对号码与地址后允许连接；方向键选择，确定键播放/暂停，播放时左右跳转 10 秒，上键切到工具栏，返回关闭播放；
4. 主机可选择接收器并发送所选媒体，控制暂停、继续、进度、音量和上下项；网页可选择音轨、字幕、倍速、画质和全屏；
5. 同页可搜索 DLNA / Google Cast 接收端（SSDP + mDNS），确认设备后发送受限来源、单媒体与有效期的链接；
6. 网页检测到不兼容视频时改用 HLS：通过真实试编码选择 NVENC / Intel QSV / AMD AMF，无法工作时回退 CPU；按 4 秒分段生成 H.264/AAC，允许两份并发处理、合并同段请求，分段内存缓存上限 96 MiB，画质覆盖自动/480p/720p/1080p/2160p；
7. 电视端只使用局域网 HTTP，未做 HTTPS 加密，仅应在可信网络使用；不要把电视入口映射到公网。

相关配套程序（不随仓库提交，运行时放置于 `tools/`）：FFmpeg（经校验的 jellyfin-ffmpeg 8.1.3-2）、rclone 1.76.1；hls.js 已随 Flutter 资源打包。详见 [TV.md](docs/TV.md)。

---

## 云盘（rclone）

Windows 桌面版“云盘”入口通过本机 rclone 访问多种后端，不依赖 NAS 管理页面或中继服务：

- **已有配置**：自动寻找应用旁 `tools/rclone.exe`，其次 PATH；可手动选择可信程序；列出应用配置与系统配置中的连接；
- **本机目录连接**：将普通目录、已挂载 NAS 共享、网盘同步文件夹或外接盘通过 rclone alias 保存为可编辑入口，不复制文件、不发布网络；
- **临时 WebDAV**：输入 HTTPS 目录地址，仅在服务要求授权时填账号与应用专用密码；地址不接受内嵌密码、查询串或片段；断开连接即停止并清除参数与任务记录；
- **持久云盘配置**：经用户确认开启 rclone 官方交互配置，支持 Google Drive、OneDrive、S3、WebDAV 等；
- **传输**：浏览、筛选、建目录、查容量、上传文件/文件夹、下载（可另存为副本）；查看进度、速率与重试倒计时，可取消或手动重试；
- 传输队列在应用进程内继续执行，与快传、快照、双向同步队列独立；退出应用后不恢复未完成任务；移动端不启动 Windows 云盘程序。

数据与权限边界、rclone 配置位置、`copyto`/`copy --immutable --checksum` 语义、发布包组织与验证见 [CLOUD.md](docs/CLOUD.md)。

---

## 外接存储与快照按需盘

### 新建存储任务

在“总览 → 同步与下载 → 新建同步”选择移动硬盘备份、相机/SD 卡导入、双向同步等模式：

- Windows 目录任务自动记录来源卷、目标卷与相对目录，并显示卷序列号；
- 拔走目标盘后到期任务等待并提示原卷不可用；原盘重新连接后每 20 秒检查一次，盘符改变时按卷标识重新定位；
- 重新格式化或更换设备需另建任务，避免误用旧副本历史；
- 该本机卷核验仅覆盖文件中心计划复制、双向目录任务与队列下载。

### 快照按需只读盘

在“总览 → 文件中心 → 存储与设备 → 快照按需盘”：

- 已有 WinFsp 时选择“只读盘符”（经应用旁 `tools/rclone.exe` 以只读 WebDAV 挂载）；
- 或使用“本机 WebDAV 地址”（依赖系统 WebClient），临时地址只监听了 IPv4 回环随机端口；
- 浏览目录只读清单，首次打开/预览时取回完整文件并校验，之后可重复读取并支持字节范围，并发取回上限两个不同文件；
- 快照文件名冲突、大小写冲突或路径既文件又目录时会拒绝挂载并说明原因；
- “管理按需盘 → 断开按需盘”结束会话；已取回文件仍可从“离线副本”访问或释放。

详见 [DRIVES.md](docs/DRIVES.md)。

---

## 本机插件接口 v1

“文件中心”选中本机文件 → “授权插件”，或进入“插件接口”导入清单：

- 清单 `api` 固定为整数 `1`，`id` 为 3–81 个小写字母/数字/点/连字符，名称与版本各 1–80 字符，清单上限 16 KiB；
- 权限必须含 `catalog.read`，可选 `file.read` 与 `tags.propose`，未知权限拒绝加载；
- 每次授权生成独立临时凭据（`endpoint` + `token`，最长 1 小时，应用退出自动失效），监听 `http://127.0.0.1:随机端口/v1`，禁止浏览器跨域请求；
- 提供 `GET /catalog`、`GET /files/{id}`、`POST /tags/{id}`；标签建议等待用户逐条接受或拒绝；撤销后立即停止后续访问，最后一份授权撤销后关闭监听端口；
- 不会执行清单代码、不会安装插件、不会打开新的外网监听，也没有删除、覆盖、执行命令或读取未授权目录的 API；
- 示例见 [examples/plugins/tag-by-type](examples/plugins/tag-by-type)，完整契约见 [PLUGIN_API.md](docs/PLUGIN_API.md)。

---

## REST / WebSocket API

服务端基于 Axum 0.8，所有受保护接口校验 `lv_session` Cookie（与设备会话）；请求体与字段契约以 [ARCHITECTURE_CONTRACTS.md](docs/ARCHITECTURE_CONTRACTS.md) 为准。

| 类别 | 主要路由 |
| :--- | :--- |
| 鉴权 | `POST /api/auth/login`、`POST /api/auth/logout` |
| 系统 | `GET /api/system/status`、`POST /api/system/restart`、`GET /api/capabilities` |
| Vault 与分块 | `GET/POST /api/vaults`、`PUT/GET /api/vaults/{vault_id}/chunks/{hash_hex}`、`POST /api/vaults/{vault_id}/chunks/check`、`POST /api/vaults/{vault_id}/chunks/exists`、`PUT /api/vaults/{vault_id}/devices/{device_id}` |
| 快照与恢复 | `POST /api/vaults/{vault_id}/snapshots`、`GET /api/snapshots`、`GET /api/snapshots/{snapshot_id}/manifest`、`GET /api/snapshots/{snapshot_id}/file` |
| 巡检 | `POST /api/scrub/trigger` |
| 对端与配对 | `GET /api/peers`、`POST /api/peers/pair`、`GET /api/peers/pair-requests`、`POST /api/peers/pair-requests/{request_id}/respond`、`POST /api/peers/pair-status`、`POST /api/peers/heartbeat`、`POST /api/peers/session/challenge`、`POST /api/peers/session`、`DELETE /api/peers/{device_id}` |
| 大文件传输 | `POST /api/transfers/init`、`PUT /api/transfers/{transfer_id}/parts/{part_index}`、`POST /api/transfers/{transfer_id}/commit`、`GET /api/transfers/{transfer_id}/status` |
| 消息与剪贴板 | `POST /api/clipboard`、`GET /api/clipboard/history` |
| 设备组与 v2 目录 | `/api/groups`、`/api/groups/{id}/members`、`/api/groups/{id}/rules`、`/api/rules/{rule_id}`、`/api/rules/{rule_id}/bindings`、`/api/mirror-roots`、`/api/mirror-roots/register`、`/api/bindings/{binding_id}/leases`、`/api/bindings/{binding_id}/catalog/commit`、`/api/bindings/{binding_id}/catalog/operations/{operation_id}`、`/api/bindings/{binding_id}/catalog`、`/api/bindings/{binding_id}/versions`、`/api/bindings/{binding_id}/versions/{version_id}/download` |
| 配对目录 / 远程桌面 | `POST /api/paired-folder`、`POST /api/desktop` |
| 诊断 | `GET/POST /api/debug/config`、`GET/DELETE /api/debug/logs`、`POST /api/debug/logs/client` |
| 实时通道 | `GET /ws`（Cookie 鉴权 WebSocket） |

WebSocket 事件包括 `telemetry`、`server_restarting`、`bit_rot_alert`、`clipboard_received`、`clipboard_status`、`group_sync_update`。

### 优雅重启

`POST /api/system/restart`：停接新任务 → WS 广播 `server_restarting` → 等待活跃块写入完成（≤ 3 秒）→ `PRAGMA wal_checkpoint(TRUNCATE)` → 进程以退出码 75 退出，由 SCM / Magisk 看门狗拉起。退出码 75 是约定的“重启信号”。

---

## Flutter ↔ Rust FFI 契约

两层桥接，共用同一套 Rust 实现：

### 1. `flutter_rust_bridge` v2（类型安全路径）

`crates/lanvault-ffi/src/api.rs` 与 `api_v2.rs` 暴露业务 API：配对、角色模式、本地服务、同步规则、设备组、镜像根、目录与版本、出站队列、配对目录、桌面宿主、系统总览、诊断与密钥备份等。

### 2. C-ABI JSON 通道（零代码生成路径）

```c
char* lanvault_ffi_invoke_json(const char* fn_name, const char* payload_json);
void  lanvault_ffi_free_string(char* ptr);
```

在 v1 指令之外新增 v2 指令，覆盖设备组、规则/绑定、镜像根、目录查询、版本恢复、离线补偿与出站消息等（详细清单见 `crates/lanvault-ffi/src/c_abi.rs` 与 [ARCHITECTURE_CONTRACTS.md](docs/ARCHITECTURE_CONTRACTS.md#8-v2-架构扩展契约设备组差异备份镜像同步与非阻塞消息出站)）。两个导出符号标注 `unsafe extern "C"` 并附 `# Safety` 文档。

### 3. Android JNI

`target_os = "android"` 下导出与 Kotlin `external fun` 匹配的 JNI 符号，供 `ShizukuUserService` 与 `RootDaemonService` 在特权进程中直接驱动 Rust 服务端。

---

## Android 四级保活与 Windows 服务

### Android 四级保活

不假设某一级一定可用，探测能力后自动降级：

```
LEVEL_3_MAGISK_DAEMON   Magisk 模块，开机脚本拉起守护进程
        ▲ 不可用
LEVEL_2_ROOT_LIBSU      root + libsu，直接 fork 守护进程
        ▲ 不可用
LEVEL_1_SHIZUKU         Shizuku（免 root 的 ADB 权限），AIDL 绑定用户服务
        ▲ 不可用
LEVEL_0_FOREGROUND      前台服务 + 通知常驻，最保守但最通用
```

| 组件 | 作用 |
| :--- | :--- |
| `PrivilegeDetector.kt` | 按能力从高到低探测，返回可用等级 |
| `RootDaemonService.kt` | LEVEL_2 守护进程 |
| `ShizukuBridge.kt` / `ShizukuUserService.kt` | LEVEL_1 AIDL 绑定 |
| `KeepAliveService.kt` | LEVEL_0 前台服务与传输/Wi-Fi/CPU 锁 |
| `BootReceiver.kt` | 开机自启 |
| `magisk-module/service.sh` | LEVEL_3 启动脚本 |

R8 Full Mode 下 `proguard-rules.pro` 保留全部 JNI 方法、AIDL 接口与 Shizuku/libsu 类。

### Windows 服务

- `lanvault-win-svc.exe` 在 Session 0 运行，不依赖用户登录；
- 自动创建防火墙规则（TCP 主端口、mDNS UDP 5353、发现 UDP 7843）；
- 卷以 Win32 Volume GUID 绑定，盘符漂移后自动修正；
- 桌面端窗口直连 `lanvault_ffi.dll`，构建后自动复制到输出目录。

---

## 构建与运行

### 前置条件

| 工具 | 版本 | 用途 |
| :--- | :--- | :--- |
| Rust | `stable`（`rust-version = 1.88`，已验证 1.100.0） | 全部 Rust crate |
| Flutter | `3.24+`（Dart SDK `>=3.5.0`） | 桌面 / Android UI |
| Android NDK | `28.2.13676358`（已验证） | Android `.so` 交叉编译 |
| JDK | `17` | Gradle / AGP |
| Node.js | 任意 | 仅在使用归档 Web UI 等场景需要（可选） |

### 1. 克隆与 Rust 工作区

```powershell
git clone https://github.com/HIMKUG/EveryoneNAS.git
cd EveryoneNAS

cargo build --release --workspace
cargo test --workspace --locked
```

主要产物：

| 文件 | 说明 |
| :--- | :--- |
| `target/release/lanvault-server.exe` | 独立服务端 |
| `target/release/lanvault_ffi.dll` | Flutter / C 调用动态库 |
| `target/release/lanvault-win-svc.exe` | Windows 服务宿主 |
| `target/release/lanvault-relay.exe` | 公网中继 |

### 2. 启动服务端（可选独立运行）

```powershell
copy .env.example .env
.\target\release\lanvault-server.exe --config .\server.json
```

`server.json` 示例：

```json
{
  "bind_addr": "0.0.0.0",
  "port": 7842,
  "vault_root": "D:/EveryoneNAS",
  "default_quota_bytes": 107374182400,
  "web_password": "change-this-password",
  "device_name": "EveryoneNAS-Home",
  "keep_alive_level": "WIN_SERVICE"
}
```

服务端只提供 API/WS；日常使用通过 Flutter 工作台连接（Web 管理台已归档，不再随二进制发布）。

### 3. Flutter 客户端

```powershell
cd flutter_app
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

### 4. 一键发行脚本

```powershell
.\scripts\build_windows_release.ps1            # 输出 dist/windows-release/、ZIP 与 SHA-256
.\scripts\build_windows_release.ps1 -Clean     # 旧产物移入历史备份目录
.\scripts\build_windows_release.ps1 -SkipWinSvc -OutputDirectory D:\dist
.\scripts\build_android_release.ps1            # 输出 dist/android-release/（arm64-v8a APK）
.\scripts\build_android_release.ps1 -BuildAab  # 额外构建 AAB
```

Android 脚本通过 `cargo-ndk` 编译 `+neon,+aes,+sha2` 且满足 Android 15 16KB 页对齐的 `liblanvault_ffi.so`，并使用 R8 Full Mode + Dart 混淆与符号剥离。`scripts/package_tv.ps1` 用于组装包含 `tools/`（FFmpeg、rclone）、文档与示例插件的预览包。

### 5. 中继与临时邀请助手

```powershell
cargo build --locked --release -p lanvault-relay
cargo build --locked --release --manifest-path tools/peerlink/Cargo.toml
```

将 `everyonenas-peerlink.exe` 放到应用同级 `tools/` 目录即可在“文件中心 → 异地互联”使用。

### 6. 运行回归脚本

先构建调试版 FFI DLL 与中继，再把它们所在目录作为参数：

```powershell
cargo build --locked -p lanvault-relay
cargo rustc --locked -p lanvault-ffi --lib --crate-type cdylib
python scripts/test_wan.py <target-debug-dir>
python scripts/test_peer_sync.py <target-debug-dir>
python scripts/test_peerlink.py <target-debug-dir>
python scripts/test_library.py <target-debug-dir>
```

这些脚本只使用临时测试数据；详见 [NETWORK_STATUS.md](docs/NETWORK_STATUS.md) 与各脚本头部说明。

---

## 项目结构

```
EveryoneNAS/
├── Cargo.toml                      工作区与统一依赖版本（v0.2.2）
├── Cargo.lock                      完整锁定依赖
├── rust-toolchain.toml             stable + x86_64-pc-windows-msvc / aarch64-linux-android
├── .cargo/config.toml              16 线程构建与平台指令集
├── crates/
│   ├── lanvault-core/              crypto / chunker / db / db_v2 / discovery / protocol / path_norm / woff2
│   ├── lanvault-server/            vault / scrub / gc / auth / tls / web（Axum、配对目录、桌面）
│   ├── lanvault-client/            watcher / scanner / sync_engine / mirror_engine / outbox / reconnect / clipboard / transport
│   ├── lanvault-ffi/               api / api_v2 / c_abi / routes / paired_sync / desktop / desktop_windows / frb_generated
│   ├── lanvault-relay/             单 NAS 专用中继
│   └── lanvault-win-svc/           SCM 服务 / 防火墙 / Volume GUID
├── tools/peerlink/                 iroh QUIC 临时邀请助手（独立 workspace）
├── flutter_app/
│   ├── lib/main.dart               应用外壳、导航与全局状态
│   ├── lib/bridge/lanvault_bridge.dart  FFI 绑定
│   ├── lib/features/**             总览/设备/备份/存储/传输/文件中心/云盘/电视/远程桌面/插件/设置
│   ├── lib/theme/**                新拟态主题、皮肤、字重、图标、光场与动效
│   ├── lib/widgets/**              工作台控件、导航与标题栏
│   ├── assets/tv/hls.min.js        随包的 HLS 播放脚本
│   ├── assets/fonts/               三档思源黑体 WOFF2
│   ├── windows/                    Flutter Windows runner
│   ├── android/                    原生保活层、AIDL、Magisk 模块
│   └── test/                       13 个 Widget / 集成测试文件
├── scripts/                        发行构建、预览打包与 Python 多进程回归
├── examples/plugins/tag-by-type/   插件接口示例
├── docs/                           架构契约、功能说明、审查记录、宣传图与交接文档
├── archive/web-ui-2026-11-26/      已归档的旧静态 Web 管理台
├── release-signing/                发布签名密钥说明与示例
└── third_party/notices/            第三方许可（FFmpeg GPLv3）
```

---

## 验证与测试

### 常规检查

```sh
cargo test --workspace --locked
cargo clippy --workspace --all-targets
cd flutter_app
flutter analyze
flutter test
```

### 已有回归证据（见 docs/）

- **Rust 测试**：客户端、核心库、FFI、中继与服务端测试覆盖设备组、目录版本、镜像中断恢复、分块去重、在线租约、桌面中继、快照与恢复、出站队列等；文档记录的最近一轮约 86 项通过（见 [TRANSPORT_REVIEW_2026-12-13.md](docs/TRANSPORT_REVIEW_2026-12-13.md) 与 [NETWORK_STATUS.md](docs/NETWORK_STATUS.md)）；
- **多进程脚本**：`scripts/test_wan.py` 验证 DNS 配对、IPv6 回环直连、回环中继传输与即时替换原件；`scripts/test_peer_sync.py` 验证直连/中继切换、断线补偿、重寻址、双向目录与授权拒绝；`scripts/test_peerlink.py` 在关闭公共中继的回环环境验证双进程 QUIC 配对与逐字节一致；`scripts/test_library.py` 验证快照索引与部分恢复；
- **Flutter 测试**：`flutter_app/test/` 覆盖工作台宽窄布局、控件尺寸、皮肤对比度、云盘、电视/扩展、远程桌面查看器、卷身份与文件库等；
- **发布构建**：Windows 与 Android Release 由 `scripts/build_*_release.ps1` 构建并输出校验文件。

具体数量、环境和未覆盖项以 `docs/` 中被引用文档的实测记录为准。

---

## 文档索引

| 文档 | 内容 |
| :--- | :--- |
| [docs/ARCHITECTURE_CONTRACTS.md](docs/ARCHITECTURE_CONTRACTS.md) | 跨端类型、路由、FFI 与设计 Token 的单一事实源 |
| [docs/REMOTE_ACCESS.md](docs/REMOTE_ACCESS.md) | 公网直连、自建中继、远程桌面授权与验证 |
| [docs/NETWORK_STATUS.md](docs/NETWORK_STATUS.md) | 自动选路、设备组补偿、配对目录与实测限制 |
| [docs/TRANSPORT_REVIEW_2026-12-13.md](docs/TRANSPORT_REVIEW_2026-12-13.md) | 传输与自愈审查、修复链路、实测数据与待办 |
| [docs/PEERLINK.md](docs/PEERLINK.md) | 临时邀请异地互联 |
| [docs/CLOUD.md](docs/CLOUD.md) | 云盘 rclone 接入、数据边界与发布包 |
| [docs/TV.md](docs/TV.md) | 电视网页、DLNA/Cast、转码与配套程序 |
| [docs/DRIVES.md](docs/DRIVES.md) | 外接存储卷身份与快照按需只读盘 |
| [docs/PLUGIN_API.md](docs/PLUGIN_API.md) | 本机插件接口 v1 |
| [DESIGN.md](DESIGN.md) / [PRODUCT.md](PRODUCT.md) | 界面规范与产品约束 |
| [docs/RELEASE_NOTES_v0.2.2.md](docs/RELEASE_NOTES_v0.2.2.md) | v0.2.2 变更与修复记录 |
| [docs/handoff/](docs/handoff/) | UI/主题/重构交接与审计清单 |
| [docs/research/](docs/research/) | 外部项目与平台调研笔记 |

---

## 已知限制

- **公网与中继**：需要至少一条实际可达的直连、域名或已配置中继；未部署公网服务、未自动配置路由器或实现通用 UDP 打洞；未实测运营商 NAT、真实 DHCP 换址或双栈漫游；自建中继可见连接地址、流量与时间。
- **Android**：APK 可构建并包含完整原生库与 JNI 符号，但真机端到端（锁屏后台、切网、杀进程重启、厂家后台限制）仍需逐项验证；Magisk/Root/Shizuku 级别依赖设备权限。
- **配对目录**：同步普通文件，空目录不独立传播；中断文件下一轮从头传输；旧件保存在 `.everyonenas-sync` 且不自动清理；尚未验证 FAT、Android 共享存储、外接盘与真机息屏；验证基于应用内启动的存储服务。
- **镜像与设备组**：远端镜像仍受明确限制；设备组离线补偿依赖调度探测；历史版本恢复主要面向本机数据库/本机服务端库，远端版本取回与磁盘满/中断场景需单独验证。
- **电视与转码**：DLNA/Cast 与真实电视品牌固件、音响、遥控器未逐台测试；未实测完整 4K HDR、杜比视界、长时多机并发或字幕烧录；电视入口为局域网 HTTP，不能暴露公网。
- **云盘**：通过外部 rclone 调用，未验证真实 Google Drive / OneDrive / S3 账号登录、运营商网络与外部 HTTPS WebDAV；不同后端能力（配额、原子改名、断点恢复）不一致；未实现字节级崩溃恢复。
- **快照按需盘**：盘符模式依赖 WinFsp 且不自动安装驱动；WebDAV 地址模式受系统 WebClient 大小/响应时间限制；本轮未做实际 USB 热插拔、WinFsp 挂载或资源管理器联调。
- **插件接口**：仅 v1 本地按次授权接口，无应用市场、容器、虚拟机或执行插件代码；凭据最长 1 小时，不应写入日志或命令行。
- **智能相册/AI 检索**：当前不提供，保留普通文件浏览、媒体播放、相机备份与 OCR 文件索引。
- **发布件**：公开分发前应在目标平台验证启动、服务启停、备份恢复，并检查 EXE/DLL 的 Authenticode 签名；仓库内附带 Android 发布签名材料，请妥善保管。

---

## 许可证

除另有说明外，本项目采用双许可，任选其一：

- **MIT License**
- **Apache License, Version 2.0**

第三方配套程序与资源遵循各自许可（如 FFmpeg GPLv3、rclone MIT、hls.js Apache-2.0、思源黑体 OFL），见 [third_party/notices/](third_party/notices/) 与各文档。

---

<div align="center">

<img src="docs/promo/09-closing.png" alt="一条光纤弧线在画面下三分之一掠过，交汇处停着一枚水晶" width="720" />

**EveryoneNAS** — 你的数据，留在你自己的网线里。

`Made with Rust · Flutter · Flutter 工作台 · 可自建中继`

</div>
