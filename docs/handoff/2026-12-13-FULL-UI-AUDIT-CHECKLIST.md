# EveryoneNAS 全前端十二维审计问题与修改执行清单（可无缝交接）

> **建立时间**：2026-12-13 · 分支 `SecrificeYuan/chore-pull-latest`
> **依据手册**：`docs/handoff/AI-UI-AUDIT-REDESIGN-PLAYBOOK.md`、`docs/handoff/2026-12-13-UI-HANDOFF.md`、`docs/handoff/UI-DESIGN-COVERAGE.md`、`DESIGN.md`、`PRODUCT.md`
> **使用说明**：本清单按模块列出首轮登记的 **43 个 UI 源码文件 / 72 项区块与弹窗、抽屉、状态** 列出 12 维缺陷、具体修改方案与现有测试护栏。每完成并核实一项即打勾 `[x]`；若中途交接给其他 AI，请先核对下方分项进度，再从首个未勾选 `[ ]` 项继续推进，勿重置脏工作区或覆盖 `dist/EveryoneNAS-Light/` 与 `dist/EveryoneNAS-Redesign/` 基线目录。

---

## 续作核验与交接

**范围校正**　最初的 72 项沿用为历史清点值。当前 `library_screen.dart` 的 `sections` 实际有 13 项，含云盘、插件接口、异地互联。电视与投屏占索引 1，旧清单中的相册、坐标地图、幻灯片描述需要重新对照当前路由。不要根据旧清单恢复已移除功能。截图张数不能用作全量分母。

**勾选口径**　A 为接手前已勾选项。B、C 已勾选项对应当前源码复核，自动测试和截图只覆盖其中一部分。复合项尚有未核实的细节时保留下方总项空框，已完成的部分拆列如下。

- [x] C5.1 分段条移入页头下方，限 0/2 和 1/4。独立页 3/5/6 无错误高亮。窄屏下拉有可见标签。见 `workbench_layout_test.dart`。
- [x] C5.2 目录抽屉去重复卡片与标题、空目录禁保存。任务抽屉异步获取池名，扫描、切换和计划立即刷新忙态。组规则同步降为次动作。
- [x] C6.1 恢复记录抽屉隐藏重复页头和卡片，校验嵌入模式去外框。归档设备名、常见归档原因和校验状态中文化。
- [x] C6.2 快照 ID 分标签展示，恢复记录按文件或快照区分，版本恢复增加选目录异常处理、覆盖确认、加载重试。
- [x] C7.1 重启服务与清空全部日志先确认。设置测试在 360 和 1280 宽度走取消路径并检查日志仍在。
- [x] D1 文件中心选择、表单、只读信息、风险确认迁移。移除中宽双导航，选中态、列间距、核验标识、收藏图标和外部参数更新已处理。
- [x] D2 可见集合限制批量操作，重命名空元数据保护，按设备 ID 区分同名设备，排序、搜索、筛选和预览迁移。CBZ 支持翻页、方向键和页码。
- [x] D3 地址改为列表选择，分享撤销需确认，收录目录分离浏览与停止。删除、撤销成员与清索引启用危险确认。修复网页零字节上传百分比和儿童模式文件名。
- [x] E2 新增窄屏抽屉与小时保留标签测试，扩展文件中心筛选、备份页签、设置二次确认测试。
- [x] E3 使用 `tool/audit_v2_capture.dart` 和 `skin_duo_01`，模拟工作台连续录制 336 帧，20 fps，共 16.8 秒。

**后续优先核查**　B3.3 设备列表键盘与实时刷新，C1.3 抽屉实时更新，C2.2 重试锁和去重，C3.2 远程权限分支，C4.2 存储表单，C5.3 局部加载失败，C6.2 恢复过程返回键，C7.2 目录与密钥表单。D1 还需核查 Windows 顶栏和分组侧栏，D2 文件动作分组和完整文件操作回归，D3 运维页空态与部分耗时反馈。E2 未逐项补完，E3/E5 仍需重新清点所有可达弹窗和失败态、补图与逐项验收表。

## 0. 关键护栏与现有测试契约（改前必读）

1. **禁止破坏既有成果**：当前工作树包含大量未提交的 Rust / Android / Flutter 改动，**严禁**执行 `git reset / clean / checkout` 或覆盖 `dist/EveryoneNAS-Light/`、`dist/EveryoneNAS-Redesign/`。新截图必须输出至新目录 `dist/EveryoneNAS-Audit-V2/`。
2. **本地 Flutter / Rust 环境命令**：
   ```powershell
   $env:FLUTTER_SUPPRESS_ANALYTICS='true'
   $env:PUB_CACHE='E:\AI\tools\en-test-3.50.3\pub'
   $env:Path='E:\AI\tools\en-test-3.50.3\flutter\bin;'+$env:Path
   if (Test-Path -LiteralPath 'target\debug') { $env:Path=(Resolve-Path -LiteralPath 'target\debug').Path+';'+$env:Path }
   $tools='E:\AI\tools\en-test-3.50.3\nas-tools'
   $env:EN_TEST_RCLONE="$tools\rclone\rclone.exe"
   $env:EVERYONENAS_TEST_RCLONE=$env:EN_TEST_RCLONE
   $env:MEDIA_DIR="$tools\video"
   $env:Path="$env:MEDIA_DIR;"+$env:Path
   Set-Location -LiteralPath flutter_app
   flutter analyze --no-pub
   flutter test --no-pub -r compact
   ```
