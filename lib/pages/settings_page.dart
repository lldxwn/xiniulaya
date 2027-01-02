// Wide/narrow settings layout adapted from PiliPlus
// lib/pages/setting/view.dart, commit
// d9e9626f1a3f89cd9ca85e18f61aaba02634e12a (GNU GPL v3).
// Source: https://github.com/bggRGjQaUbCoE/PiliPlus
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:path/path.dart' as p;

import '../common/theme.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_top_bar.dart';
import '../services/app_runtime.dart';
import '../services/app_log.dart';
import '../storage/app_storage.dart';
import '../services/update_service.dart';
import 'account_page.dart';
import 'backup_page.dart';
import 'download_settings_page.dart';
import 'developer_settings_page.dart';
import 'media_settings_page.dart';
import 'playback_settings_page.dart';
import 'theme_color_editor.dart';
import 'window_close_preferences.dart';

enum _SettingsSection {
  account,
  download,
  media,
  playback,
  discovery,
  appearance,
  backup,
  developer,
  about,
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    required this.appearance,
    required this.runtime,
    required this.updates,
    super.key,
  });

  final AppAppearance appearance;
  final AppRuntime runtime;
  final UpdateService updates;

  @override
  State<SettingsPage> createState() {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::SettingsPage.createState",
    );
    return _SettingsPageState();
  }
}

class _SettingsPageState extends State<SettingsPage> {
  _SettingsSection _section = _SettingsSection.appearance;

  static const _items = [
    (
      title: '账号',
      icon: Icons.person_outline,
      section: _SettingsSection.account,
    ),
    (
      title: '下载',
      icon: Icons.download_outlined,
      section: _SettingsSection.download,
    ),
    (title: '媒体处理', icon: Icons.tune, section: _SettingsSection.media),
    (
      title: '播放',
      icon: Icons.headphones_outlined,
      section: _SettingsSection.playback,
    ),
    (
      title: '搜索与发现',
      icon: Icons.explore_outlined,
      section: _SettingsSection.discovery,
    ),
    (
      title: '外观',
      icon: Icons.palette_outlined,
      section: _SettingsSection.appearance,
    ),
    (
      title: '备份与恢复',
      icon: Icons.settings_backup_restore,
      section: _SettingsSection.backup,
    ),
    (
      title: '开发',
      icon: Icons.developer_mode_outlined,
      section: _SettingsSection.developer,
    ),
    (title: '关于', icon: Icons.info_outline, section: _SettingsSection.about),
  ];

