# EveryoneNAS 界面与控件规范

桌面工作台按总览、互联和数据组织七个固定入口。设备组在设备页切换，扫描与手动连接属于添加设备，备份位置和恢复记录放在抽屉。设置有单独的目录与返回入口。手机保留总览、设备、传输、存储、备份五项底部导航（统一线稿 SVG + 中文标签）。选择收件人仅影响传输页，不改变其他工作区状态。

## 标志

[线稿](flutter_app/assets/brand/everyonenas.svg) 是三分之四视角的双盘 NAS。机壳、两个盘位、指示灯和侧面开孔均由线条构成。小尺寸先省去侧面细节，再省去指示灯，避免线条合并。黑白版随背景切换，图标本体不用字母。应用内部、片头、Windows ICO 和 Android 五档启动图均从 [NasMark](flutter_app/lib/theme/brand_mark.dart) 生成。导出工具放在 [tool/export_brand.dart](flutter_app/tool/export_brand.dart)，需要先构建原生库并确保动态库在搜索路径中。

## 真实三档字重与线性图标体系

本应用随包携带三档真实 OpenType/CFF WOFF2 字体（由 Rust `decode_woff2_to_sfnt` 并行解码后注册入同一字体族 `SourceHanSansOLD-Medium`），确保字重层级全部来自真实字形笔画而非系统仿粗：

| 字重档位 | 字体资产 | `OS/2 usWeightClass` | 压缩体积 | 主要职责 |
| --- | --- | ---: | ---: | --- |
| Normal（常规/细） | `SourceHanSansSC-Normal.woff2` | `350` | `11.31 MB` | 侧栏分类提示（互联/数据）、次级辅助说明、集合弱计数与元数据 |
| Medium（中等） | `SourceHanSansOLD-Medium.woff2` | `500` | `11.30 MB` | 正文、表单标签、列表对象名、常规按钮与状态徽章 |
| Bold（粗体） | `SourceHanSansOLD-Bold.woff2` | `700` | `11.66 MB` | 侧栏可点击栏目入口、页标题、分区标题与总览大号核心指标 |

中文标题与大字保持 `letterSpacing: 0`（仅纯阿拉伯数字核心指标按字面微调负字距）。

侧栏、底栏、页内动作与辅助反馈采用统一的 24 枚线性 SVG 图标系统（[nav_icons.dart](flutter_app/lib/theme/nav_icons.dart)，导出至 `flutter_app/assets/icons/*.svg`）：统一 `20×20` 视图盒、圆端圆折线描边（未选中 `1.55px`、选中态 `1.78px` 并附 `11%` 极淡内填充），确保在深/浅主题、单双色皮肤与关闭动效时保持同等辨识度。

## 侧栏阶梯层级与跨控件语义

侧栏（宽度 `218px`）严格区分**不可交互的分类提示**与**可点击的导航目的地**：

- **分类提示**（`互联`、`数据`）：`11.5/16` 真实 Normal (`350`)、`slateMuted` 弱色、包裹 `ExcludeFocus` 不进入 Tab 顺序；通过**组前大留白 `22px` + 组后小留白 `6px`** 建立视觉归属。
- **导航入口**（`总览`、`设备`、`传输`、`远程桌面`、`存储`、`备份`、`历史版本`、`设置`）：`17px` 线性 SVG + `10px` 间距 + `15/22` 真实 Bold (`700`) 中文标签 + 行尾等宽右对齐计数槽。
- **刻意错列（非失误）**：分类提示左缘 `x≈24`，SVG 图标左缘 `x≈26`，导航栏目文字左缘 `x≈51`；类别名与类别名共线，所有可点击栏目名之间严格共线（误差 `≤ 0.5px`），通过图标槽清晰表达父子归属。

公共语义控件沉淀在 [workspace_controls.dart](flutter_app/lib/widgets/workspace_controls.dart)，避免只读信息、跳转链接、行内选择与命令按钮长成同一种灰字：

- `WorkspaceSectionHeader`：分区粗体标题 + 弱化等宽计数 + 可选截断说明（如 `显示前 3 项`） + 右侧带箭头和悬停胶囊底的 `WorkspaceLinkAction`。
- `WorkspaceActionTrigger<T>`：行内可修改的枚举触发器（如备份计划 `实时 · 增量 ⌄`），带 1px 描边、下箭头、悬停态与提交中旋转指示器，失败时回滚并提示原因。
- `WorkspaceObjectRow`：对象主行（设备、备份规则、健康项、连接方式），明确分离**前置图形、标题/副标题、常驻状态槽（悬停/触屏永不隐藏离线与异常原因）、独立行尾操作槽**。
- `WorkspaceStatusBanner`：整机/页面级状态条（实时运行态、待重启生效、错误重试、权限与保活引导），严格区别于用户可编辑偏好。
- `WorkspaceFilterChip`：筛选切片（设备在线态、快照保留层级、皮肤色系），带选中描边与完整语义。

## 从控件决定版面

[ControlSize](flutter_app/lib/theme/control_metrics.dart) 规定大小，`NeuButtonTone` 规定操作优先级，`expanded` 决定横向是否铺满。三者独立选择。以下为本项目默认值，单位为 Flutter 逻辑像素：