3. **绝对不可破坏的测试契约**：
   - `test/redesign_verification_test.dart`：要求 `AppIconGlyph.values.length == 24` 且 `assets/icons/<assetName>.svg` 一一存在；要求三档 WOFF2 解码字重 `[350, 500, 700]`；要求侧栏分类提示 `fontSize <= 12`、`FontWeight.w400`、`ExcludeFocus`，导航栏目 `15px w700` + `AppSvgIcon`，栏目左缘误差 `<= 0.5px`；总览悬停设备行同时可见 `'在线'` 与 `'发送'`；备份页有 2 个 `WorkspaceActionTrigger<String>`。
   - `test/workbench_layout_test.dart`：在 `1180/1360/1600` 校验总览 `剩余配额/我的设备`、`我的设备/全部`、`备份任务/存储池` 共水平中轴（误差 `<= 0.5px`）；设备行步距 `>= 48px`；遍历备份 7 个子页签（`['备份任务', '历史版本', '设备组同步', '备份目录', '版本归档', '修复校验', '恢复记录']`），注意在 360px 窄屏通过顶部下拉切换并查找每个子页签文案。
   - `test/control_metrics_test.dart`：在 Windows/Android 验证 `NeuInsetField` / `NeuDropdown` / `NeuButton` 同档位等高（Android 48px，Windows 28/36/44px）且居中对齐。
   - `test/desktop_viewer_test.dart`：要求保留 `'仅查看'`、`'请求控制'`、`'等待对方确认'`、`'正在重连'`、`'允许控制'`、`'只读查看'`、`'断开'`、`'对端未批准本次连接。'`、`'连接请求已过期'`、`'连接已结束'`、`ValueKey('desktop-surface')`。
   - `test/settings_sections_test.dart`：验证 6 个设置分区在 `360/1280` 宽度无溢出，验证 `'前 5 次'`/`'不播放'`/`'每次播放'`、`'更换皮肤'`、`'嫩菊'`/`'鹅黄'`/`tooltip('清空搜索')`、`'节点运行模式'`/`'双端模式'`、`'上传限速'`/`'5 MB/s'`、`'主 / 备异盘存储目录'`（2 个 `EditableText`）、`'Web 访问密码保护'`/`'管理密码'`、`'主密钥加密备份'`、`'查看调试日志'`/`'警告与错误'`/`'关闭'`。
   - `test/library_test.dart`：在 **裸 `MaterialApp(home: LibraryScreen(...))`（无 `buildLanVaultTheme`、`AppearanceScope`、`ThemeRevealHost`）** 下测试 360px 与 1280px 全部 10 个子栏目无异常；在 `section == 0` 对 `find.byType(TextField)` 输入 `'示例'` 后必须能找到 `find.text('1 项')`；保留 `sections` 导出与 `files.dart`/`jobs.dart`/`portal.dart`/`retrieval.dart`/`qr_widget.dart` 全部公开 API。

---

## 1. 阶段 A · 渲染底座、皮肤、图标与公共语义控件（Step 2）

- [x] **A1 · `lib/bridge/lanvault_bridge.dart`** `[P0 · Dim 11]`：`SnapshotSummaryModel.retentionLabel` 补齐 `'hourly' => '每小时'`，彻底消灭历史版本页及详情卡上的裸英文 `hourly`。
- [x] **A2 · `lib/theme/nav_icons.dart`** `[P3 · Dim 07]`：修正 `AppIconGlyph.backup` 过时注释（`内置循环箭头` -> `云端上传箭头`）。
- [x] **A3 · `lib/theme/skins.dart`** `[P0 · Dim 07]`：
  - 将 `defaultLightPalette` / `defaultDarkPalette` 中残留的旧冰蓝阴影与冷蓝灰禁用色（`0xFF1E293B`/`0x0D1E3A8A`/`0x554C8BF5`）统一替换为中性暖黑白石系色值。
  - 修复 `skin_terracotta` 浅/深色下 `healthyAlt`、`warning`、`textSecondary`、`slateMuted`、`hairlineBorder` 的对比度不达 WCAG AA（≥4.5:1 / ≥1.6:1）问题。
- [x] **A4 · `lib/theme/neu_theme.dart`** `[P0 · Dim 01/02/03/06/07/09/10/12]`：
  - **`showInspector` 窄屏防溢出**：宽度在 `< breakpointWide` 时自动铺满视口、宽屏按 `math.min(width, viewportWidth)` 钳制，窄屏内边距收至 16px，动效接入 `NeuMotion.resolveState` 并补齐四段式注释。
  - **`NeuSwitch` 暗色与全皮肤对比度 + 焦点防挤压**：暗色默认皮肤开启态采用高对比浅石轨道 + `pickContrastInk` 动态滑块（解决暗色灰上加灰、赤陶暗色、13 款 `lightGradientToWhite` 白底白球 1:1 不可见问题）；焦点环改用外扩 `BoxShadow` 不再挤压滑块。
  - **`NeuStatusBadge`**：`Text` 加 `Flexible + maxLines: 1 + ellipsis` 防窄屏溢出，伪 `w600` 改为真实 `w500`。
  - **`NeuButton` / `NeuIconBadge` / `NeuEmptyState`**：新增 `AppIconGlyph? glyph` 支持以统一线性 SVG 图标；`NeuButton` 增加 `autofocus`、修复 `flushEnd` 焦点框不可见、为 `霜白` 等极浅主按钮自动补 1px 描边。
  - **`confirmDestructive`**：设 `showCloseButton: false` 且给「取消」按钮加 `autofocus: true`，兑现默认焦点防误触承诺；修正过时 `220ms` 注释。
  - **`NeuSegmentedControl` / `NeuProgressBar` / `NeuPageHeader`**：去除固定高/宽在大字号缩放下截断，分段焦点改外扩阴影不跳宽，`NeuPageHeader` 标题恢复真实 `w700` 且窄屏多动作自动折行。
  - **`NeuAnimatedExpand` / `NeuSkeletonCard` / `_TransferLight` / `BrandLogoFull`**：折叠态加 `ExcludeFocus` + `ExcludeSemantics`；减动效停止骨架定时器并加语义；暗色流光改半透白；`BrandLogoFull` 伪 `w600` 改为 `w700`。
