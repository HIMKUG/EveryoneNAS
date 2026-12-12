import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/lanvault_bridge.dart';
import '../../bridge/system_env_helper.dart';
import '../../theme/nav_icons.dart';
import '../../theme/neu_theme.dart';
import '../../theme/neu_toast.dart';
import '../../theme/appearance_controller.dart';
import '../../theme/skins.dart';
import '../../theme/theme_reveal.dart';
import '../../widgets/nav_rail_item.dart';
import '../../widgets/workspace_controls.dart';
import '../intro/intro_policy.dart';

// 设置页（6 大分类：常规与节点 / 外观与动效 / 备份与容灾 / Web 访问与安全 / 服务与诊断 / 关于）。
// 主任务：清晰分离“已保存的偏好配置”与“当前实际运行状态”（如服务运行态、IPv6 实际监听与待重启生效提示），
// 高风险动作（关闭 Web 密码、主密钥导出、清空日志）使用明确确认与风险说明，避免与普通开关混淆。
// 响应式布局：宽屏由工作台主侧栏切换分类，右侧限宽 840px 便于横向扫描；窄屏单列纵向分区展示。
enum SettingsSection {
  general('常规与节点', Icons.tune_rounded, AppIconGlyph.general,
      '设置本机承担的角色和服务启动方式。'),
  appearance('外观与动效', Icons.palette_outlined, AppIconGlyph.appearance,
      '调整这台设备的颜色、动画和开场方式。'),
  backup('备份与容灾', Icons.cloud_sync_outlined, AppIconGlyph.backupPolicy,
      '管理上传带宽和磁盘空间不足时的备用目录。'),
  webSecurity('Web 访问与安全', Icons.shield_outlined, AppIconGlyph.webSecurity,
      '管理本地访问、备份完整性和主密钥。'),
  serviceDiag('服务与诊断', Icons.dns_outlined, AppIconGlyph.serviceDiag,
      '检查连接状态、调整网络监听或查看日志。'),
  about('关于', Icons.info_outline_rounded, AppIconGlyph.about, '应用版本与设备支持信息。');