  Widget _detail(_SettingsSection section, {bool embedded = false}) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_SettingsPageState._detail",
    );
    return switch (section) {
      _SettingsSection.download => DownloadSettingsPage(
        runtime: widget.runtime,
        embedded: embedded,
      ),
      _SettingsSection.media => MediaSettingsPage(
        runtime: widget.runtime,
        embedded: embedded,
      ),
      _SettingsSection.playback => PlaybackSettingsPage(
        runtime: widget.runtime,
        embedded: true,
      ),
      _SettingsSection.discovery => _DiscoverySettings(runtime: widget.runtime),
      _SettingsSection.account => AccountPage(
        storage: widget.runtime.storage,
        accounts: widget.runtime.accounts,
        onChanged: widget.runtime.changed,
        updates: widget.runtime,
        queryQuota: widget.runtime.ledger.queryQuota,
        embedded: embedded,
      ),
      _SettingsSection.backup => BackupPage(
        runtime: widget.runtime,
        onChanged: widget.appearance.reload,
        embedded: embedded,
      ),
      _SettingsSection.appearance => _AppearanceSettings(
        appearance: widget.appearance,
        runtime: widget.runtime,
      ),
      _SettingsSection.developer => DeveloperSettingsPage(
        runtime: widget.runtime,
        embedded: embedded,
      ),
      _SettingsSection.about => _AboutSettings(updates: widget.updates),
    };
  }

  // 窄屏路由顶栏显示的正式页名（列表行标题保持简称，两者解耦）。
  static const _pageNames = <_SettingsSection, String>{
    _SettingsSection.account: '账号',
    _SettingsSection.download: '下载设置',
    _SettingsSection.media: '媒体处理',
    _SettingsSection.playback: '播放设置',
    _SettingsSection.discovery: '搜索与发现',
    _SettingsSection.appearance: '外观',
    _SettingsSection.backup: '备份与恢复',
    _SettingsSection.developer: '开发设置',
    _SettingsSection.about: '关于',
  };

  void _open(_SettingsSection section, bool wide) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_SettingsPageState._open",
    );

    if (wide) {
      setState(() {
        AppLog.instance.trace(
          "lib/pages/settings_page.dart::_SettingsPageState._open.closure#1",
        );
        _section = section;
      });
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: '/settings/${section.name}'),
          builder: (context) {
            AppLog.instance.trace(
              "lib/pages/settings_page.dart::_SettingsPageState._open.closure#2",
            );
            // 每个设置子页拥有独立的消息容器，提示随页面一起销毁，不带到上一级。
            return ScaffoldMessenger(
              child: Scaffold(
                appBar: AppTopBar(title: _pageNames[section]!),
                body: SafeArea(child: _detail(section)),
              ),
            );
          },
        ),
      );
    }
  }

  Widget _list(bool wide) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_SettingsPageState._list",
    );
    final palette = AppPalette.of(context);
    final settings = widget.runtime.player.effectiveSettings;
    final account = widget.runtime.accounts.primaryAccountId;
    final speed = settings.speed == settings.speed.roundToDouble()
        ? settings.speed.toStringAsFixed(1)
        : settings.speed.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
    final brightness = switch (widget.appearance.themeMode) {
      ThemeMode.light => '浅色',
      ThemeMode.dark => widget.appearance.oledBlack ? 'OLED 纯黑' : '深色',
      ThemeMode.system => '跟随系统',
    };
    // v7 第15屏：九组、三块分区，每行一句副标题 + 行尾当前值。
    Widget group(List<Widget> rows) {
      return Container(
        decoration: BoxDecoration(
          color: palette.raised,
          border: Border.all(color: palette.hairline),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0)
                Divider(height: 1, thickness: 1, color: palette.hairline),
              rows[i],
            ],
          ],
        ),
      );
    }

    Widget block(String label) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            letterSpacing: .7,
            color: palette.textFaint,
          ),
        ),
      );
    }

    Widget row(int index, {required String subtitle, String value = ''}) {
      final item = _items[index];
      return _SettingsRow(
        icon: item.icon,
        label: item.title,
        subtitle: subtitle,
        value: value,
        selected: wide && item.section == _section,
        showChevron: !wide,
        onTap: () {
          AppLog.instance.trace(
            "lib/pages/settings_page.dart::_SettingsPageState._list.closure#1",
          );
          _open(item.section, wide);
        },
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppMetric.pageHorizontal,
        8,
        AppMetric.pageHorizontal,
        AppMetric.dockClearance,
      ),
      children: [
        block('内容与播放'),
        group([
          row(
            0,
            subtitle: '多账号、听时、登录方式',
            value: account == null ? '未登录' : '已登录',
          ),
          row(1, subtitle: '目录、并发、音质、电池优化'),
          row(
            3,
            subtitle: '倍速、跳过片头片尾、同步',
            value: '$speed× · ${_loopLabel(settings.loopMode)}',
          ),
          row(2, subtitle: '转码格式、码率、标签', value: _mediaSummary()),
        ]),
        block('界面'),
        group([
          row(
            4,
            subtitle: '热搜、推荐偏好',
            value: widget.runtime.showHotWords ? '显示热搜' : '已隐藏',
          ),
          row(5, subtitle: '主题、主题色、字号', value: '$brightness · 朱砂'),
        ]),
        block('数据'),
        group([
          row(6, subtitle: '导出账号与听到哪，可恢复'),
          row(7, subtitle: '运行日志、错误报告', value: '普通'),
          row(8, subtitle: '版本与检查更新'),
        ]),
      ],
    );
  }

  String _mediaSummary() {
    final settings = widget.runtime.storage.state['settings'];
    if (settings is Map && settings['media'] is Map) {
      final media = settings['media'] as Map;
      final format = media['format'];
      if (format is String && format != 'original') {
        final bitrate = media['bitrateKbps'];
        final suffix = bitrate is int ? ' $bitrate kbps' : '';
        return '${format.toUpperCase()}$suffix';
      }
    }
    return '原格式';
  }

  String _loopLabel(String mode) {
    return switch (mode) {
      'single' => '单集循环',
      'all' => '列表循环',
      'shuffle' => '随机播放',
      _ => '顺序播放',
    };
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_SettingsPageState.build",
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/settings_page.dart::_SettingsPageState.build.closure#1",
        );

        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (constraints.maxWidth < 840 ||
            constraints.maxWidth < 240 + 560 * textScale) {
          return _list(false);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 240, child: _list(true)),
            VerticalDivider(width: 1, color: AppPalette.of(context).hairline),
            Expanded(child: _detail(_section, embedded: true)),
          ],
        );
      },
    );
  }
}