- [x] **A5 · `lib/theme/neu_toast.dart`** `[P1 · Dim 01/09/10/12]`：移动端底部避开软键盘（`MediaQuery.viewInsetsOf(context).bottom`）；增加手型光标、关闭 `×` 线索、悬停暂停计时、错误提示延长至 4.2s。
- [x] **A6 · `lib/widgets/workspace_controls.dart`** `[P0 · Dim 05/07/09/12]`：
  - `WorkspaceObjectRow`：改用 `hasPrimaryFocus` 避免子按钮聚焦点亮整行；`hoverActions` 使用占位显隐（`AnimatedOpacity + IgnorePointer + ExcludeFocus`）消除悬停挤压标题/状态跳动；右箭头补齐 `strokeWidth: 1.75`。
  - `WorkspaceLinkAction` / `WorkspaceActionTrigger` / `WorkspaceFilterChip` / `WorkspaceStatusBanner` 关闭键：移动端最小触达高度统一提升至 `48px`；`WorkspaceFilterChip` 保持恒定 `w500` 防切换抖动，新增悬停反馈与 `removable` `×` 线索；`WorkspaceStatusBanner` 增加 `liveRegion: true` 且窄屏（`<520px`）将右侧操作按钮自然换行不挤压正文。
- [x] **A7 · `lib/widgets/nav_rail_item.dart`** `[P1 · Dim 06/07]`：`LightSurface(radius: 8)` 对齐圆角；焦点环改外扩微阴影消除 0.5px 抖动；选中底改用 `neu.surface` 兼容彩色皮肤；补四段式光学居中注释。
- [x] **A8 · `lib/widgets/windows_title_bar.dart`** `[P1 · Dim 06/07]`：修复关闭键悬停/按压位移反了的问题；修复关闭键深浅色对比度（统一高对比深红底配纯白图标）；日夜切换键使用手型光标；新增显式 `showRailSeam` 参数；清理过时 `device pill` 注释并补四段式 42×32 例外注释。

---

## 2. 阶段 B · 主壳、导航、全局搜索、片头与总览页

### B1 · `lib/main.dart`
- [x] **B1.1 替换系统分享裸 `SimpleDialog`** `[P0 · Dim 01/07]`（原 `:315-330`）：改用 `showNeuDialog` + `NeuDialog` + `WorkspaceObjectRow`（显示在线/离线 `NeuStatusBadge`、文件路径摘要与「取消」按钮）。
- [x] **B1.2 修复来访配对批准弹窗安全性与加载反馈** `[P0 · Dim 10/11]`（原 `:645-801`）：
  - `NeuDialog` 设 `showCloseButton: false`（配合 `barrierDismissible: false` 防止点击 `X` 静默丢弃请求并永久加入 `_handledPairRequestIds`）。
  - 区分 `_submittingDecision`（`'accept'` vs `'reject'`），让旋转指示器落在真正点击的按钮上（不再点「拒绝」却让「同意配对」转圈）。
  - 将 32 位十六进制指纹单独以等宽可复制 `SelectableText` 区块高亮展示，便于核验。
- [x] **B1.3 窄屏/移动端开放全局搜索入口并修复顶栏/底栏可达性** `[P1 · Dim 07/09/10/12]`（原 `:858-1109`）：
  - `CallbackShortcuts(Ctrl+K)` 全宽度可用（不再仅限 `isWide`）；`_MobileTopBar` 新增 48px 圆形搜索按钮（`AppSvgIcon(AppIconGlyph.search)`）。
  - `_MobileTopBar` 标题包 `Expanded + maxLines: 1 + ellipsis` 防大字溢出；日夜切换按钮改用 `Builder(builder: (btnCtx) => ...)` 让 `ThemeRevealHost` 从按钮中心展开；移除 Windows 下的多余空 `SizedBox`。
  - `_MobileNavBar` 每个底栏项补 `Focus` + `Enter/Space` 键盘触发 + `SystemMouseCursors.click`，并保持标签恒定 `FontWeight.w500`（靠前景色与胶囊底区分选中态，不产生字宽跳动）。
- [x] **B1.4 优化 `_openLibrary`、`_applySystemChrome` 与片头语义屏蔽** `[P2 · Dim 09/10/12]`（原 `:197, 219-222, 264-268, 356-366`）：
  - `_openLibrary` 改用 `NeuSlidePageRoute` 且外层 `Material(color: NeuTheme.of(ctx).canvas)` 保持过渡与材质连续。
  - 缓存上次应用的 `dark` / `surface`，避免每次 `build` 重复调用平台通道 `_applySystemChrome`。
  - 片头显示期间同时加 `ExcludeSemantics(excluding: _showIntro)`。
  - 修正 `_ShellTab` 过时注释（原写“5 个顶级目的地 / 顶栏全局胶囊”）。

### B2 · `lib/widgets/workspace_navigation.dart`
- [x] **B2.1 侧栏分类提示对比度 + 四段式注释** `[P1 · Dim 06/07]`（原 `:647-681`）：浅色下 `textSecondary` 不再额外乘 `0.80` 透明度（保证在 `chromeSurface` 上 ≥4.5:1），补全四段式错列对齐注释（准确标出 `x=24` / `x=25` / `x=52` 及验证单测）。
- [x] **B2.2 侧栏返回键 & 服务状态脚标可达性与真实性** `[P1 · Dim 04/09/11]`（原 `:796-955`）：
  - `_RailBackButton` 与 `_RailServiceFooter` 补齐 `Focus` + 焦点框 + `Enter/Space` 键盘操作；`_RailBackButton` 左内距对齐 `NavRailItem`（`x=25`）。
  - `_RailServiceFooter` 感知本机 `RoleMode`：当 `RoleMode.clientOnly` 且服务未启动时显示中性「仅客户端模式」而非告警「本机服务未启动」。
- [x] **B2.3 全局搜索触发器与命令面板键盘闭环** `[P1 · Dim 02/03/07/09/10]`（原 `:207-643`）：
  - `_SearchButton` 改 `ConstrainedBox(minHeight: 32, maxWidth: 312)` 避免 1.25x 大字裁切或在 218px 侧栏溢出，并补四段式高度例外注释。
  - `_WorkspaceSearch` 移除死字段 `_inputFocus`；支持 `KeyRepeatEvent` 长按方向键连续滚动；挂载 `ScrollController` 自动滚动高亮项入视口；同步更新 `_query` 消除 1 帧滞后；`_SearchResultTile` 保持恒定 `w500` 不因悬停跳宽；高亮行显示 `Enter` 键帽提示；为文件中心各栏目按语义映射对应图标。

