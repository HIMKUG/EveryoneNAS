# EveryoneNAS · Windows 电视与互联预览版

解压完整目录并双击 lanvault_app.exe。应用会使用现有的本机配置，建议先用一个测试目录体验。不要单独移出可执行文件。若旧版已运行，请先正常关闭旧版。

## 在电视或浏览器上播放

1. 在「总览 → 电视与投屏」收录存有视频、音乐的本机文件夹。也可以进入影音列表，勾选部分本机影片，选择「投到电视」。快照中的媒体先取回本机。
2. 检查共享范围，点击「开启电视端」。程序优先选择和在线设备相匹配的局域网地址，默认端口 7846，被占用时会自动换端口。多网卡可改选，以界面显示的网址为准。
3. 在同一可信局域网的电视浏览器打开这个网址，也可用平板扫码。若 Windows 防火墙询问网络范围，只考虑信任的专用网络。不要把电视入口映射到公网。
4. 屏幕显示六位号码。对照主机上出现的请求，确认号码和地址一致才点「允许连接」。网页会自动进入媒体库。方向键选择，确定键播放或暂停，播放时左右键跳转 10 秒，上键切换到工具栏，返回键关闭播放。
5. 主机可选择当前接收器，发送所选媒体，控制暂停、继续、进度、音量和上下项。网页可自行选择音轨、字幕、倍速、画质和全屏。部分浏览器禁止由远程命令首次自动播放，需在接收端按一次确定键。
6. 在主机上断开指定屏幕，或关闭整个电视服务。电视端只使用局域网 HTTP，内容和会话未做 HTTPS 加密，无法防止同网段侦听。仅在可信网络使用。请勿把用于绑定的号码当作长期密码。

## DLNA 和 Google Cast

在同页选择「搜索 DLNA / Google Cast」，接收端需要允许局域网设备发现。自动搜索通过 SSDP 和 mDNS 完成，确认接收设备后才发送媒体链接。链接限制来源地址、单个媒体及有效期。停止或切换后旧授权失效。Google Cast 使用默认媒体接收器，设备自签名证书未验证为厂商身份。连接前核对设备名称和 IP。浏览器里的系统投屏菜单依赖终端支持，未实现专用 AirPlay 协议栈或全桌面镜像。

接收器只支持部分格式时，先选 720p 再播放。有些旧 DLNA 电视只接收原片，不支持 HLS。此时优先尝试电视网页或另存为 MP4。DLNA 和 Cast 控制通过本机协议模拟验收，实际电视、不同品牌固件、真实音响和遥控器未逐台测试。

## 硬件转码

优先原片直放，网页检测到不兼容视频时改用 HLS。通过真实试编码选择 NVENC、Intel QSV、AMD AMF，无法工作时使用 CPU。选用硬件编码不表示解码、缩放、音频也全部使用 GPU。按 4 秒分段生成 H.264/AAC，不预先转完整部电影。允许两份并发处理，合并同段请求，分段内存缓存上限 96 MiB。切换到另一个时间点可直接请求目标段。画质包括自动、480p、720p、1080p、2160p，在片源与硬件允许的范围内提供。

本机测试使用 RTX 5060 Laptop 和约 17.5 秒、1280×720 的 HEVC 测试片。四个位置生成分段耗时约 0.37–0.43 秒，验证了尾段、随机跳转与重复请求合并。Chrome 真实播放后，主机成功发出跳转和暂停命令。Intel QSV 和 CPU 通过短片试编码。没有实测完整 4K HDR、杜比视界、长时多机并发或字幕烧录。

## 其他入口

- 「文件中心 → 异地互联」提供临时 QUIC 邀请。常驻设备的双向同步入口在设备详情。详见 docs/PEERLINK.md 和 docs/NETWORK_STATUS.md。
- 「云盘」支持已有 rclone 配置、临时 WebDAV 和本机目录。详见 docs/CLOUD.md。
- 「存储与设备」提供卷身份保护与只读快照按需盘。挂载依赖 WinFsp。详见 docs/DRIVES.md。
- 「插件接口」仅开放按次授权的本地 v1 接口。详见 docs/PLUGIN_API.md。示例在 examples/plugins/tag-by-type，未提供应用市场、容器或虚拟机。
- 现阶段不提供智能相册。保留普通文件浏览、媒体播放、相机备份和 OCR 文件索引。AI 检索保留延期提示，未启动模型服务或下载模型。

## 参考和配套程序

- [Jellyfin 动态 HLS](https://github.com/jellyfin/jellyfin/blob/master/Jellyfin.Api/Controllers/DynamicHlsController.cs) 的按段处理与生命周期，[FFmpeg 8.1.3-2 发布版](https://github.com/jellyfin/jellyfin-ffmpeg/releases/tag/v8.1.3-2) 及[对应源码](https://github.com/jellyfin/jellyfin-ffmpeg/tree/v8.1.3-2)。本地独立程序置于 tools，随附 GPLv3 文本。原始 Windows 包 SHA-256 为 b65dd5011a80b5abec08bd559489cf188217238c8e38b5bf553504c974f5694d。
- [hls.js 1.7.5](https://github.com/video-dev/hls.js/tree/v1.7.5) 浏览器端 HLS 播放。使用 npm 公布的 SHA-512 校验，页面脚本在本机提供，无需 CDN。
- [PyChromecast](https://github.com/home-assistant-libs/pychromecast/blob/master/pychromecast/controllers/media.py) 的媒体会话与播放命令、[async-upnp-client](https://github.com/StevenLooman/async_upnp_client/blob/development/async_upnp_client/profiles/dlna.py) 的 DLNA 控制流程。协议客户端为 Dart 独立实现。
- [rclone 1.76.1](https://github.com/rclone/rclone/releases/tag/v1.76.1) 作为独立命令行程序调用，随附许可。未包含个人 rclone 配置或账号。