class _DiscoverySettings extends StatefulWidget {
  const _DiscoverySettings({required this.runtime});

  final AppRuntime runtime;

  @override
  State<_DiscoverySettings> createState() {
    AppLog.instance.trace(
      'lib/pages/settings_page.dart::_DiscoverySettings.createState',
    );
    return _DiscoverySettingsState();
  }
}

class _DiscoverySettingsState extends State<_DiscoverySettings> {
  bool _saving = false;
  String? _error;
  bool? _draft;

  Future<void> _save(bool value) {
    AppLog.instance.trace(
      'lib/pages/settings_page.dart::_DiscoverySettingsState._save',
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1',
      );
      if (_saving) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1.closure#1',
        );
        _saving = true;
        _draft = value;
        _error = null;
      });
      try {
        await widget.runtime.setShowHotWords(value);
      } catch (error, stack) {
        if (!(error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) &&
            !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'settings',
            'Saving discovery preference failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1.closure#2',
            );
            _error = '设置保存失败，原设置已保留';
          });
        }
      } finally {
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1.closure#3',
            );
            _saving = false;
            _draft = null;
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/settings_page.dart::_DiscoverySettingsState.build',
    );
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          'lib/pages/settings_page.dart::_DiscoverySettingsState.build.closure#1',
        );
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: ListView(
              padding: EdgeInsets.symmetric(
                horizontal: AppMetric.pageHorizontal,
                vertical: MediaQuery.sizeOf(context).width < 700 ? 12 : 24,
              ),
              children: [
                SwitchListTile.adaptive(
                  key: const ValueKey('showHotWords'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('显示热搜'),
                  value: _draft ?? widget.runtime.showHotWords,
                  onChanged: _saving ? null : _save,
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AppearanceSettings extends StatefulWidget {
  const _AppearanceSettings({required this.appearance, required this.runtime});

  final AppAppearance appearance;
  final AppRuntime runtime;

  @override
  State<_AppearanceSettings> createState() {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettings.createState",
    );
    return _AppearanceSettingsState();
  }
}

class _AppearanceSettingsState extends State<_AppearanceSettings> {
  bool _editingColor = false;
  AppAppearance get appearance {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettingsState.appearance.get",
    );
    return widget.appearance;
  }

  AppRuntime get runtime {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettingsState.runtime.get",
    );
    return widget.runtime;
  }

  static const _colors = [
    (label: '松绿', color: Color(AppAppearance.defaultSeedColor)),
    (label: '浅红', color: Color(0xFFE57373)),
    (label: '青绿', color: Color(0xFF006A67)),
    (label: '蓝色', color: Color(0xFF295EA6)),
    (label: '紫色', color: Color(0xFF7054A2)),
    (label: '橙色', color: Color(0xFF9C4324)),
    (label: '粉色', color: Color(0xFF994568)),
  ];

  Widget _choiceChip(
    AppPalette palette, {
    Key? key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Widget? avatar,
  }) {
    return ChoiceChip(
      key: key,
      showCheckmark: false,
      avatar: avatar,
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      selected: selected,
      selectedColor: palette.accentSoft,
      backgroundColor: palette.raised,
      disabledColor: palette.raised,
      side: BorderSide(
        color: selected ? palette.accent : palette.hairlineStrong,
        width: selected ? 1.4 : 1,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        color: selected ? palette.accent : palette.textSecondary,
      ),
      onSelected: (_) => onTap(),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettingsState.build",
    );

    return ListenableBuilder(
      listenable: appearance,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1",
        );
        final palette = AppPalette.of(context);
        final wide = MediaQuery.sizeOf(context).width >= 840;
        return ListView(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetric.pageHorizontal,
            vertical: 16,
          ),
          children: [
            if (wide) ...[
              Text('外观', style: AppType.pageTitle(palette)),
              const SizedBox(height: 16),
            ],
            if (appearance.error != null)
              Text(
                appearance.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 24),
            _SettingsGroup(
              title: '主题',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in const [
                        (label: '跟随系统', mode: ThemeMode.system),
                        (label: '浅色', mode: ThemeMode.light),
                        (label: '深色', mode: ThemeMode.dark),
                      ])
                        _choiceChip(
                          palette,
                          label: option.label,
                          selected: appearance.themeMode == option.mode,
                          onTap: () {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#1",
                            );
                            appearance.themeMode = option.mode;
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('OLED 纯黑'),
                    subtitle: const Text('仅深色主题生效，主背景使用纯黑色'),
                    value: appearance.oledBlack,
                    onChanged: (value) {
                      AppLog.instance.trace(
                        "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#2",
                      );
                      appearance.oledBlack = value;
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _SettingsGroup(
              title: '主题色',
              child: AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in _colors)
                          _choiceChip(
                            palette,
                            label: option.label,
                            avatar: CircleAvatar(
                              backgroundColor: option.color,
                              radius: 8,
                            ),
                            selected: appearance.seedColor == option.color,
                            onTap: () {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#3",
                              );

                              setState(() {
                                AppLog.instance.trace(
                                  "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#3.closure#1",
                                );
                                _editingColor = false;
                              });
                              appearance.seedColor = option.color;
                            },
                          ),
                        _choiceChip(
                          palette,
                          key: const ValueKey('customThemeColor'),
                          avatar: Icon(
                            Icons.colorize_outlined,
                            size: 18,
                            color:
                                (_editingColor ||
                                    !_colors.any((option) {
                                      AppLog.instance.trace(
                                        "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#4",
                                      );
                                      return option.color ==
                                          appearance.seedColor;
                                    }))
                                ? palette.accent
                                : palette.textSecondary,
                          ),
                          label: '自定义',
                          selected:
                              _editingColor ||
                              !_colors.any((option) {
                                AppLog.instance.trace(
                                  "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#4",
                                );
                                return option.color == appearance.seedColor;
                              }),
                          onTap: () {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#5",
                            );

                            setState(() {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#5.closure#1",
                              );
                              _editingColor = !_editingColor;
                            });
                          },
                        ),
                      ],
                    ),
                    if (_editingColor)
                      Padding(
                        padding: const EdgeInsets.only(top: 20),
                        child: ThemeColorEditor(
                          initialColor: appearance.seedColor,
                          oledBlack: appearance.oledBlack,
                          onCancel: () {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#6",
                            );
                            setState(() {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#6.closure#1",
                              );
                              _editingColor = false;
                            });
                          },
                          onApply: (color) {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#7",
                            );

                            appearance.seedColor = color;
                            setState(() {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#7.closure#1",
                              );
                              _editingColor = false;
                            });
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            _SettingsGroup(
              title: '字号 ${(appearance.textScale * 100).round()}%',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Slider(
                    label: '${(appearance.textScale * 100).round()}%',
                    semanticFormatterCallback: (value) {
                      AppLog.instance.trace(
                        "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#8",
                      );
                      return '字号 ${(value * 100).round()}%';
                    },
                    min: 0.8,
                    max: 1.5,
                    divisions: 14,
                    value: appearance.textScale,
                    onChanged: (value) {
                      AppLog.instance.trace(
                        "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#9",
                      );
                      appearance.textScale = value;
                    },
                  ),
                  const Text('文字预览 0123456789'),
                  const SizedBox(height: 8),
                  const Text('在系统字号基础上调整，仍保留系统无障碍文字缩放。'),
                ],
              ),
            ),
            if (Platform.isWindows) ...[
              const SizedBox(height: 24),
              _SettingsGroup(
                title: '窗口',
                child: WindowClosePreference(runtime: runtime),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// One settings group: a 14/w600 heading followed by its rows.
///
/// Groups carry no card, no border and no elevation; whitespace alone separates
/// them, so the page reads as a single list instead of a stack of panels.
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/settings_page.dart::_SettingsGroup.build");

    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.sectionTitle(palette),
        ),
        const SizedBox(height: AppMetric.titleToContent),
        child,
      ],
    );
  }
}