### B3 · `lib/features/dashboard/dashboard_screen.dart`
- [x] **B3.1 替换文件中心快捷条的裸 Material `TextButton.icon` 并修复移动端误跳转** `[P0 · Dim 01/07/08]`（原 `:533-565`）：
  - 改为 `NeuButton(size: ControlSize.small, tone: NeuButtonTone.neutral)`（配合线性 `AppSvgIcon` / 统一图标风格）。
  - 修复窄屏 `'更多应用'` 硬编码跳 `onOpenLibrary!(5)`（同步与下载）的缺陷：窄屏展示清晰的应用入口选择器弹窗（列出全部 10 个文件中心模块）或直达总览入口。
- [x] **B3.2 修复主摘要卡同步百分比缩水 & 警告分支路由错配 & 大字缩放** `[P0 · Dim 03/08/11]`（原 `:819-1108`）：
  - `_Summary` 数值正则支持带 `%` 无空格（如 `72%`），避免同步中 KPI 从 48px 骤缩至 28px；去掉写死的 `SizedBox(height: 56/62)` 限制允许大字缩放。
  - 修复 `damaged && stopped` 并存时的标题/副标题/动作错配；`damaged` 路由改走 `onOpenIntegrityCheck`；`stopped` 路由通过专用回调直达 `SettingsSection.serviceDiag`（而非上次停留的设置页）；配额问号提示改用可聚焦点击的 `IconButton` / 语义提示，支持触屏与键盘查看；进度条颜色尊重自定义皮肤 `neu.accent`；修正注释 `50px -> 48px` 并补全大数字 bearing 偏移四段式注释。
- [ ] **B3.3 修复 `_PeerRow` 悬停跳动、死 Tab 停靠、窄窗刷新缺失与数据真实性** `[P1 · Dim 05/08/09/10/11/12]`（原 `:231-234, 249-280, 408-452, 510-532, 1116-1278`）：
  - `_PeerRow` 移除制造幽灵 Tab 停靠的外层无用 `Focus`；桌面端悬停「发送」按钮采用不挤压在线状态的稳定槽位（悬停仅显隐不跳动），移动端 `PopupMenuButton` 触达区扩至 48px；跳转远程桌面改用 `NeuSlidePageRoute`。
  - 桌面页头刷新按钮改为清晰描边图标按钮并展示 `_loading` 旋转态；窄窗也保留可达的刷新按钮；主按钮使用 `glyph: AppIconGlyph.plus`。
  - 修复「配置备份」新手清单因配对设备产生 `recentActivities` 而消失的逻辑（仅依据 `_rules.isEmpty` 判断）；「最近活动」超过 5 条时显示 `显示前 5 项` 截断提示；在线数直接取实时 `peers` 列表计数不再用 `math.max` 保留过期数值；补齐右列 `topInset` 对齐四段式注释。

### B4 · `lib/features/intro/intro_film.dart`
- [x] **B4.1 修复减动效空等 3 秒、跳过键透明可点与短宽视口重叠** `[P1 · Dim 05/09/10]`（原 `:44-115, 167-170`）：
  - 减动效开启时短暂淡出（≤350ms）即调用 `onFinished`，不再冻结 3 秒；跳过按钮支持 `Enter`/`Space`/`Esc`，在 `opacity <= 0.01` 时包 `IgnorePointer + ExcludeFocus + ExcludeSemantics`，移动端触达高度 ≥48px。
  - 短宽窗口（如 `1280×400`）动态收敛标志与标题垂直间距防重叠。

---

## 3. 阶段 C · 互联、远程桌面、存储、备份、历史版本与设置子页及全部弹窗

### C1 · `lib/features/pairing/pairing_screen.dart`（含全部 4 子页、1 抽屉、7 弹窗）
- [x] **C1.1 消除多主按钮竞争 & 修正设备组页头摘要** `[P0 · Dim 01/05/08]`（原 `:827-863, 1009-1015, 1096-1102, 1554-1562`）：
  - `section == 2`（设备组）：页头副标题显示真实设备组数量（`N 个设备组`），且页头主动作切换为「新建设备组」（取消下方子区重复的实心主按钮，统一用 `WorkspaceSectionHeader` 显示 `设备组管理 N`，刷新与按钮同档位对齐）。
  - `section == 3`（远程桌面）：页头保留唯一实心主按钮「共享本机桌面」（Windows），各行内「申请连接」改为描边次按钮（非 Windows 宿主机上行内按钮保持清晰可达）；`section == 1`（添加设备）空态时页头「扫描局域网」升为主按钮，行内「配对」用明确描边按钮。
- [x] **C1.2 全面改造 `_PairNewDeviceDialog`（手动连接 / 让其他设备连接本机 / 改地址）** `[P1 · Dim 01/04/10/11]`（原 `:1576-1975`）：
  - 将全部 3 处裸 `TextButton.icon` 改为 `NeuButton(size: ControlSize.small)`。
  - `localOnly` 模式：加载中显示「正在读取本机信息…」而非假「服务未启动」，失败时提供错误横幅 + 重试；为 `LocalQr`、配对链接、32 位本机指纹之间补足 `12–16px` 纵向间距并添加显式「本机设备指纹（32 位十六进制）」标签。
  - 表单校验错误改用 `NeuInsetField.errorText` 就地红字报错（不再仅靠 Toast）；指纹字段标注 32 位要求。