| 档位 | 最低高度 | 按钮左右内距 | 圆角 | 同组操作间距 | 字号 | 用途 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| small | 28 | 10 | 6 | 6 | 12.5 | 列表行、卡片内的次要操作与筛选 |
| medium | 36 | 14 | 8 | 8 | 14 | 页头、表单、弹窗与常规按钮 |
| large | 44 | 18 | 11 | 12 | 15 | 授权、恢复等独立确认动作 |

Android 和 iOS 上按钮、输入框、下拉栏最小高度为 `48`，底栏触达区 `≥ 50`。窄窗口采用更舒展的操作区，文字缩放时允许增高。长按钮优先用于抽屉与窄屏，与同档普通按钮等高。

- 同一操作组只突出一个主动作（例如设备空态页头已有主按钮 `添加设备` 时，空态卡片提供次级 `手动输入地址` 快捷入口，不叠放双主按钮）。深浅主题反转主按钮，次按钮使用 1 像素描边。
- 焦点、悬停和加载状态不改变标签占位。加载时指示器在原有文字中心出现。
- 输入与下拉共用表单外壳。标签下留 `6`，字段间 `16`，分组间 `24`，桌面内容边距与双栏间距 `32`。
- 容量与进度使用不同语义：剩余配额按“已设配额 − 已用空间”计算，并就地提示配额不等同于物理磁盘全部剩余量；同步进度标明聚合值，不冒充单任务实时进度；全局暂停与单规则开关视觉与文案完全分层；桌面远控必须逐次授权且可随时一键断开。
- 已保存偏好与当前实际运行状态分离表达（例如服务与诊断页单独呈现实时运行状态与 IPv6 实际监听状态，修改 IPv6 偏好时若服务正在运行则明确提示重启后生效）。

## 光与运动

默认黑曜石 / 大理石主题区分背景、导航、正文和浮层，同时兼容全部内置单色与双色皮肤。全窗口共用一个斜入射光场（`WorkspaceLight` / `LightSurface`），连续覆盖导航、工作区、标题栏和浮层。指针或触摸改变光场位置和亮度，按钮与行边缘提供局部反射。静止时停止动画，真实活动进度才出现流动高光，开启系统“减少动态效果”时关闭位移与流光。启动片头保持 3 秒，日出位置逐渐揭开已挂载的工作台，标志落至标题栏实测位置；默认前 5 次播放，可在外观与动效中选择不播放或每次播放。

## 对齐与例外验收

首页采用 [WorkspaceGrid](flutter_app/lib/theme/control_metrics.dart) 与按角色拆分的光学轨道：

- 页标题 `24/32` (Bold)、分区标题 `16/24` (Bold)、行主文字 `14/20` (Medium)、说明与元数据 `12.5–13/18` (Normal/Medium)、大号核心指标 `48/53` (Bold) 与 `21` (Medium) 单位共基线。
- **跨列同级共轴**：左列主摘要卡顶部标签（`剩余配额`）与右列 `我的设备` 分区标题、`备份任务` 与 `存储池` 分区标题各自严格共水平中轴（误差 `≤ 0.5px`），同列分区标题左缘对齐。
- **有据对齐例外**：
  1. **大号数字左边距补偿**：思源黑体数字 `1` 的字面左边距明显宽于 `4`，大号数字应用首字形 bearing 光学负偏移，仅补偿可见墨迹不移动热区；换字族或字号时须复测 `1/4/8` 与单位。
  2. **对象行图标缩进**：总览与列表对象行引入 `32–36px` 前置图标槽后，对象名称相对分区标题刻意右移形成父子层级，同时同类对象行名称之间左缘对齐、纵向步距均匀（单行 `≥ 48px`）。
  3. **搜索面板键盘同步**：搜索结果按「已配对设备 → 功能与页面 → 设置」统一展平列表并维护高亮索引，方向键/悬停与 Enter 始终指向同一条目，单设备行明确区分“查看详情”与“发给此设备”。

## 参考与取舍

[Linear 的导航对齐复盘](https://linear.app/now/how-we-redesigned-the-linear-ui)、[Liferay 光学对齐案例](https://design.liferay.com/articles/best-practices/measured-vs-optical-alignment/)、[A List Apart 基线网格](https://alistapart.com/article/settingtypeontheweb/) 与 [justfont 字面框和中心线](https://blog.justfont.com/2012/12/hanzi-type-design-1/) 提供了排版与光学对齐检视方法；[Zed 按钮](https://github.com/zed-industries/zed/blob/main/crates/ui/src/components/button/button.rs) 与 [Forui 尺寸定义](https://github.com/duobaseio/forui/blob/main/forui/lib/src/widgets/button/button.dart) 参考了桌面密度分档；指针光场参考 [React Bits SpotlightCard](https://reactbits.dev/components/spotlight-card) 与 [Light Rays](https://reactbits.dev/backgrounds/light-rays) 并以 Flutter 本地绘制实现。具体像素数值与信息披露层级均依据 EveryoneNAS 真实用户任务、原图反馈和实测渲染确定。