/// v7 `.kv`：50dp 行，26×26 圆角图标底，12.5/500 标题 + 9.5 副标题，
/// 行尾 11/ink3 当前值。九组总览里“当前值不进二级就能看到”靠的就是这一列。
class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.label,
    this.subtitle,
    this.value,
    this.icon,
    this.selected = false,
    this.showChevron = true,
    this.onTap,
  });

  final String label;
  final String? subtitle;
  final String? value;
  final IconData? icon;
  final bool selected;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/settings_page.dart::_SettingsRow.build");

    final palette = AppPalette.of(context);
    final icon = this.icon;
    final onTap = this.onTap;
    final subtitle = this.subtitle;
    final value = this.value;
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: Material(
        color: selected ? palette.accentSoft : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: palette.sunken,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        icon,
                        size: 15,
                        color: selected
                            ? palette.accent
                            : palette.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 11),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.3,
                            fontWeight: FontWeight.w500,
                            color: selected
                                ? palette.accent
                                : palette.textPrimary,
                          ),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.5,
                                height: 1.55,
                                color: palette.textFaint,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (value != null && value.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 132),
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          color: palette.textFaint,
                        ),
                      ),
                    ),
                  if (showChevron)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: palette.textFaint,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AboutSettings extends StatelessWidget {
  const _AboutSettings({required this.updates});

  final UpdateService updates;

  /// 更新下载渠道选择：镜像仅加速安装包下载，检查更新始终直连 GitHub。
  Future<void> _showUpdateSourceDialog(
    BuildContext context,
    UpdateService updates,
  ) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AboutSettings._showUpdateSourceDialog",
    );
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('选择下载渠道'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              '镜像仅加速安装包下载；检查更新始终直连 GitHub。下载失败时会自动尝试其他渠道。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: AppPalette.of(context).textSecondary,
              ),
            ),
          ),
          RadioGroup<UpdateDownloadChannel>(
            groupValue: updates.downloadChannel,
            onChanged: (value) {
              AppLog.instance.trace(
                "lib/pages/settings_page.dart::_AboutSettings._showUpdateSourceDialog.closure#2",
              );
              if (value != null) unawaited(updates.setDownloadChannel(value));
              Navigator.pop(dialogContext);
            },
            child: Column(
              children: [
                for (final channel in UpdateDownloadChannel.values)
                  RadioListTile<UpdateDownloadChannel>(
                    value: channel,
                    title: Text(channel.label),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openContact(BuildContext context, String url) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AboutSettings._openContact",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/settings_page.dart::_AboutSettings._openContact.closure#1",
      );

      try {
        if (!await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        )) {
          throw const FormatException('无法打开链接');
        }
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'settings',
            'Opening contact link failed',
            error: error,
            stackTrace: stack,
            promptUser: false,
          );
        }
        if (context.mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('无法打开浏览器，请复制链接')));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/settings_page.dart::_AboutSettings.build");

    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/settings_page.dart::_AboutSettings.build.closure#1",
        );
        final palette = AppPalette.of(context);
        return ListView(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetric.pageHorizontal,
            vertical: 16,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 22, 0, 16),
              child: Column(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'assets/branding/logo.png',
                      width: 76,
                      height: 76,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '喜牛拉雅',
                    style: TextStyle(
                      fontSize: 21,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      letterSpacing: .4,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    updates.versionLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 9,
                      height: 1.4,
                      color: palette.textFaint,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '把想听的声音，留在耳朵边',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.5,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _SettingsGroup(
              title: '应用更新',
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.update_outlined),
                    title: const Text('版本更新'),
                    subtitle: const Text(
                      '启动时自动检查更新，不会自动下载或安装',
                    ),
                    trailing: Switch.adaptive(
                      value: updates.autoCheck,
                      onChanged: updates.setAutoCheck,
                    ),
                    onTap: () => updates.setAutoCheck(!updates.autoCheck),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cloud_download_outlined),
                    title: const Text('更新源'),
                    subtitle: Text(updates.downloadChannel.label),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _showUpdateSourceDialog(context, updates),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.system_update_outlined),
                    title: Text(updates.checking ? '正在检查更新…' : '检查更新'),
                    subtitle: Text(updates.message ?? '手动检查不受忽略版本限制'),
                    trailing: updates.checking
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: updates.checking
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#2",
                            );
                            updates.check(context, manual: true);
                          },
                  ),
                  if (updates.ignoredVersion != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.notifications_paused_outlined),
                      title: const Text('已忽略的版本'),
                      subtitle: Text(
                        '${updates.ignoredVersion}，不再自动提醒该版本',
                      ),
                      trailing: TextButton(
                        onPressed: updates.clearIgnoredVersion,
                        child: const Text('恢复提醒'),
                      ),
                    ),
                  if (updates.error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        updates.error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _SettingsGroup(
              title: '联系与项目',
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const AppIcon('i-github'),
                    title: const Text('GitHub'),
                    subtitle: const SelectableText(
                      'https://github.com/lldxwn/xiniulaya',
                    ),
                    trailing: IconButton(
                      tooltip: '打开 GitHub',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () {
                        AppLog.instance.trace(
                          "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#5",
                        );
                        _openContact(
                          context,
                          'https://github.com/lldxwn/xiniulaya',
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _SettingsGroup(
              title: '开源声明',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const AppIcon('i-code'),
                    title: const Text('PiliPlus'),
                    subtitle: const Text('界面与 Windows 窗口改编来源 · GNU GPL v3'),
                    trailing: IconButton(
                      tooltip: '打开 PiliPlus 仓库',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () {
                        AppLog.instance.trace(
                          "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#8",
                        );
                        _openContact(
                          context,
                          'https://github.com/bggRGjQaUbCoE/PiliPlus',
                        );
                      },
                    ),
                  ),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: AppIcon('i-code'),
                    title: Text('XIAOYA Nano'),
                    subtitle: Text('原喜马拉雅组件来源 · AGPL-3.0-or-later'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '应用与第三方许可证见“查看许可”；对应源码和构建来源见项目仓库，桌面包另附 LICENSE、NOTICE 和 licenses。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.6,
                      color: palette.textFaint,
                    ),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              icon: const Icon(Icons.description_outlined),
              label: const Text('查看许可'),
              onPressed: () {
                AppLog.instance.trace(
                  "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#6",
                );
                showLicensePage(
                  context: context,
                  applicationName: '喜牛拉雅',
                  applicationVersion: updates.packageInfo?.version,
                );
              },
            ),
            TextButton.icon(
              icon: const Icon(Icons.folder_open),
              label: const Text('许可与来源'),
              onPressed: () {
                AppLog.instance.trace(
                  "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#7",
                );
                AppLog.instance.runWithErrorScope(() async {
                  AppLog.instance.trace(
                    "lib/pages/settings_page.dart::_AboutSettings.build.closure#1.closure#7.closure#1",
                  );

                  try {
                    if (Platform.isAndroid) {
                      final version = updates.packageInfo?.version;
                      final ref = version == null ? 'main' : 'v$version';
                      if (!await launchUrl(
                        Uri.https(
                          'github.com',
                          '/lldxwn/xiniulaya/tree/$ref/licenses/android',
                        ),
                        mode: LaunchMode.externalApplication,
                      )) {
                        throw const FormatException('无法打开来源页面');
                      }
                      return;
                    }
                    final root = p.dirname(Platform.resolvedExecutable);
                    final opener = Platform.isWindows
                        ? 'explorer.exe'
                        : Platform.isMacOS
                        ? 'open'
                        : 'xdg-open';
                    await Process.start(opener, [root], runInShell: false);
                  } catch (error, stack) {
                    if (!AppLog.instance.errorWasRecorded(error)) {
                      AppLog.instance.write(
                        AppLogLevel.warning,
                        'settings',
                        'Opening licenses failed',
                        error: error,
                        stackTrace: stack,
                        promptUser: false,
                      );
                    }
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('无法打开许可与来源，请查看项目仓库中的 licenses 目录'),
                        ),
                      );
                  }
                });
              },
            ),
          ],
        );
      },
    );
  }
}