- [ ] **C1.3 实时同步 `_inspectPeer` 抽屉、去英文 `Rev`、补加载/错误态与控制器安全释放** `[P1 · Dim 05/08/09/10/11/12]`（原 `:258-592, 657-795, 1108-1324, 1495-1573`）：
  - `_inspectPeer` 监听 `widget.bridge.pairedPeersNotifier`，在线/离线状态与远控可用态实时更新；为两个「复制」按钮补独立 `semanticLabel`；解绑按钮与常规区以清晰分隔与留白隔离（不再比主按钮大 3 倍抢焦点）。
  - 设备组卡片：`Rev X` 译为 `版本 ${group.revision}`；去除冗余双层 `Semantics`；`新建/重命名/删除/加成员` 弹窗改为弹窗内异步提交 + 加载态 + 失败留窗不丢输入，延迟释放 `TextEditingController` 防退场动画异常。
  - 为已配对列表与设备组列表补齐加载失败 `WorkspaceStatusBanner` + 重试（不再静默当空态），设备组加载改用 `NeuSkeletonCard`。
  - 发现列表行改用 `WorkspaceObjectRow`（可键盘聚焦、指纹加 `Tooltip`、按钮含设备名语义）；移动端「远程桌面」入口与筛选芯片分排展示；统一 `AppSvgIcon` 并补全区块设计注释。

### C2 · `lib/features/clipboard/clipboard_screen.dart`（含会话栏、消息流、发送区与移动收件人弹窗）
- [x] **C2.1 修复键盘不可达、CJK 输入法回车误发与 `InkWell` 遮挡** `[P0 · Dim 09]`（原 `:439-464, 821-836, 1064-1118, 1244-1281`）：
  - 输入框 `Focus.onKeyEvent` 检查 `!_inputController.value.composing.isValid || _inputController.value.composing.isCollapsed`，防止中文输入法按回车上屏候选词时误发半截文字！
  - 桌面端文本气泡复制按钮在聚焦（`Focus`）或悬停时均可显现与触发，并补 `Semantics(button: true, label: '复制消息')` 及足够对比度（去掉 `0.78` 降透明）。
  - 侧栏设备行、`_HoverCopyBubble` 与 `_RoundActionButton` 补 `Material` 层或显式悬停/焦点描边，确保键盘焦点框与悬停反馈真实可见，`_RoundActionButton` 补 `Semantics`。
- [ ] **C2.2 修复移动收件人弹窗、占位符换行、消息去重与发送态** `[P1 · Dim 03/05/07/08/10/11/12]`（原 `:151-156, 240-342, 524, 593, 613-658, 782, 805-861, 925, 950-1003`）：
  - 移动收件人弹窗移除重复的 `presenceLabel` 副标题文本（只留 OS + IP，状态槽显示 `presenceLabel`），增加「取消」按钮，且不再受 `onOpenDeviceManager != null` 限制。
  - 活跃设备顶栏显示完整 `activePeer.presenceLabel`；移动端输入框提示语缩短为 `输入文字或链接…` 避免单行占位符在 390px 下折成丑陋两行；仅桌面端（非 Android/iOS）显示 `Enter 发送 · Shift+Enter 换行`。
  - 发送按钮监听 `_inputController` 文本非空才高亮主态；消息气泡 `maxWidth` 改为响应式 `math.min(420, viewportWidth * 0.76)`；失败重试按钮改 `ControlSize.small` 且加单条 `_retryingIds` 锁防连点；列表加载失败显示错误横幅 + 重试；去重已发送的 outbox 记录；替换 `w600` 与混用图标。

### C3 · `lib/features/desktop/`（`desktop_host.dart`、`desktop_viewer.dart`、`session_panel.dart`）
- [x] **C3.1 修复 2 条 baseline lint + 修正错误引导文案与状态色** `[P0 · Dim 11]`：
  - 修复 `flutter analyze` 报出的 `desktop_viewer.dart:93` 与 `:226` 缺少花括号 lint！
  - 修正 `desktop_viewer.dart:120, 419` 过时文案：`Windows 设备页` -> `Windows「远程桌面」页`；修正 `desktop_host.dart:169, 193` 文案：`返回设备` -> `返回远程桌面`、`设备菜单` -> `远程桌面页`；明确提醒切勿最小化窗口；点击「停止等待」改为传 `'已停止等待连接'`（而非 `'已停止共享'`）。
  - 修复 `desktop_viewer.dart:498-506` 只读模式下「正在重连」显示绿色 `healthy` 的严重 bug（改为 `NeuStatusTone.warning`）！
- [ ] **C3.2 完善 `DesktopHost` / `DesktopViewer` / `SessionPanel` 交互、安全与可读性** `[P1 · Dim 01/02/07/09/10/11/12]`：
  - `DesktopHost`：补 `SafeArea`、`PopScope`、`WindowChrome.isSupported` 判断与安全类型读取；等待态传 `waiting: true`；来访请求态徽章改 `warning`；「允许查看和控制」与「拒绝」视觉分离并提示键鼠权限风险；请求响应中展示按钮 `loading`；先检查 `serverRunningNotifier`。
  - `DesktopViewer`：请求控制但对方仅批只读时弹明确提示 Toast；`_Phase.closed` 增加「重新申请」次按钮；画面区加 `Semantics` 与键鼠捕获焦点边框；移动端提示语区分触控与键鼠；顶栏按钮与 `DesktopHost` 尺寸一致。
  - `SessionPanel`：新增 `noticeTone` 参数，错误提示用 `dangerSoft`/`warning` 而非良性 `accentSoft`；事实行值支持长按/点击复制与 `SelectableText`；进度条补 `Semantics`、插画补 `ExcludeSemantics`；去掉 `w600`。

### C4 · `lib/features/vault/vault_screen.dart`（含列表、2 抽屉、新建弹窗）
- [x] **C4.1 消灭移动端双百分比 (`35%`/`35%`)、混用图标与多主按钮** `[P0 · Dim 01/03/05/07]`（原 `:411-531, 886, 921-940`）：
  - 移动端 `_VaultPoolCard` 给 `NeuProgressBar` 显式加 `showPercentage: false`（与详情抽屉对齐），并将图标由 `Icons.layers_rounded` 统一为 `AppSvgIcon(AppIconGlyph.storage)` + 离线告警着重色；宽屏进度条也补齐 `>= 0.75` 告警色。
  - 消除 3 处双实心主按钮竞争：停服/空态/错误态时，页头「新建存储池」降为描边或禁用，突出真正首要恢复/创建动作；统一宽/窄屏「完整性校验」按钮文案；移除第 502–504 行双层 `SizedBox` 36px 间距；局部刷新错误改用 `WorkspaceStatusBanner`。