  const SettingsSection(this.label, this.icon, this.glyph, this.description);
  final String label;
  final IconData icon;
  final AppIconGlyph glyph;
  final String description;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.bridge,
    this.initialSection,
    this.onSectionChanged,
    this.introPolicy,
  });

  final LanVaultBridge bridge;
  // When the app sidebar owns navigation, do not repeat a rail in this pane.
  final SettingsSection? initialSection;
  final ValueChanged<SettingsSection>? onSectionChanged;
  final IntroPolicy? introPolicy;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  TextEditingController? _ownedSearchController;

  TextEditingController get _searchController =>
      _ownedSearchController ??= TextEditingController();

  @override
  void dispose() {
    _ownedSearchController?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _applyAppearance(
    BuildContext triggerContext,
    VoidCallback change,
  ) async {
    await ThemeRevealHost.of(triggerContext).reveal(triggerContext, change);
  }

  void _showSkinMarket() {
    showNeuDialog<void>(
      context: context,
      builder: (dialogContext) => _SkinMarketDialog(
        searchController: _searchController,
        onApplyAppearance: _applyAppearance,
      ),
    );
  }

  Widget _buildAppearanceGroup(BuildContext context) {
    final appearance = AppearanceScope.maybeOf(context);
    final theme = appearance?.themeMode ?? ThemeModePreference.system;
    final skin = appearance?.activeSkin ?? defaultSkin;
    final intro = widget.introPolicy ?? IntroPolicy.instance;
    return _SettingsRows(
      children: [
        _PreferenceRow(
          title: '日夜模式',
          description: '调整应用、标题栏和系统栏的明暗。',
          control: NeuSegmentedControl<ThemeModePreference>(
            semanticLabel: '日夜模式',
            value: theme,
            segments: const [
              NeuSegment(value: ThemeModePreference.system, label: '跟随系统'),
              NeuSegment(value: ThemeModePreference.light, label: '日间'),
              NeuSegment(value: ThemeModePreference.dark, label: '夜间'),
            ],
            onChanged: (mode) => _applyAppearance(
              context,
              () => appearance?.setThemeMode(mode),
            ),
          ),
        ),
        _PreferenceRow(
          title: '当前皮肤',
          description: skin.name,
          control: Row(children: [
            for (final color in skin.swatches) ...[
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border:
                      Border.all(color: NeuTheme.of(context).hairlineBorder),
                ),
              ),
              const SizedBox(width: 5),
            ],
            const Spacer(),
            NeuButton(
                label: '更换皮肤',
                icon: Icons.palette_outlined,
                onPressed: _showSkinMarket),
          ]),
        ),
        _PreferenceRow(
          title: '滑动与交互动画速度',
          description: '系统启用减弱动画时会自动简化动效。',
          control: NeuSegmentedControl<MotionSpeed>(
            semanticLabel: '动画速度',
            value: appearance?.motionSpeed ?? MotionSpeed.balanced,
            segments: [
              for (final speed in MotionSpeed.values)
                NeuSegment(value: speed, label: speed.label),
            ],
            onChanged: (speed) => appearance?.setMotionSpeed(speed),
          ),
        ),
        ListenableBuilder(
          listenable: intro,
          builder: (context, _) => _PreferenceRow(
            title: '开场动画',
            description: switch (intro.mode) {
              IntroPlayback.never => '启动时直接进入工作台。',
              IntroPlayback.always => '每次启动时播放约 3 秒，可跳过。',
              IntroPlayback.firstFive => intro.remaining == 0
                  ? '本机已启动至少 5 次，之后将直接进入工作台。'
                  : '仅在本机前 5 次启动时播放，还剩 ${intro.remaining} 次。',
            },
            control: NeuSegmentedControl<IntroPlayback>(
              semanticLabel: '开场动画播放频率',
              enabled: !intro.saving,
              value: intro.mode,
              segments: const [
                NeuSegment(value: IntroPlayback.firstFive, label: '前 5 次'),
                NeuSegment(value: IntroPlayback.never, label: '不播放'),
                NeuSegment(value: IntroPlayback.always, label: '每次播放'),
              ],
              onChanged: (mode) async {
                try {
                  await intro.setMode(mode);
                } catch (error) {
                  if (context.mounted) {
                    NeuToast.error(context, '未能保存开场动画设置，请检查本机存储权限。');
                  }
                }
              },
            ),
          ),
        ),
      ],
    );
  }

  SettingsSection _selected = SettingsSection.general;
  SettingsSection get _desktopSection => widget.initialSection ?? _selected;

  RoleMode _roleMode = RoleMode.dual;
  bool _autoReconnect = true;
  bool _autostartServer = true;
  DualStackStatus? _dualStack;
  bool _savingStack = false;
  bool _bitRotAutoScrub = true;
  bool _scrubbing = false;
  bool _debugMode = false;
  bool _webPasswordEnabled = false;

  PowerNetworkPolicyModel _policy = const PowerNetworkPolicyModel(
    wifiOnly: true,
    allowedSsids: <String>[],
    requireCharging: false,
    maxKbps: 0,
  );
  BackupStorageConfigModel? _storageConfig;
  LastServerConfig? _lastServerConfig;
  SystemOverviewModel? _overview;
  bool _restarting = false;
  bool _runningDiag = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadAll());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      unawaited(_refreshAndroidPermissions());
    }
  }

  Future<void> _refreshAndroidPermissions() async {
    if (!Platform.isAndroid) return;
    try {
      await widget.bridge.getAndroidPermissionStates();
      if (!mounted) return;
      setState(() {});
    } catch (_) {}
  }

  List<String> _loadFailures = const <String>[];

  Future<void> _loadAll() async {
    final failures = <String>[];

    Future<void> loadItem(String label, Future<void> Function() task) async {
      try {
        await task();
      } catch (_) {
        failures.add(label);
      }
    }

    await Future.wait<void>(<Future<void>>[
      loadItem('节点模式', () async {
        final role = await widget.bridge.getRoleMode();
        if (mounted) setState(() => _roleMode = role);
      }),
      loadItem('自动重连', () async {
        final autoRec = await widget.bridge.getAutoReconnect();
        if (mounted) setState(() => _autoReconnect = autoRec);
      }),
      loadItem('IPv6 直连', () async {
        final status = await widget.bridge.getDualStack();
        if (mounted) setState(() => _dualStack = status);
      }),
      loadItem('自动启动服务', () async {
        final autostart = await widget.bridge.getAutostartServer();
        if (mounted) setState(() => _autostartServer = autostart);
      }),
      loadItem('网络与电源策略', () async {
        final policy = await widget.bridge.getPowerNetworkPolicy();
        if (mounted) setState(() => _policy = policy);
      }),
      loadItem('自动完整性校验', () async {
        final scrub = await widget.bridge.getBitRotAutoScrub();
        if (mounted) setState(() => _bitRotAutoScrub = scrub);
      }),
      loadItem('调试模式', () async {
        final debug = await widget.bridge.getDebugMode();
        if (mounted) setState(() => _debugMode = debug);
      }),
      loadItem('存储目录配置', () async {
        final backupCfg = await widget.bridge.getBackupStorageConfig();
        if (mounted) setState(() => _storageConfig = backupCfg);
      }),
      loadItem('最近服务配置', () async {
        final lastCfg = await widget.bridge.getLastServerConfig();
        if (mounted) {
          setState(() {
            _lastServerConfig = lastCfg;
            _webPasswordEnabled = lastCfg?.webPassword != null &&
                lastCfg!.webPassword!.isNotEmpty;
          });
        }
      }),
      loadItem('系统概览', () async {
        final overview = await widget.bridge.getSystemOverview();
        if (mounted) setState(() => _overview = overview);
      }),
      if (Platform.isAndroid) _refreshAndroidPermissions(),
    ]);

    if (!mounted) return;
    setState(() => _loadFailures = failures);
    if (failures.isNotEmpty) {
      NeuToast.warning(
        context,
        '部分设置加载失败：${failures.join('、')}',
      );
    }
  }

  Future<bool> _savePolicyImmediate(PowerNetworkPolicyModel next) async {
    final prev = _policy;
    setState(() => _policy = next);
    try {
      await widget.bridge.updatePowerNetworkPolicy(
        wifiOnly: next.wifiOnly,
        allowedSsids: next.allowedSsids,
        requireCharging: next.requireCharging,
        maxKbps: next.maxKbps,
      );
      return true;
    } catch (err) {
      if (mounted) {
        setState(() => _policy = prev);
        NeuToast.error(context, LanVaultBridge.formatUserError(err));
      }
      return false;
    }
  }

  Future<void> _pickRoleMode() async {
    final neu = NeuTheme.of(context);
    final chosen = await showNeuDialog<RoleMode>(
      context: context,
      builder: (ctx) => NeuDialog(
        title: '节点运行模式',
        subtitle: '切换时会同步调整本机服务与备份任务。',
        maxWidth: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final mode in RoleMode.values) ...[
              Divider(height: 1, color: neu.dividerSubtle),
              ListTile(
                selected: mode == _roleMode,
                selectedTileColor: neu.accentSoft,
                selectedColor: neu.accent,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                leading: Icon(
                    switch (mode) {
                      RoleMode.clientOnly => Icons.cloud_upload_outlined,
                      RoleMode.serverOnly => Icons.dns_outlined,
                      RoleMode.dual => Icons.sync_alt_rounded,
                    },
                    size: 20),
                title:
                    Text(mode.label, style: Theme.of(ctx).textTheme.titleSmall),
                subtitle: Text(
                    switch (mode) {
                      RoleMode.clientOnly => '向其他设备备份，停止本机存储服务。',
                      RoleMode.serverOnly => '接收其他设备的备份，暂停主动同步。',
                      RoleMode.dual => '既能主动备份，也能接收其他设备的数据。',
                    },
                    style: Theme.of(ctx).textTheme.bodySmall),
                trailing: Icon(
                    mode == _roleMode
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 18,
                    color: mode == _roleMode ? neu.accent : neu.slateMuted),
                onTap: () => Navigator.of(ctx).pop(mode),
              ),
            ],
          ],
        ),
      ),
    );
    if (chosen == null || chosen == _roleMode || !mounted) return;
    try {
      final applied = await widget.bridge.setRoleMode(chosen);
      if (!mounted) return;
      setState(() => _roleMode = applied);
      NeuToast.success(context, '已切换为 ${applied.label}');
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, LanVaultBridge.formatUserError(err));
    }
  }

  Future<void> _editSpeedLimit() async {
    final ctrl = TextEditingController(
      text: _policy.maxKbps > 0 ? '${_policy.maxKbps}' : '',
    );
    void save(BuildContext ctx) {
      final raw = ctrl.text.trim();
      final value = raw.isEmpty ? 0 : int.tryParse(raw);
      if (value == null || value < 0 || value > 0xffffffff) {
        NeuToast.warning(ctx, '请输入有效的非负整数');
        return;
      }
      Navigator.of(ctx).pop(value);
    }

    final saved = await showNeuDialog<int>(
      context: context,
      builder: (ctx) => NeuDialog(
        title: '上传限速',
        subtitle: '所有备份任务共用此带宽。留空或输入 0 可取消限制。',
        maxWidth: 450,
        actions: [
          NeuButton(label: '取消', onPressed: () => Navigator.of(ctx).pop()),
          NeuButton(
              label: '应用限速',
              tone: NeuButtonTone.primary,
              onPressed: () => save(ctx)),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeuInsetField(
              controller: ctrl,
              hint: '不限速',
              keyboardType: TextInputType.number,
              prefixIcon: Icons.speed_rounded,
              suffixWidget: const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Center(widthFactor: 1, child: Text('KB/s')),
              ),
              onSubmitted: (_) => save(ctx),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final size in [0, 1, 5, 10])
                TextButton(
                  onPressed: () =>
                      ctrl.text = size == 0 ? '' : (size * 1024).toString(),
                  child: Text(size == 0 ? '不限速' : '$size MB/s'),
                ),
            ]),
          ],
        ),
      ),
    );
    unawaited(
        Future<void>.delayed(const Duration(milliseconds: 350), ctrl.dispose));
    if (saved == null || !mounted) return;
    final applied = await _savePolicyImmediate(
      PowerNetworkPolicyModel(
        wifiOnly: _policy.wifiOnly,
        allowedSsids: _policy.allowedSsids,
        requireCharging: _policy.requireCharging,
        maxKbps: saved,
      ),
    );
    if (mounted && applied) {
      NeuToast.success(
        context,
        saved == 0 ? '已取消上传限速' : '已设置上传限速为 $saved KB/s',
      );
    }
  }

  Future<void> _openFailoverDirsDialog() async {
    final primaryCtrl =
        TextEditingController(text: _storageConfig?.primaryDir ?? '');
    final fallbackCtrl =
        TextEditingController(text: _storageConfig?.fallbackDir ?? '');

    Widget directory(
        BuildContext ctx, TextEditingController controller, String label) {
      return NeuInsetField(
        controller: controller,
        label: label,
        hint: '输入或选择文件夹',
        prefixIcon: Icons.folder_outlined,
        suffixWidget: IconButton(
          tooltip: '浏览$label',
          icon: const Icon(Icons.folder_open_rounded, size: 20),
          onPressed: () async {
            try {
              final path =
                  await widget.bridge.pickDirectory(description: '选择$label');
              if (ctx.mounted && path != null && path.isNotEmpty) {
                controller.text = path;
              }
            } catch (error) {
              if (ctx.mounted) {
                NeuToast.error(ctx, LanVaultBridge.formatUserError(error));
              }
            }
          },
        ),
      );
    }

    final saved = await showNeuDialog<bool>(
      context: context,
      builder: (ctx) => NeuDialog(
        title: '主 / 备异盘存储目录',
        subtitle: '主盘空间不足时，新的备份会写入备用目录。',
        maxWidth: 520,
        actions: <Widget>[
          NeuButton(label: '取消', onPressed: () => Navigator.of(ctx).pop(false)),
          NeuButton(
            label: '保存目录',
            tone: NeuButtonTone.primary,
            onPressed: () async {
              final primary = primaryCtrl.text.trim();
              final fallback = fallbackCtrl.text.trim();
              if (primary.isEmpty) {
                NeuToast.warning(ctx, '主存储目录不能为空');
                return;
              }
              try {
                final cfg = await widget.bridge.setBackupStorageConfig(
                  primaryDir: primary,
                  fallbackDir: fallback.isEmpty ? null : fallback,
                );
                if (mounted) setState(() => _storageConfig = cfg);
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              } catch (err) {
                if (ctx.mounted) {
                  NeuToast.error(ctx, LanVaultBridge.formatUserError(err));
                }
              }
            },
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            directory(ctx, primaryCtrl, '主存储目录'),
            const SizedBox(height: 16),
            directory(ctx, fallbackCtrl, '备用目录（可选）'),
            const SizedBox(height: 8),
            Text('建议选择另一块物理磁盘。', style: Theme.of(ctx).textTheme.bodySmall),
          ],
        ),
      ),
    );
    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), () {
      primaryCtrl.dispose();
      fallbackCtrl.dispose();
    }));
    if (saved == true && mounted) {
      NeuToast.success(context, '主 / 备存储目录已更新');
    }
  }

  Future<void> _toggleWebPassword(bool enabled) async {
    if (!enabled) {
      final confirmed = await showNeuDialog<bool>(
        context: context,
        builder: (ctx) => NeuDialog(
          title: '关闭 Web 访问密码',
          subtitle: '将停止本机存储服务并清除已保存的密码。',
          maxWidth: 420,
          actions: <Widget>[
            NeuButton(
                label: '取消', onPressed: () => Navigator.of(ctx).pop(false)),
            NeuButton(
              label: '关闭并停服',
              tone: NeuButtonTone.danger,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: NeuTheme.of(ctx).warning, size: 18),
              const SizedBox(width: 8),
              const Expanded(child: Text('当前连接会中断，再次启动时需要重新设置密码。')),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      try {
        await widget.bridge.clearWebPassword();
        if (!mounted) return;
        setState(() => _webPasswordEnabled = false);
        NeuToast.success(context, '已关闭 Web 密码保护并停止本机存储服务');
      } catch (err) {
        if (!mounted) return;
        // 失败时不改开关，让 UI 与真实状态保持一致。
        NeuToast.error(context, LanVaultBridge.formatUserError(err));
      }
      return;
    }
    final pwdCtrl = TextEditingController();
    final port = _lastServerConfig?.port ?? LanVaultBridge.defaultServerPort;
    final vaultPath = _lastServerConfig?.vaultPath ?? '';
    final quotaGb = _lastServerConfig?.quotaGb ?? 100;

    final confirmed = await showNeuDialog<String>(
      context: context,
      builder: (ctx) => NeuDialog(
        title: '设置 Web 访问密码',
        subtitle: '此密码用于本机及私有网络中的浏览器登录。',
        maxWidth: 460,
        actions: <Widget>[
          NeuButton(label: '取消', onPressed: () => Navigator.of(ctx).pop()),
          NeuButton(
            label: '启用密码',
            tone: NeuButtonTone.primary,
            onPressed: () {
              final p = pwdCtrl.text.trim();
              if (p.length < 8) {
                NeuToast.warning(ctx, '密码至少需要 8 位字符');
                return;
              }
              Navigator.of(ctx).pop(p);
            },
          ),
        ],
        child: NeuInsetField(
          controller: pwdCtrl,
          label: '管理密码',
          hint: '至少 8 位字符',
          obscureText: true,
          prefixIcon: Icons.lock_outline_rounded,
        ),
      ),
    );
    unawaited(Future<void>.delayed(
        const Duration(milliseconds: 350), pwdCtrl.dispose));
    if (confirmed == null || !mounted) return;

    if (vaultPath.isNotEmpty) {
      try {
        await widget.bridge.startLocalServer(
          vaultPath: vaultPath,
          quotaGb: quotaGb,
          port: port,
          webPassword: confirmed,
        );
        if (!mounted) return;
        setState(() => _webPasswordEnabled = true);
        NeuToast.success(context, 'Web 远程访问密码已启用');
      } catch (err) {
        if (!mounted) return;
        NeuToast.error(context, LanVaultBridge.formatUserError(err));
      }
    } else {
      // 没有可用的最近配置时无法真正启动带密码的服务，绝不能只把开关点亮。
      NeuToast.warning(
        context,
        '还没有可用的存储目录配置，请先在"存储"页创建存储池后再启用密码',
      );
    }
  }

  Future<void> _triggerQuickScrub() async {
    setState(() => _scrubbing = true);
    try {
      final result = await widget.bridge.triggerBitRotScrub();
      if (!mounted) return;
      NeuToast.success(
        context,
        '校验完成：检查 ${result.checkedChunks} 块，发现 ${result.corruptedChunks} 个异常，已修复 ${result.healedChunks} 个',
      );
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, LanVaultBridge.formatUserError(err));
    } finally {
      if (mounted) setState(() => _scrubbing = false);
    }
  }

  Future<void> _openKeyBackupDialog() async {
    final ctrl = TextEditingController();
    var exporting = false;
    await showNeuDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => NeuDialog(
          title: '主密钥加密备份',
          subtitle: '使用独立口令加密导出，换机时可离线恢复数据。',
          maxWidth: 480,
          actions: <Widget>[
            NeuButton(
              label: '取消',
              onPressed: exporting ? null : () => Navigator.of(ctx).pop(),
            ),
            NeuButton(
              label: '导出并复制',
              icon: Icons.download_rounded,
              tone: NeuButtonTone.primary,
              loading: exporting,
              onPressed: exporting
                  ? null
                  : () async {
                      final pass = ctrl.text.trim();
                      if (pass.length < 12) {
                        NeuToast.warning(ctx, '备份口令至少需要 12 位');
                        return;
                      }
                      setDialogState(() => exporting = true);
                      try {
                        final json =
                            await widget.bridge.exportVaultKeyBackup(pass);
                        await Clipboard.setData(ClipboardData(text: json));
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          NeuToast.success(
                            this.context,
                            '主密钥加密备份已复制到剪贴板，请妥善离线保存',
                          );
                        }
                      } catch (err) {
                        if (ctx.mounted) {
                          setDialogState(() => exporting = false);
                          NeuToast.error(
                            ctx,
                            LanVaultBridge.formatUserError(err),
                          );
                        }
                      }
                    },
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NeuInsetField(
                controller: ctrl,
                label: '备份口令',
                hint: '至少 12 位字符',
                obscureText: true,
                prefixIcon: Icons.vpn_key_outlined,
              ),
              const SizedBox(height: 12),
              Text('加密后的内容将复制到剪贴板。请将备份与口令分开保存。',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
    unawaited(
        Future<void>.delayed(const Duration(milliseconds: 350), ctrl.dispose));
  }

  Future<void> _restartServer() async {
    if (_restarting) return;
    if (!await confirmDestructive(context, title: '重启后台服务？',
        body: '当前连接会暂时中断，服务将按最近保存的配置启动。', confirmLabel: '重启', danger: false) || !mounted) {
      return;
    }
    setState(() => _restarting = true);
    try {
      final ok = await widget.bridge.executeGracefulRestart();
      if (!mounted) return;
      NeuToast.info(context, ok ? '后台服务已优雅重启' : '重启未完成，请稍后重试');
      await _loadAll();
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, LanVaultBridge.formatUserError(err));
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  Future<void> _runSelfDiag() async {
    if (_runningDiag) return;
    setState(() => _runningDiag = true);
    try {
      final report = await widget.bridge.runSelfDiagnostics();
      if (!mounted) return;
      final ok = report['ok'] != false;
      NeuToast.info(
        context,
        ok ? '探针自检通过：服务、存储与网络链路均正常' : '自检发现异常项，请查看诊断日志',
      );
    } catch (err) {
      if (!mounted) return;
      NeuToast.error(context, LanVaultBridge.formatUserError(err));
    } finally {
      if (mounted) setState(() => _runningDiag = false);
    }
  }

  Future<void> _openAllowedWifiDialog() async {
    final selected = _policy.allowedSsids.toSet();
    final manual = TextEditingController();
    final discovered = <String>{};
    var scanning = false;
    final result = await showNeuDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          void add() {
            final name = manual.text.trim();
            if (name.isEmpty) return;
            setDialogState(() {
              selected.add(name);
              manual.clear();
            });
          }

          Future<void> scan() async {
            setDialogState(() => scanning = true);
            try {
              final snap = await SystemEnvHelper.scanNetworks();
              if (!context.mounted) return;
              setDialogState(() {
                discovered
                  ..clear()
                  ..addAll({
                    if (snap.currentSsid?.isNotEmpty == true) snap.currentSsid!,
                    ...snap.availableSsids.where((ssid) => ssid.isNotEmpty),
                  });
              });
              if (discovered.isEmpty) {
                NeuToast.info(context, '未发现可用网络，请手动输入名称。');
              }
            } catch (error) {
              if (context.mounted) {
                NeuToast.error(context, LanVaultBridge.formatUserError(error));
              }
            } finally {
              if (context.mounted) setDialogState(() => scanning = false);
            }
          }

          final names = {...selected, ...discovered};
          return NeuDialog(
            title: '允许同步的家庭 Wi-Fi',
            subtitle: '未选择网络时，不限制 Wi-Fi 名称。',
            maxWidth: 480,
            actions: [
              NeuButton(
                label: '清空限制',
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.of(ctx).pop(<String>[]),
              ),
              NeuButton(
                label: '完成',
                tone: NeuButtonTone.primary,
                onPressed: () => Navigator.of(ctx).pop(selected.toList()),
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NeuInsetField(
                  controller: manual,
                  hint: '输入 Wi-Fi 名称',
                  prefixIcon: Icons.wifi_rounded,
                  onSubmitted: (_) => add(),
                  suffixWidget: IconButton(
                    onPressed: add,
                    tooltip: '添加网络',
                    icon: const Icon(Icons.add_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                      child: Text('已选 ${selected.length} 个网络',
                          style: Theme.of(context).textTheme.labelMedium)),
                  TextButton.icon(
                      onPressed: scanning ? null : scan,
                      icon: const Icon(Icons.radar_rounded, size: 16),
                      label: Text(scanning ? '扫描中…' : '扫描附近网络')),
                ]),
                if (names.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView(
                      shrinkWrap: true,
                      primary: false,
                      children: [
                        for (final ssid in names)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(ssid,
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            value: selected.contains(ssid),
                            onChanged: (checked) => setDialogState(() {
                              if (checked == true) {
                                selected.add(ssid);
                              } else {
                                selected.remove(ssid);
                              }
                            }),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
    unawaited(Future<void>.delayed(
        const Duration(milliseconds: 350), manual.dispose));
    if (!mounted || result == null) return;
    final applied = await _savePolicyImmediate(PowerNetworkPolicyModel(
      wifiOnly: _policy.wifiOnly,
      allowedSsids: result,
      requireCharging: _policy.requireCharging,
      maxKbps: _policy.maxKbps,
    ));
    if (mounted && applied) {
      NeuToast.success(
          context, result.isEmpty ? '已清空 Wi-Fi 名称限制' : '家庭网络列表已生效');
    }
  }

  Future<void> _openDebugLogsDialog() async {
    List<DebugLogEntryModel> logs;
    try {
      logs = await widget.bridge.getDebugLogs(limit: 80);
    } catch (error) {
      if (mounted) {
        NeuToast.error(context, LanVaultBridge.formatUserError(error));
      }
      return;
    }
    if (!mounted) return;
    var alertsOnly = false;
    await showNeuDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final neu = NeuTheme.of(context);
          final text = Theme.of(context).textTheme;
          final visible = alertsOnly
              ? logs
                  .where((e) => const {'WARN', 'WARNING', 'ERROR', 'FATAL'}
                      .contains(e.level.toUpperCase()))
                  .toList()
              : logs;
          return NeuDialog(
            title: '运行与调试日志',
            subtitle: '最近 ${logs.length} 条记录',
            maxWidth: 640,
            actions: [
              NeuButton(
                label: '清空日志',
                tone: NeuButtonTone.danger,
                onPressed: logs.isEmpty
                    ? null
                    : () async {
                        try {
                          if (!await confirmDestructive(ctx, title: '清空全部日志？',
                            body: '所有级别的调试日志都将被删除，无法恢复。', confirmLabel: '清空日志') || !ctx.mounted) {
                            return;
                          }
                          await widget.bridge.clearDebugLogs();
                          if (ctx.mounted) {
                            setDialogState(() => logs = const []);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            NeuToast.error(
                                context, LanVaultBridge.formatUserError(error));
                          }
                        }
                      },
              ),
              NeuButton(
                  label: '关闭',
                  tone: NeuButtonTone.primary,
                  onPressed: () => Navigator.of(ctx).pop()),
            ],
            child: Column(children: [
              NeuSegmentedControl<bool>(
                semanticLabel: '日志级别',
                value: alertsOnly,
                segments: const [
                  NeuSegment(value: false, label: '全部记录'),
                  NeuSegment(value: true, label: '警告与错误'),
                ],
                onChanged: (value) => setDialogState(() => alertsOnly = value),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: (MediaQuery.sizeOf(context).height * .42)
                    .clamp(180, 400)
                    .toDouble(),
                child: visible.isEmpty
                    ? Center(child: Text(alertsOnly ? '暂无警告与错误' : '暂无调试日志记录'))
                    : ListView.separated(
                        key: ValueKey(alertsOnly),
                        primary: false,
                        itemCount: visible.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: neu.dividerSubtle),
                        itemBuilder: (_, i) {
                          final entry = visible[i];
                          final time = DateTime.fromMillisecondsSinceEpoch(
                              entry.timestampMs);
                          final color = switch (entry.level.toUpperCase()) {
                            'WARN' || 'WARNING' => neu.warning,
                            'ERROR' || 'FATAL' => neu.danger,
                            _ => neu.textSecondary,
                          };
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Text(entry.level,
                                        style: text.labelSmall
                                            ?.copyWith(color: color)),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: Text(entry.source,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: text.labelMedium)),
                                    const SizedBox(width: 8),
                                    Text(time.toString().substring(11, 19),
                                        style: text.bodySmall),
                                  ]),
                                  const SizedBox(height: 4),
                                  SelectableText(entry.message,
                                      style: text.bodyMedium),
                                ]),
                          );
                        },
                      ),
              ),
            ]),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= NeuTokens.breakpointWide;
    final section = _desktopSection;

    if (!isWide && widget.initialSection == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_loadFailures.isNotEmpty) _buildLoadFailureBanner(),
          for (final entry in SettingsSection.values) ...[
            _mobileHeader(context, entry.label, entry.icon),
            _sectionBody(entry),
          ],
        ]),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.initialSection == null)
          Container(
            key: const ValueKey<String>('settings-rail'),
            width: 196,
            padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
            decoration: BoxDecoration(
              color: neu.surface,
              border: Border(right: BorderSide(color: neu.dividerSubtle)),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                    child: ExcludeFocus(
                      child: Semantics(
                        header: true,
                        child: Text(
                          '设置',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ),
                    ),
                  ),
                  for (final entry in SettingsSection.values) ...[
                    NavRailItem(
                      label: entry.label,
                      icon: entry.icon,
                      selectedIcon: entry.icon,
                      svgGlyph: entry.glyph,
                      selected: section == entry,
                      onTap: () {
                        setState(() => _selected = entry);
                        widget.onSectionChanged?.call(entry);
                      },
                    ),
                    const SizedBox(height: 3),
                  ],
                ],
              ),
            ),
          ),
        Expanded(
          child: Container(
            key: const ValueKey<String>('settings-detail-panel'),
            decoration: BoxDecoration(color: neu.surface),
            child: SingleChildScrollView(
              key: ValueKey(section),
              padding: EdgeInsets.symmetric(
                  horizontal: WorkspaceSpacing.page(context),
                  vertical: WorkspaceSpacing.sectionGap),
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 840),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_loadFailures.isNotEmpty) _buildLoadFailureBanner(),
                      Text(section.label,
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(section.description,
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(color: neu.textSecondary)),
                      const SizedBox(height: 22),
                      Divider(height: 1, color: neu.dividerSubtle),
                      _sectionBody(section),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionBody(SettingsSection section) => switch (section) {
        SettingsSection.general => _buildGeneralGroup(context),
        SettingsSection.appearance => _buildAppearanceGroup(context),
        SettingsSection.backup => _buildBackupGroup(context),
        SettingsSection.webSecurity => Column(children: [
            _buildWebSecurityGroup(context),
            if (Platform.isAndroid) ...[
              _mobileHeader(
                  context, '权限与后台保活', Icons.admin_panel_settings_outlined),
              _buildAndroidPermissionsGroup(context),
            ],
          ]),
        SettingsSection.serviceDiag => _buildServiceDiagGroup(context),
        SettingsSection.about => _buildAboutGroup(context),
      };

  Widget _mobileHeader(BuildContext context, String title, IconData icon) {
    final neu = NeuTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(children: [
        Row(children: [
          Icon(icon, size: 18, color: neu.textSecondary),
          const SizedBox(width: 8),
          Expanded(
              child:
                  Text(title, style: Theme.of(context).textTheme.titleMedium)),
        ]),
        const SizedBox(height: 12),
        Divider(height: 1, color: neu.dividerSubtle),
      ]),
    );
  }

  Widget _buildLoadFailureBanner() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NeuCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        backgroundColor: NeuTheme.of(context).folderGoldSoft,
        child: Row(
          children: <Widget>[
            Icon(
              Icons.warning_amber_rounded,
              size: 18,
              color: NeuTheme.of(context).warning,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '部分配置读取失败（${_loadFailures.join('、')}），请勿在重试前覆盖设置。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(width: 8),
            NeuButton(
              label: '重试',
              onPressed: () => unawaited(_loadAll()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGeneralGroup(BuildContext context) {
    final running = _overview?.serverRunning ?? false;
    final port = _overview?.serverPort;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 14),
        // 分离展示当前实际运行态与下方已保存偏好。
        WorkspaceStatusBanner(
          tone: running ? NeuStatusTone.healthy : NeuStatusTone.neutral,
          title: running ? '当前实际运行：本机服务运行中${port == null ? '' : ' (:$port)'}' : '当前实际运行：本机服务未启动',
          message: '下方“角色”与“自启动”属于已保存偏好，更改角色后会同步调整服务与同步引擎状态。',
        ),
        const SizedBox(height: 6),
        _SettingsRows(
          children: <Widget>[
            _SettingsValueRow(
              title: '节点运行模式',
              subtitle: '决定本机作为备份端、存储端或双端运行',
              value: _roleMode.label,
              icon: Icons.unfold_more_rounded,
              onTap: _pickRoleMode,
            ),
            _SettingsSwitchRow(
              title: '断线自动重连',
              subtitle: '网络恢复时自动连接已配对设备',
              value: _autoReconnect,
              onChanged: (v) async {
                final prev = _autoReconnect;
                setState(() => _autoReconnect = v);
                try {
                  await widget.bridge.enableAutoReconnect(v);
                } catch (err) {
                  if (!mounted) return;
                  setState(() => _autoReconnect = prev);
                  NeuToast.error(
                    this.context,
                    LanVaultBridge.formatUserError(err),
                  );
                }
              },
            ),
            _SettingsSwitchRow(
              title: '随软件自动运行本地存储',
              subtitle: '启动后后台常驻，无需每次手动开启',
              value: _autostartServer,
              onChanged: (v) async {
                final prev = _autostartServer;
                setState(() => _autostartServer = v);
                try {
                  await widget.bridge.setAutostartServer(v);
                } catch (err) {
                  if (!mounted) return;
                  setState(() => _autostartServer = prev);
                  NeuToast.error(
                    this.context,
                    LanVaultBridge.formatUserError(err),
                  );
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBackupGroup(BuildContext context) {
    final speedText = _policy.maxKbps > 0 ? '${_policy.maxKbps} KB/s' : '不限速';
    final primaryText = (_storageConfig?.primaryDir.isNotEmpty ?? false)
        ? _storageConfig!.primaryDir
        : '默认目录';

    return _SettingsRows(
      children: <Widget>[
        if (Platform.isAndroid) ...<Widget>[
          _SettingsSwitchRow(
            title: '仅 Wi-Fi 下执行同步',
            subtitle: '避免消耗移动蜂窝流量',
            value: _policy.wifiOnly,
            onChanged: (v) => unawaited(
              _savePolicyImmediate(
                PowerNetworkPolicyModel(
                  wifiOnly: v,
                  allowedSsids: _policy.allowedSsids,
                  requireCharging: _policy.requireCharging,
                  maxKbps: _policy.maxKbps,
                ),
              ),
            ),
          ),
          _SettingsSwitchRow(
            title: '仅充电时全速上传',
            subtitle: '未充电时降低后台耗电',
            value: _policy.requireCharging,
            onChanged: (v) => unawaited(
              _savePolicyImmediate(
                PowerNetworkPolicyModel(
                  wifiOnly: _policy.wifiOnly,
                  allowedSsids: _policy.allowedSsids,
                  requireCharging: v,
                  maxKbps: _policy.maxKbps,
                ),
              ),
            ),
          ),
          _SettingsValueRow(
            title: '允许同步的家庭 Wi-Fi',
            value: _policy.allowedSsids.isEmpty
                ? '不限制'
                : '${_policy.allowedSsids.length} 个网络',
            icon: Icons.chevron_right_rounded,
            onTap: _openAllowedWifiDialog,
          ),
        ],
        _SettingsValueRow(
          title: '上传限速',
          value: speedText,
          icon: Icons.edit_outlined,
          onTap: _editSpeedLimit,
        ),
        _SettingsValueRow(
          title: '主 / 备异盘存储目录',
          subtitle: primaryText,
          value: '配置',
          icon: Icons.chevron_right_rounded,
          onTap: _openFailoverDirsDialog,
        ),
      ],
    );
  }

  Widget _buildWebSecurityGroup(BuildContext context) {
    final port = _overview?.serverPort ??
        _lastServerConfig?.port ??
        LanVaultBridge.defaultServerPort;
    return _SettingsRows(
      children: <Widget>[
        _SettingsValueRow(
          title: '服务端口',
          value: '$port',
          icon: Icons.lan_outlined,
          onTap: null,
        ),
        _SettingsSwitchRow(
          title: 'Web 访问密码保护',
          subtitle: '在本机或私有网络中通过浏览器登录时验证密码',
          value: _webPasswordEnabled,
          onChanged: (v) => unawaited(_toggleWebPassword(v)),
        ),
        _SettingsSwitchRow(
          title: '数据完整性定期检查',
          subtitle: '保存后台定期校验偏好（不会立即执行校验）；如需马上检查全库请点击右侧按钮',
          value: _bitRotAutoScrub,
          trailing: NeuButton(
            size: ControlSize.small,
            label: _scrubbing ? '校验中…' : '立即校验',
            icon: Icons.verified_outlined,
            loading: _scrubbing,
            onPressed: _scrubbing ? null : _triggerQuickScrub,
          ),
          onChanged: (v) async {
            final prev = _bitRotAutoScrub;
            setState(() => _bitRotAutoScrub = v);
            try {
              await widget.bridge.setBitRotAutoScrub(v);
            } catch (err) {
              if (!mounted) return;
              setState(() => _bitRotAutoScrub = prev);
              NeuToast.error(this.context, LanVaultBridge.formatUserError(err));
            }
          },
        ),
        _SettingsValueRow(
          title: '主密钥加密备份',
          subtitle: '导出加密主密钥，换机时可离线恢复数据',
          value: '导出',
          icon: Icons.chevron_right_rounded,
          onTap: _openKeyBackupDialog,
        ),
      ],
    );
  }

  Widget _buildAndroidPermissionsGroup(BuildContext context) {
    return _SettingsRows(
      children: <Widget>[
        _SettingsValueRow(
          title: '所有文件访问权限',
          subtitle: '用于读写自定义目录与存储池文件',
          value: '去授权',
          icon: Icons.chevron_right_rounded,
          onTap: () async {
            final ok = await widget.bridge.requestStoragePermission();
            if (!mounted) return;
            NeuToast.info(
              this.context,
              ok ? '已获得所有文件访问权限' : '请在系统设置中授予所有文件访问权限',
            );
          },
        ),
        _SettingsValueRow(
          title: '通知权限',
          subtitle: '保持后台服务常驻与传输进度提醒',
          value: '去授权',
          icon: Icons.chevron_right_rounded,
          onTap: () async {
            final ok = await widget.bridge.requestNotificationPermission();
            if (!mounted) return;
            NeuToast.info(
              this.context,
              ok ? '已获得通知权限' : '请在系统设置中允许通知权限',
            );
          },
        ),
        _SettingsValueRow(
          title: '电池优化白名单',
          subtitle: '防止锁屏后系统休眠中断局域网同步',
          value: '去设置',
          icon: Icons.chevron_right_rounded,
          onTap: () async {
            final ok = await widget.bridge.requestBatteryExemption();
            if (!mounted) return;
            NeuToast.info(
              this.context,
              ok ? '已加入电池优化白名单' : '请在系统电池设置中设为无限制',
            );
          },
        ),
        _SettingsValueRow(
          title: 'Wi-Fi 定位权限',
          subtitle: '用于识别当前连接的家庭 Wi-Fi 名称',
          value: '去授权',
          icon: Icons.chevron_right_rounded,
          onTap: () async {
            final ok = await widget.bridge.requestLocationPermission();
            if (!mounted) return;
            NeuToast.info(
              this.context,
              ok ? '已获得 Wi-Fi 定位权限' : '请在系统设置中授予位置权限',
            );
          },
        ),
      ],
    );
  }

  Widget _buildServiceDiagGroup(BuildContext context) {
    final running = _overview?.serverRunning ?? false;
    final lanIp = _overview?.lanIp ?? '未获取';
    final stack = _dualStack;
    final pendingStackRestart =
        running && stack != null && stack.active != stack.enabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 14),
        // 明确把当前服务实际监听状态与下方偏好设置区分开来。
        WorkspaceStatusBanner(
          tone: pendingStackRestart
              ? NeuStatusTone.warning
              : (running ? NeuStatusTone.healthy : NeuStatusTone.neutral),
          title: running
              ? '当前实际状态：本机服务运行中（$lanIp:${_overview?.serverPort ?? LanVaultBridge.defaultServerPort}）'
              : '当前实际状态：本机服务未运行',
          message: pendingStackRestart
              ? 'IPv6 双栈偏好已修改为「${stack.enabled ? '开启' : '关闭'}」，当前实际监听尚未更新，重启后台服务后生效。'
              : (stack == null
                  ? '可在此查看局域网地址、运行链路自检或重启后台服务。'
                  : '当前 IPv6 实际监听：${stack.active ? '已生效（${stack.ipv6Addresses.length} 个地址）' : '未启用'}；已保存偏好：${stack.enabled ? '开启' : '关闭'}。'),
        ),
        const SizedBox(height: 6),
        _SettingsRows(
          children: <Widget>[
            _SettingsValueRow(
              title: '本机局域网地址',
              value: lanIp,
              icon: Icons.wifi_rounded,
              onTap: null,
            ),
            if (stack != null)
              _SettingsSwitchRow(
                title: 'IPv6 直连偏好',
                subtitle: pendingStackRestart
                    ? '已保存偏好，重启后台服务后生效'
                    : '同时监听 IPv4 和 IPv6。请仅允许可信来源访问服务端口。',
                value: stack.enabled,
                onChanged: (enabled) async {
                  if (_savingStack) return;
                  _savingStack = true;
                  try {
                    final saved = await widget.bridge.setDualStack(enabled);
                    if (!mounted) return;
                    setState(() => _dualStack = saved);
                    NeuToast.info(this.context, '已保存，下次启动后台服务时生效');
                  } catch (err) {
                    if (mounted) {
                      NeuToast.error(
                        this.context,
                        LanVaultBridge.formatUserError(err),
                      );
                    }
                  } finally {
                    _savingStack = false;
                  }
                },
              ),
            _SettingsValueRow(
              title: '重启后台服务',
              subtitle: running ? '当前运行中，重启会暂时中断连接' : '当前未运行，可按最近配置启动',
              value: _restarting ? '重启中…' : '重启',
              icon: Icons.restart_alt_rounded,
              onTap: _restarting ? null : _restartServer,
            ),
            _SettingsSwitchRow(
              title: 'Debug 调试日志',
              subtitle: '排查问题时开启，记录详细运行日志',
              value: _debugMode,
              onChanged: (v) async {
                final prev = _debugMode;
                setState(() => _debugMode = v);
                try {
                  await widget.bridge.setDebugMode(v);
                } catch (err) {
                  if (!mounted) return;
                  setState(() => _debugMode = prev);
                  NeuToast.error(
                    this.context,
                    LanVaultBridge.formatUserError(err),
                  );
                }
              },
            ),
            _SettingsValueRow(
              title: '查看调试日志',
              subtitle: '查看或清空近期运行与探针日志',
              value: '查看',
              icon: Icons.chevron_right_rounded,
              onTap: _openDebugLogsDialog,
            ),
            _SettingsValueRow(
              title: '一键链路自检',
              subtitle: '检测本地存储、网络端口与服务健康状态',
              value: _runningDiag ? '检测中…' : '运行',
              icon: Icons.chevron_right_rounded,
              onTap: _runningDiag ? null : _runSelfDiag,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAboutGroup(BuildContext context) {
    return _SettingsRows(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: <Widget>[
              const BrandLogoMark(size: 40),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'EveryoneNAS',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'v${LanVaultBridge.appVersion} · 私有云与跨端备份',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              NeuButton(
                size: ControlSize.small,
                label: '复制版本',
                onPressed: () async {
                  await Clipboard.setData(
                    const ClipboardData(
                      text: 'EveryoneNAS v${LanVaultBridge.appVersion}',
                    ),
                  );
                  if (context.mounted) {
                    NeuToast.success(context, '已复制版本信息');
                  }
                },
              ),
            ],
          ),
        ),
        const _SettingsValueRow(
          title: '支持平台',
          value: 'Windows & Android',
          icon: Icons.devices_rounded,
          onTap: null,
        ),
        const _SettingsValueRow(
          title: '安全架构',
          value: '端到端零知识加密',
          icon: Icons.verified_user_outlined,
          onTap: null,
        ),
      ],
    );
  }
}

class _PreferenceRow extends StatelessWidget {
  const _PreferenceRow(
      {required this.title, required this.description, required this.control});

  final String title;
  final String description;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final label = _SettingLabel(title: title, subtitle: description);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: LayoutBuilder(builder: (context, constraints) {
        if (constraints.maxWidth < 590) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [label, const SizedBox(height: 12), control]);
        }
        return Row(children: [
          Expanded(child: label),
          const SizedBox(width: 24),
          SizedBox(width: 320, child: control),
        ]);
      }),
    );
  }
}

class _SettingLabel extends StatelessWidget {
  const _SettingLabel({required this.title, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title,
          style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      if (subtitle?.isNotEmpty == true) ...[
        const SizedBox(height: 4),
        Text(subtitle!,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall
                ?.copyWith(color: NeuTheme.of(context).textSecondary)),
      ],
    ]);
  }
}

class _SettingsRows extends StatelessWidget {
  const _SettingsRows({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in children) ...[
          row,
          Divider(height: 1, color: neu.dividerSubtle),
        ],
      ],
    );
  }
}

class _SettingsSwitchRow extends StatelessWidget {
  const _SettingsSwitchRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final toggle = NeuSwitch(
      title: title,
      subtitle: subtitle,
      value: value,
      onChanged: onChanged,
      padding: const EdgeInsets.symmetric(vertical: 15),
    );
    if (trailing == null) return toggle;
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 450) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          toggle,
          trailing!,
          const SizedBox(height: 14),
        ]);
      }
      return Row(children: [
        Expanded(child: toggle),
        const SizedBox(width: 14),
        trailing!,
      ]);
    });
  }
}