- [ ] **C4.2 修复新建存储池弹窗与存储池/校验抽屉** `[P1 · Dim 01/04/07/08/09/10]`（原 `:107-350, 382-444, 631-767`）：
  - `_openCreateVaultDialog`：在 `NeuSegmentedControl<PoolMode>` 上方添加显式字段标签 `存储模式`；容量配额前缀图标改语义匹配图标；补 `showCloseButton: !submitting`、浏览按钮提交中禁用与 `try/catch` 及清除错误。
  - `_showDetails` 抽屉：将浮空无标签的 `vault.vaultId` 改为带显式标签 `存储池 ID` 的结构化行并紧邻「复制 ID」小按钮（消灭底部孤立巨型按钮）；挂载卷目录行明确操作提示；错误走 `formatUserError`。
  - 完整性校验抽屉：配合 `SnapshotsScreen` 真正生效的 `embedded: true`，彻底移除写死的 `MediaQuery(size: Size(440, ...))`、嵌套卡片与重复标题！
  - 宽屏存储池行补 `Semantics(button: true)` 与键盘焦点反馈；替换 `w600` 与混用图标。

### C5 · `lib/features/backup/backup_screen.dart`（含全部 7 子页签、3 抽屉、6 弹窗）
- [ ] **C5.1 修正顶部分段条顺序、对齐与错误高亮（subTab 3/5/6）** `[P0 · Dim 05/06/08]`（原 `:1035-1095, 1123-1125`）：
  - 将宽屏顶部分段条纳入 `NeuPageContainer` 并置于统一 `NeuPageHeader`（真实 `w700`）下方（与 `PairingScreen` 页面层级完全一致！）。
  - 仅在对应双视图（`0/2` 备份任务与设备组同步、`1/4` 备份快照与文件版本）显示分段条，在 `3/5/6` 独立子视图隐藏误导性分段条（不再错误高亮「备份任务」或「备份快照」）。
  - 紧凑屏 `NeuDropdown<int>` 补清晰语义标签与 `AppSvgIcon`。
- [ ] **C5.2 消除抽屉内嵌双卡片/双标题、双主按钮与规则详情抽屉缺陷** `[P0 · Dim 01/05/07/08/10]`（原 `:677-823, 1079-1093, 1138-1143, 1229-1434, 1523-1624, 1803-1954`）：
  - 「备份位置」抽屉传入 `inDrawer: true`：取消多余嵌套 `NeuCard` 和重复「备份存储位置」标题；表单浏览按钮改为与输入框同行的紧凑布局，主目录为空时禁用「保存目录」。
  - `_inspectRule` 规则详情抽屉：解析并显示真实目标存储池名称（而非裸 `1`/`default`）；将 `立即增量扫描` 与 `删除备份任务` 明确拉开层次（扫描保留主动作，删除改隔离在底部危险区且不再与主按钮紧贴成两根等宽实心彩条）；修复 `setInspectorState` 仅在 `await` 后调用导致加载指示器不显示的 bug！
  - 消除所有双/多主按钮竞争：空态与全局暂停态不与页头「新建备份任务」叠放双实心黑按钮；设备组同步中每行「立即同步」改描边次按钮、「删除」改 `danger` 语义。
- [ ] **C5.3 完善组规则弹窗、镜像目录弹窗、容错加载与术语中文统一** `[P1 · Dim 01/04/09/10/11]`（原 `:175-183, 240-441, 994, 1758-1768, 1957-2382, 2535-2676`）：
  - `_GroupRuleEditorDialog`：在 `NeuSegmentedControl`（差异备份/镜像同步）上方补显式 `同步模式` 标签；替换裸术语 `可表示 mtime` -> `兼容修改时间`；表单校验用就地 `errorText`；提交中禁用控件。
  - `_openRegisterMirrorRootDialog`：替换旧品牌 `LanVaultMirror` -> `EveryoneNAS`；延迟释放控制器防退场报错；移除镜像根后无论如何关闭弹窗均刷新父状态；浏览按钮加 `try/catch`。
  - `_loadData` 拆分局部失败容错，避免次要接口异常拖垮本机备份任务列表；移动端 `PopupMenu` 当前计划项加勾选图标；未知 `sync.status` 中文兜底。

### C6 · `lib/features/snapshots/snapshots_screen.dart`（含 4 子视图、3 弹窗）
- [ ] **C6.1 真正实现 `embedded` 抽屉模式 + 彻底中文化剩余英文值** `[P0 · Dim 01/07/08/11]`（原 `:43-44, 61, 477-484, 511-583, 776, 1250, 1497`）：
  - 让 `widget.embedded` 在 `scrub`、`restoreHistory` 等嵌入抽屉模式时生效：去掉外层重复大标题、多余页边距与多余外层 `NeuCard` 嵌套！
  - 中文化所有裸英文：`_tierTone` 补齐 `'hourly'` / `'manual'`；`v.archiveReason` 映射中文（`overwrite/delete/manual/sync` 等）；`scrub.status` 映射中文（`healthy/ok/completed/warning/failed`）；`Rev X` -> `版本 X`；`_BindingOptionItem.label` 解析真实设备名称而非原始 UUID。
  - 标题使用统一 `NeuPageHeader`（真实 `w700`）且与 `BackupScreen` 分段名称对齐。
- [ ] **C6.2 消除浮空无标签 ID、N 个主按钮、嵌套滚动陷阱与恢复安全缺口** `[P0 · Dim 01/05/08/09/10/11]`（原 `:273-475, 710-773, 911-1144, 1219-1328, 1331-1554`）：
  - 窄屏快照行与桌面详情卡均给 `snapshotId` 加上显式标签 `快照 ID` 且弹窗内支持复制；恢复记录行明确区分「快照恢复 / 单文件恢复」并展示文件数与目标路径（不再把原始 ID 当标题）。
  - 窄屏时间线行与 `_CatalogVersionHistoryDialog` 每行恢复按钮改为描边次按钮（消除 N 个实心主按钮）。
  - `_CatalogVersionHistoryDialog`：单文件恢复前增加明确覆盖确认（`confirmDestructive(danger: false)`）、补 `showCloseButton: _restoringVersionId == null`、加载态改 `NeuSkeletonCard` 并补错误重试态、文件选择器加 `try/catch`。
  - 移除 `SingleChildScrollView` 内嵌固定高度 `ListView.separated` 造成的双层滚动冲突与大字截断（改用直接列表或 `shrinkWrap: true, physics: NeverScrollableScrollPhysics()`）；3 个 `_ScrubMetricTile` 窄屏自动折行；文件归档路径补 `Tooltip` 与加载失败态。

### C7 · `lib/features/settings/settings_screen.dart`（含全部 6 分区、9 弹窗）
- [ ] **C7.1 高风险命令确认、控件降噪与实时状态真实性** `[P0 · Dim 01/10/11]`（原 `:193-309, 331-389, 746-760, 912-1029, 1388-1556`）：
  - **`重启后台服务`**：从弱文本链接升级为清晰描边 `NeuButton`（带提交 `loading` 态），点击前弹出确认说明“将暂时中断活动连接”；同时在 `IPv6 待重启生效` 黄色横幅中提供直达「立即重启」动作按钮；修复 `_savingStack` 漏 `setState`。
  - **`清空日志`**：点击前增加 `confirmDestructive` 二次确认（兑现文件头注释承诺！）；调试日志弹窗新增关键词搜索框、保留完整日期+时间、关闭按钮改中性次按钮（不让「关闭」抢占主按钮视觉）。
  - **`节点运行模式` 切换为仅客户端**：若本机服务运行中，先弹出确认告知将停止本机服务。
  - **Android 4 项权限行**：保存并真实展示 `getAndroidPermissionStates()` 返回的「已授权 / 未授权」状态徽章，不再一律硬编码「去授权」。
  - **首屏加载态**：增加 `_initialLoading` 标记，避免加载完成前闪现错误的默认开关状态。
  - **`一键链路自检`**：改用描边「运行自检」按钮，完成后用 `NeuDialog` 结构化展示各项自检结果（服务、端口、存储与网络），不再仅闪一条 Toast。
- [ ] **C7.2 修复目录异盘校验、密码/密钥安全、50/50 截断与布局细节** `[P1 · Dim 04/05/06/07/09/10/11/12]`（原 `:83-188, 391-744, 781-910, 1037-1171, 1558-2073`）：
  - `_openFailoverDirsDialog`：补齐与 `backup_screen.dart` 一致的主/备异盘同卷校验、提交 `loading` 态与 `showCloseButton: !submitting`。
  - `_toggleWebPassword(true)` 与 `_openKeyBackupDialog`：补就地 `errorText`、密码明暗切换眼睛图标、确认口令字段（防输错导致主密钥备份永久无法解开）、`showCloseButton: !submitting`。
  - `_SettingsValueRow`：取消 50/50 `FlexFit.tight` 平分（右侧值按内容自适应且上限 45%），不再因 2 字按钮截断左侧标题/目录路径；增加键盘焦点环与 `Semantics`；`本机局域网地址` 支持点击复制；修复 `_buildAboutGroup` 16px 左缩进错位；加载失败横幅改用 `WorkspaceStatusBanner`；移动端分区头改用 `AppSvgIcon(entry.glyph)`。
  - 限速弹窗预设档位改用 `WorkspaceFilterChip` 并高亮当前选中值；Wi-Fi 弹窗补「取消」按钮并替换裸 `TextButton.icon`；皮肤市场「恢复默认皮肤」在已是默认皮肤时禁用、点击色卡与日夜切换改用按钮自身 `Builder` `context` 修正圆形揭示起点；修复 `w600` 与各开关连点锁。

---

## 4. 阶段 D · `lib/features/library/` 全 12 文件完整纳入设计体系（原漏审盲区）

> 注：保持 `test/library_test.dart` 全部契约——支持裸 `MaterialApp` 无 `AppearanceScope` 渲染、`section == 0` 保留内部 `TextField`、匹配项显示精确 `'${list.length} 项'`、保留公开符号。

- [ ] **D1 · `library_screen.dart` 壳层、侧栏、对象行、弹窗基础器全面迁入 `NeuTheme` / `WorkspaceControls`** `[P0 · Dim 01-12]`：
  - `choose()` 改用 `showNeuDialog` + `NeuDialog` + `WorkspaceObjectRow`（支持取消按钮与语义高亮）。
  - `form()` 改用 `showNeuDialog` + `NeuDialog` + `NeuInsetField` + `NeuButton`；当 `fields.isEmpty`（纯只读信息如文件信息/本机诊断/磁盘健康）时仅展示单「关闭」按钮 + `SelectableText` 可复制正文（消灭只读框出现“取消+确定”与不可复制问题！）。
  - `confirm()` 改用 `confirmDestructive`（支持 `danger` 参数，对永久删除/清除索引/移除成员/停止收录启用危险语义与防误触默认取消焦点）。
  - 桌面宽屏采用 `NeuTokens.railWidth`（218px）+ `neu.chromeSurface` + 分组 `NavRailItem`（`文件与媒体` / `协作与同步` / `运维与审计`）；修复 `620–899px` 同时出现 AppBar 下拉与 `ChoiceChip` 双重导航的 bug；窄屏菜单标记当前选中项；内容区接入 `NeuPageContainer(maxWidth: 1360)` 消除超宽拉散；Windows 下合并掉 `WindowsTitleBar` 下方冗余的 Material `AppBar` 双重顶栏。
  - 统一 `message` 瞬态反馈改走 `NeuToast`（不再滚出视口看不见！），持久化错误/告警改用顶部 `WorkspaceStatusBanner`；初始加载展示 `NeuSkeletonCard`；表格/网格选中态补齐明显底色与描边，表格列补齐列间距并同步显示 `副本已核验` 与自定义媒体标题；`didUpdateWidget` 同步 `section`/`query`；原始异常走友好中文格式化；收藏星标加高对比底衬与语义；移除硬编码高饱和色块与无样式 `ChoiceChip`。