class _SettingsValueRow extends StatelessWidget {
  const _SettingsValueRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final String value;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    return InkWell(
      onTap: onTap,
      hoverColor: neu.hoverSurface,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 15),
        child: Row(
          children: [
            Expanded(child: _SettingLabel(title: title, subtitle: subtitle)),
            const SizedBox(width: 12),
            Flexible(
              fit: FlexFit.tight,
              child: Text(value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: onTap == null ? neu.textSecondary : neu.accent,
                      fontWeight: FontWeight.w500)),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 6),
              Icon(icon, size: 16, color: neu.textSecondary),
            ],
          ],
        ),
      ),
    );
  }
}

class _SkinMarketCard extends StatelessWidget {
  const _SkinMarketCard({
    required this.skin,
    required this.selected,
    required this.onTap,
  });

  final SkinDefinition skin;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final neu = NeuTheme.of(context);
    final palette = skin.paletteFor(neu.brightness);
    return Semantics(
      button: true,
      selected: selected,
      label: '应用${skin.name}皮肤',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 128,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedContainer(
                duration: NeuMotion.resolveState(context),
                height: 66,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: palette.surface,
                  border: Border.all(
                      color: selected ? neu.accent : neu.hairlineBorder,
                      width: selected ? 2 : 1),
                ),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        color: palette.chromeSurface,
                        width: 28,
                        padding: const EdgeInsets.fromLTRB(4, 9, 4, 0),
                        child: Column(children: [
                          for (var i = 0; i < 4; i++)
                            Container(
                              height: i == 0 ? 6 : 3,
                              color: i == 0
                                  ? palette.accent
                                  : palette.textSecondary
                                      .withValues(alpha: .18),
                              margin: const EdgeInsets.only(bottom: 6),
                            ),
                        ]),
                      ),
                      Expanded(
                          child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                  width: 36,
                                  height: 4,
                                  color: palette.textPrimary
                                      .withValues(alpha: .7)),
                              const SizedBox(height: 6),
                              Container(
                                  height: 15,
                                  decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(3),
                                      color: palette.accentSoft)),
                              const SizedBox(height: 7),
                              Container(
                                  width: 56,
                                  height: 3,
                                  color: palette.textSecondary
                                      .withValues(alpha: .3)),
                              const SizedBox(height: 4),
                              Container(
                                  width: 44,
                                  height: 3,
                                  color: palette.textSecondary
                                      .withValues(alpha: .2)),
                            ]),
                      )),
                      Container(width: 16, color: palette.canvas),
                    ]),
              ),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                    child: Text(skin.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500))),
                if (selected)
                  Icon(Icons.check_circle_rounded, size: 15, color: neu.accent),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkinMarketDialog extends StatefulWidget {
  const _SkinMarketDialog({
    required this.searchController,
    required this.onApplyAppearance,
  });

  final TextEditingController searchController;
  final Future<void> Function(BuildContext triggerContext, VoidCallback change)
      onApplyAppearance;

  @override
  State<_SkinMarketDialog> createState() => _SkinMarketDialogState();
}

class _SkinMarketDialogState extends State<_SkinMarketDialog> {
  final ScrollController _scrollController = ScrollController();
  SkinFamily? _familyFilter;

  @override
  void initState() {
    super.initState();
    widget.searchController.addListener(_filter);
  }

  void _filter() {
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    setState(() {});
  }

  @override
  void dispose() {
    widget.searchController.removeListener(_filter);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.of(context);
    final query = widget.searchController.text.trim().toLowerCase();
    final groups = skinGroups
        .map((group) => SkinGroup(
              id: group.id,
              label: group.label,
              skins: group.skins.where((skin) {
                if (_familyFilter != null && skin.family != _familyFilter) {
                  return false;
                }
                if (query.isEmpty) return true;
                return skin.name.toLowerCase().contains(query) ||
                    group.label.toLowerCase().contains(query);
              }).toList(growable: false),
            ))
        .where((group) => group.skins.isNotEmpty)
        .toList(growable: false);
    final maxListHeight =
        (MediaQuery.sizeOf(context).height * 0.88 - 300).clamp(180.0, 420.0);

    return NeuDialog(
      title: '皮肤市场',
      subtitle: '当前已应用「${appearance.activeSkin.name}」，点击任意色板即时切换。',
      maxWidth: 680,
      actions: <Widget>[
        NeuButton(
          label: '恢复默认皮肤',
          onPressed: () {
            widget.onApplyAppearance(
              context,
              () => appearance.setSkin(defaultSkin),
            );
            Navigator.of(context).pop();
          },
        ),
        NeuButton(
          label: '完成',
          tone: NeuButtonTone.primary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          NeuInsetField(
            controller: widget.searchController,
            hint: '搜索皮肤名称或分类',
            prefixIcon: Icons.search_rounded,
            suffixWidget: query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空搜索',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: widget.searchController.clear,
                  ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              WorkspaceFilterChip(
                label: '全部',
                selected: _familyFilter == null,
                onTap: () => setState(() => _familyFilter = null),
              ),
              WorkspaceFilterChip(
                label: '基础',
                selected: _familyFilter == SkinFamily.defaultSkin,
                onTap: () =>
                    setState(() => _familyFilter = SkinFamily.defaultSkin),
              ),
              WorkspaceFilterChip(
                label: '单色',
                selected: _familyFilter == SkinFamily.mono,
                onTap: () => setState(() => _familyFilter = SkinFamily.mono),
              ),
              WorkspaceFilterChip(
                label: '双色',
                selected: _familyFilter == SkinFamily.duo,
                onTap: () => setState(() => _familyFilter = SkinFamily.duo),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxListHeight),
            child: Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scrollController,
                primary: false,
                padding: const EdgeInsets.only(right: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final group in groups) ...<Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 16, 2, 10),
                        child: Text(
                          group.label,
                          style: Theme.of(context)
                              .textTheme
                              .labelMedium
                              ?.copyWith(color: NeuTheme.of(context).accent),
                        ),
                      ),
                      Wrap(
                        spacing: 14,
                        runSpacing: 14,
                        children: <Widget>[
                          for (final skin in group.skins)
                            _SkinMarketCard(
                              skin: skin,
                              selected: appearance.skinId == skin.id,
                              onTap: () => widget.onApplyAppearance(
                                context,
                                () => appearance.setSkin(skin),
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (groups.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          '没有匹配的皮肤，请换一个关键词。',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