- [ ] **D2 · `actions.dart` 工具栏、搜索、排序、多选安全、预览与重命名崩溃修复** `[P0 · Dim 01/05/08/09/10/11]`：
  - **P0 崩溃修复**（`:573`）：重命名仅当 `oldMeta != null` 时才写入 `lib.meta[dst] = oldMeta`，杜绝 `lib.meta[dst] = null` 引发后续 `TypeError` 崩溃！
  - **P0 隐藏多选误删修复**（`:184-203`）：批量操作与计数严格按 `selected.intersection(visibleIds)` 作用域执行，绝不对已被筛选隐藏的文件执行移入回收站等操作！
  - **P0 排序箭头诚实性**（`:170-178`）：改用 `WorkspaceActionTrigger<String>`，按实际升降序显示箭头（`名称 ↑`、`大小 ↓`、`时间 ↓`），且处于 `最近` 筛选时注明“按最近打开排序”。
  - 搜索框迁移至 `NeuInsetField`（内置 `TextField` 保持测试兼容）；筛选芯片迁移至 `WorkspaceFilterChip`；紧凑溢出菜单改用风格统一的 `NeuTheme` 底部面板并真实传递禁用态；工具栏超多按钮（相册 10 枚）按主/次/更多工具分层收口；17 项文件操作菜单按「查看 / 整理 / 分享 / 转换 / 危险」分组展示；预览/引用/幻灯片弹窗迁移至 `NeuDialog`、自适应视口、补 CBZ 上下页与键盘方向键/页码及幻灯片暗底容错图标与暂停控制；耗时操作（预览解压、数据集核验等）补真实 `label` 加载反馈；忙态禁用行操作而非静默丢弃点击；发送目标按 `deviceId` 匹配。
- [ ] **D3 · `tools.dart` / `media.dart` / `protection.dart` / `accounts.dart` / `qr_widget.dart` / `portal.dart`** `[P0/P1 · Dim 01/07/08/09/10/11]`：
  - `tools.dart`：`showLink()` 改用 `NeuDialog` + 撤销前二次确认（`danger`）；Tab 7 收录目录行移除误导性点击即停止收录（改显式「浏览」+ 危险「停止收录」）；Tab 7 的 9 枚按钮按常用与运维分层；局域网地址改为安全下拉/列表选择避免 `firstWhere` 崩溃；存储池改用 `NeuCard` + `NeuProgressBar` + 配额非物理空间说明；Tab 4/5/8/9 补统一 `NeuEmptyState` 与 `WorkspaceStatusBanner`；WebDAV / 自检 / 演练 / 测速 / 磁盘健康补真实进度提示且结果弹窗移出 `run()` 避免弹窗背后一直转圈。
  - `media.dart`：`mapPhotos()` 迁移至响应式 `NeuDialog`，标点 Tooltip 显示照片标题+坐标，重合坐标做轻微散开或簇列表可选，网格色适配浅/深主题。
  - `protection.dart` / `accounts.dart`：永久删除回收站、移除家庭成员等不可逆操作走 `confirmDestructive(danger: true)`；复制摘要补 `NeuToast` 反馈。
  - `qr_widget.dart`：支持语义标签参数与统一圆角描边白底画框。
  - `portal.dart`：Web 端暗色样式对齐 EveryoneNAS 黑曜与白石视觉体系；修复 0 字节上传 `NaN%` 与儿童模式隐藏文件名问题。

---

## 5. 阶段 E · 测试补齐、全量真字体截图/视频/图册与文档收口（Step 4–6）

- [ ] **E1 · 运行静态分析与全量现有测试**（`flutter analyze --no-pub` 0 issues；全量测试 100% 通过）。
- [ ] **E2 · 新增/更新专项验证测试**（`test/audit_v2_verification_test.dart`）：覆盖 `showInspector` 窄屏防溢出、`NeuSwitch` 暗色/浅白皮肤对比度、`hourly` 中文映射、移动端存储不重复百分比、`BackupScreen` 分段条对齐与 subTab 5 无假高亮、`SettingsScreen` 重启/清空日志二次确认、`ClipboardScreen` IME 回车不误发、`DesktopViewer` 重连告警色与正确文案、`LibraryScreen` 重命名无空元崩溃与隐藏选择不误操作、`NeuTheme` 集成。
- [ ] **E3 · 生成新版本全量真字体截图集（`dist/EveryoneNAS-Audit-V2/`）与连续演示 MP4**（绝不覆盖 `dist/EveryoneNAS-Light/` 与 `dist/EveryoneNAS-Redesign/`）：
  - 修正旧脚本 `'skin_duo_00'` -> 有效双色皮肤 `'skin_duo_01'`，补齐全部子页/弹窗/抽屉/`LibraryScreen` 截图（含浅/深/自定义皮肤/窄屏/手机/1.25x）。
  - 亲自目视抽查 PNG，若有视觉缺陷集中修复并复渲确认。
- [x] **E4 · Windows Debug 原生编译验证**（`flutter build windows --debug --no-pub`）。
- [ ] **E5 · 结构化交付物收口**：
  - 更新 `DESIGN.md`、`docs/handoff/UI-DESIGN-COVERAGE-REPORT.md`（更新分母 `N = 72`、每项十列表、诚实未测边界）。
  - 生成离线可翻阅的改前 vs 改后 HTML 审核图册（`dist/EveryoneNAS-Audit-V2-Review.html`）。
