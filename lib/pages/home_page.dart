import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/widgets/app_scrollbar.dart';
import '../api/xmly_experience.dart';
import '../api/xmly_client.dart';
import '../common/theme.dart';
import '../common/widgets/app_empty_state.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/app_top_bar.dart';
import '../common/widgets/content_cross_fade.dart';
import '../common/widgets/logged_network_image.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import 'catalogue_page.dart';
import 'discovery_browse_page.dart';
import 'home_album_section.dart';
import 'home_browse_page.dart';
import 'home_ranking_section.dart';
import 'home_section_page.dart';
import 'search_page.dart';

void _recordHomeError(
  String operation,
  Object error,
  StackTrace stack, {
  bool recoverable = false,
}) {
  AppLog.instance.trace("lib/pages/home_page.dart::_recordHomeError");

  final log = AppLog.instance;
  if (log.errorWasRecorded(error)) return;
  final expected =
      error is XmlyException &&
      const {
        'client_closed',
        'request_cancelled',
        'cancelled',
        'download_stopped',
        'stopped',
        'closed',
        'login_required',
        'login_expired',
        'auth_required',
        'account_changed',
        'account_mismatch',
        'missing_account',
        'confirmation_required',
        'confirmation_changed',
        'insufficient_quota',
        'usage_uncertain',
        'rate_limited',
        'queue_full',
        'catalogue_limit',
      }.contains(error.code);
  log.write(
    recoverable || expected ? AppLogLevel.warning : AppLogLevel.error,
    'home_page',
    operation,
    error: error,
    stackTrace: stack,
    promptUser: !recoverable && !expected,
  );
}

class HomePage extends StatefulWidget {
  const HomePage({
    required this.runtime,
    required this.onDownload,
    required this.onPlayAlbum,
    this.onOpenPlayer,
    super.key,
  });
  final AppRuntime runtime;
  final TrackDownload onDownload;
  final AlbumPlayback onPlayAlbum;
  final VoidCallback? onOpenPlayer;

  @override
  State<HomePage> createState() {
    AppLog.instance.trace("lib/pages/home_page.dart::HomePage.createState");
    return _HomePageState();
  }
}

class _HomePageState extends State<HomePage> {
  Duration get _motionDuration {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._motionDuration.get",
    );
    return MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
  }

  Timer? _loadingDelay;
  bool _showLoading = false;
  List<HomeChannel> _channels = const [];
  List<HomeTab> _tabs = const [];
  int? _tabsPageId;
  int? _tabId;
  HomeContent? _content;
  int? _pageId;
  int _generation = 0;
  bool _busy = true;
  String? _error;
  late String _identity;
  int _section = 0;
  final Set<int> _visitedSections = {0};
  final _pager = PageController();
  final _sectionProgress = ValueNotifier<double>(0);

  @override
  void initState() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState.initState");

    super.initState();
    _identity = widget.runtime.client.cacheIdentity;
    widget.runtime.addListener(_accountChanged);
    _pager.addListener(_pagerMoved);
    _loadChannels(reset: true);
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) {
      oldWidget.runtime.removeListener(_accountChanged);
      widget.runtime.addListener(_accountChanged);
      _identity = widget.runtime.client.cacheIdentity;
      _loadChannels(reset: true);
    }
  }

  void _pagerMoved() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._pagerMoved",
    );
    if (!_pager.hasClients) return;
    _sectionProgress.value = _pager.page ?? _section.toDouble();
  }

  void _openSection(int index) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._openSection",
    );
    if (index == _section) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._openSection.closure#1",
      );
      _section = index;
      _visitedSections.add(index);
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _pager.jumpToPage(index);
      return;
    }
    _pager.animateToPage(
      index,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _sectionSwiped(int index) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._sectionSwiped",
    );
    if (_section == index) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._sectionSwiped.closure#1",
      );
      _section = index;
      _visitedSections.add(index);
    });
  }

  void _accountChanged() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._accountChanged",
    );

    final identity = widget.runtime.client.cacheIdentity;
    if (identity == _identity) return;
    _identity = identity;
    _loadChannels(reset: true);
  }

  bool _current(int generation, String identity) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState._current");
    return mounted &&
        generation == _generation &&
        identity == widget.runtime.client.cacheIdentity;
  }

  void _startLoading(int generation, String identity) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._startLoading",
    );

    _loadingDelay?.cancel();
    _showLoading = false;
    _loadingDelay = Timer(const Duration(milliseconds: 240), () {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._startLoading.closure#1",
      );

      if (_current(generation, identity) && _busy) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._startLoading.closure#1.closure#1",
          );
          _showLoading = true;
        });
      }
    });
  }

  void _stopLoading() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._stopLoading",
    );

    _loadingDelay?.cancel();
    _showLoading = false;
    _busy = false;
  }

  Future<void> _loadChannels({bool reset = false}) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._loadChannels",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1",
      );

      final generation = ++_generation;
      final client = widget.runtime.client;
      final identity = client.cacheIdentity;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
        if (reset) {
          _content = null;
          _channels = const [];
          _tabs = const [];
          _tabsPageId = null;
          _pageId = null;
          _tabId = null;
        }
      });
      _startLoading(generation, identity);
      try {
        final api = XmlyExperience(client);
        final channels = await api.channels();
        if (!_current(generation, identity)) return;
        if (channels.isEmpty)
          throw const XmlyException('empty_channels', '暂时没有可用频道');
        final selected =
            channels.any((channel) {
              AppLog.instance.trace(
                "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1.closure#2",
              );
              return channel.pageId == _pageId;
            })
            ? _pageId!
            : channels.first.pageId;
        final selectedTab = selected == _pageId ? _tabId : null;
        setState(() {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1.closure#3",
          );

          _channels = channels;
          _pageId = selected;
          _tabId = selectedTab;
        });
        await _fetchHome(
          api,
          selected,
          generation,
          identity,
          tabId: selectedTab,
        );
      } catch (error, stack) {
        _recordHomeError('Home channels load failed', error, stack);
        if (_current(generation, identity)) _loadFailed(error);
      }
    });
  }

  Future<void> _loadHome(int pageId, {int? tabId}) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState._loadHome");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._loadHome.closure#1",
      );

      final generation = ++_generation;
      final client = widget.runtime.client;
      final identity = client.cacheIdentity;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._loadHome.closure#1.closure#1",
        );

        if (_pageId != pageId || _tabId != tabId) _content = null;
        _pageId = pageId;
        _tabId = tabId;
        _busy = true;
        _error = null;
      });
      _startLoading(generation, identity);
      try {
        await _fetchHome(
          XmlyExperience(client),
          pageId,
          generation,
          identity,
          tabId: tabId,
        );
      } catch (error, stack) {
        _recordHomeError('Home content load failed', error, stack);
        if (_current(generation, identity)) _loadFailed(error);
      }
    });
  }

  void _loadFailed(Object error) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._loadFailed",
    );
    setState(() {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._loadFailed.closure#1",
      );

      _error = _safeError(error);
      _stopLoading();
      if (_tabsPageId != _pageId) {
        _tabs = const [];
        _tabsPageId = null;
      }
    });
  }

  Future<void> _fetchHome(
    XmlyExperience api,
    int pageId,
    int generation,
    String identity, {
    int? tabId,
  }) async {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._fetchHome",
    );

    var content = await api.home(pageId, tabId: tabId);
    if (!_current(generation, identity)) return;
    var tabs = content.tabs;
    var selectedTab = tabId;
    if (tabs.isNotEmpty && selectedTab == null) {
      selectedTab = tabs.first.tabId;
      content = await api.home(pageId, tabId: selectedTab);
      if (!_current(generation, identity)) return;
    }
    if (content.tabs.isNotEmpty) {
      tabs = content.tabs;
    } else if (tabs.isEmpty && tabId != null && _tabsPageId == pageId) {
      tabs = _tabs;
    }
    final covers = content.sections
        .expand((section) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#1",
          );
          return section.albums;
        })
        .map((album) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#2",
          );
          return album.coverUrl;
        })
        .whereType<Uri>()
        // Eight covers are enough to hide the first frame pop; more delays it.
        .take(8);
    await Future.wait([
      for (final uri in covers)
        precacheImage(
          LoggedNetworkImage(uri.toString()),
          context,
          onError: (_, _) {
            AppLog.instance.trace(
              "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#3",
            );
          },
        ),
    ]).timeout(
      const Duration(milliseconds: 180),
      onTimeout: () {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#4",
        );
        return [];
      },
    );
    if (!_current(generation, identity)) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#5",
      );

      // Keep the controls and their content in the same loaded snapshot.
      _tabs = tabs;
      _tabsPageId = pageId;
      _tabId = selectedTab;
      _content = content;
      _stopLoading();
    });
  }

  void _search() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState._search");
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._search.closure#1",
          );
          return GlobalSearchPage(
            runtime: widget.runtime,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          );
        },
      ),
    );
  }

  void _openBrowse([int? categoryId]) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._openBrowse",
    );

    final current = _channels.where((channel) {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._openBrowse.closure#1",
      );
      return channel.pageId == _pageId;
    }).firstOrNull;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._openBrowse.closure#2",
          );
          return HomeBrowsePage(
            runtime: widget.runtime,
            categoryId: categoryId ?? current?.categoryId ?? 0,
            onOpenAlbum: _openAlbum,
          );
        },
      ),
    );
  }

  void _openAlbum(Album album) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._openAlbum",
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._openAlbum.closure#1",
          );
          return AlbumPageView(
            runtime: widget.runtime,
            albumId: album.id,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState.dispose");

    _generation++;
    widget.runtime.removeListener(_accountChanged);
    _loadingDelay?.cancel();
    _pager.dispose();
    _sectionProgress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState.build");

    return Column(
      children: [
        _discoveryHeader(),
        _sectionTabs(),
        Expanded(
          child: PageView(
            key: const ValueKey('discoverySectionsPager'),
            controller: _pager,
            onPageChanged: _sectionSwiped,
            children: [
              _recommendations(),
              _KeepAlivePage(
                child: DiscoveryCategoriesView(
                  runtime: widget.runtime,
                  onDownload: widget.onDownload,
                  onPlayAlbum: widget.onPlayAlbum,
                ),
              ),
              _KeepAlivePage(
                child: DiscoveryRankingView(
                  runtime: widget.runtime,
                  onDownload: widget.onDownload,
                  onPlayAlbum: widget.onPlayAlbum,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _recommendations() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomePageState._recommendations',
    );

    // Channel and channel-internal tab switching live in the menu next to the
    // section tabs, so the feed keeps the whole screen below 84dp of chrome.
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetric.pageHorizontal,
          ),
          child: SizedBox(
            height: 2,
            child: AnimatedOpacity(
              opacity: _showLoading ? 1 : 0,
              duration: _motionDuration,
              child: TickerMode(
                enabled: _showLoading,
                child: const LinearProgressIndicator(semanticsLabel: '正在加载频道'),
              ),
            ),
          ),
        ),
        Expanded(
          child: ContentCrossFade(
            key: ValueKey(_identity),
            child: _HomeFeed(
              key: ObjectKey(_content ?? _error ?? 'initial-home'),
              content: _content,
              runtime: widget.runtime,
              onOpenPlayer: widget.onOpenPlayer,
              client: widget.runtime.client,
              categoryId:
                  _channels
                      .where((channel) {
                        AppLog.instance.trace(
                          "lib/pages/home_page.dart::_HomePageState._recommendations.closure#1",
                        );

                        return channel.pageId == _pageId;
                      })
                      .firstOrNull
                      ?.categoryId ??
                  0,
              busy: _busy,
              error: _error,
              horizontal: AppMetric.pageHorizontal,
              onRefresh: _loadChannels,
              onOpenAlbum: _busy ? null : _openAlbum,
              onBrowse: (section) {
                AppLog.instance.trace(
                  "lib/pages/home_page.dart::_HomePageState._recommendations.closure#2",
                );

                return _openBrowse(section.moreCategoryId);
              },
              onRetry: _busy
                  ? null
                  : _pageId == null || _channels.isEmpty
                  ? _loadChannels
                  : () {
                      AppLog.instance.trace(
                        "lib/pages/home_page.dart::_HomePageState._recommendations.closure#3",
                      );
                      _loadHome(_pageId!, tabId: _tabId);
                    },
            ),
          ),
        ),
      ],
    );
  }

  /// Channel menu in the 44dp top bar.
  ///
  /// It used to trail the section tabs, which forced the three tabs to share
  /// width with a 108dp label. Moving it up keeps 推荐 / 分类 / 排行 exactly
  /// equal and leaves the whole 84dp header for content.
  /// v7 第04屏频道条：15px 文字、当前 600 墨色 + 18×2 朱砂下划线，
  /// 右侧「切换频道 ⌄」10px。
  Widget _sectionTabs() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomePageState._sectionTabs',
    );
    final palette = AppPalette.of(context);
    const labels = ['推荐', '分类', '排行'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          for (var i = 0; i < labels.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openSection(i),
              child: Padding(
                padding: EdgeInsets.only(
                  right: i == labels.length - 1 ? 0 : 18,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: i == _section
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: i == _section
                            ? palette.textPrimary
                            : palette.textFaint,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      width: 18,
                      height: 2,
                      decoration: BoxDecoration(
                        color: i == _section
                            ? palette.accent
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const Spacer(),
          if (_section == 0 && _channels.length > 1)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _channelMenu,
              child: Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '切换频道',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.2,
                        color: palette.textFaint,
                      ),
                    ),
                    const SizedBox(width: 3),
                    AppIcon('i-down', size: 14, color: palette.textFaint),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// v7 第04屏频道条右侧的「切换频道」：列出真实频道，选中即换内容。
  void _channelMenu() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._channelMenu",
    );
    final palette = AppPalette.of(context);
    showLocalPanel<void>(
      context: context,
      title: '切换频道',
      height: math.min(520, 120.0 + _channels.length * 52),
      builder: (sheetContext) => ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        itemCount: _channels.length,
        itemBuilder: (context, index) {
          final channel = _channels[index];
          final selected = channel.pageId == _pageId;
          return InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: () {
              Navigator.of(sheetContext).maybePop();
              if (selected) return;
              _loadHome(channel.pageId);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      channel.title,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: selected ? palette.accent : palette.textPrimary,
                      ),
                    ),
                  ),
                  if (selected)
                    AppIcon('i-check', size: 16, color: palette.accent),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _discoveryHeader() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._discoveryHeader",
    );
    final palette = AppPalette.of(context);
    // v7 第04屏 nav：左侧品牌「喜牛拉雅」16/600 + 右侧两个 38×38 iconbtn。
    return AppTopBar(
      title: '喜牛拉雅',
      actions: [
        IconButton(
          key: const ValueKey('homeSearch'),
          tooltip: '搜索',
          onPressed: _search,
          icon: AppIcon('i-search', size: 20, color: palette.textPrimary),
        ),
        IconButton(
          key: const ValueKey('homeNotifications'),
          tooltip: '通知',
          onPressed: () {
            AppLog.instance.trace(
              "lib/pages/home_page.dart::_HomePageState._discoveryHeader.closure#1",
            );
            showLocalPanel<void>(
              context: context,
              title: '通知',
              height: 420,
              builder: (_) => Center(
                child: Text(
                  '暂无新通知',
                  style: TextStyle(fontSize: 12.5, color: palette.textFaint),
                ),
              ),
            );
          },
          icon: AppIcon('i-bell', size: 20, color: palette.textPrimary),
        ),
      ],
    );
  }
}

class _HomeFeed extends StatefulWidget {
  const _HomeFeed({
    required this.content,
    required this.runtime,
    required this.onOpenPlayer,
    required this.client,
    required this.categoryId,
    required this.busy,
    required this.error,
    required this.horizontal,
    required this.onRefresh,
    required this.onOpenAlbum,
    required this.onBrowse,
    required this.onRetry,
    super.key,
  });

  final HomeContent? content;
  final AppRuntime runtime;
  final VoidCallback? onOpenPlayer;
  final XmlyClient client;
  final int categoryId;
  final bool busy;
  final String? error;
  final double horizontal;
  final Future<void> Function() onRefresh;
  final ValueChanged<Album>? onOpenAlbum;
  final ValueChanged<HomeSection> onBrowse;
  final VoidCallback? onRetry;

  @override
  State<_HomeFeed> createState() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomeFeed.createState");
    return _HomeFeedState();
  }
}

class _HomeFeedState extends State<_HomeFeed> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomeFeedState.dispose");

    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomeFeedState.build");

    final palette = AppPalette.of(context);
    final sections =
        widget.content?.sections.where((section) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomeFeedState.build.closure#1",
          );

          return !section.isRanking;
        }).toList() ??
        const <HomeSection>[];
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: AppScrollbar(
        controller: _scroll,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                widget.horizontal,
                0,
                widget.horizontal,
                AppMetric.dockClearance,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (widget.error != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Container(
                          constraints: const BoxConstraints(
                            minHeight: AppMetric.touchTarget,
                          ),
                          padding: const EdgeInsets.only(left: 12, right: 4),
                          decoration: BoxDecoration(
                            color: palette.sunken,
                            borderRadius: BorderRadius.circular(
                              AppMetric.radiusRow,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.error!,
                                  style: AppType.listSubtitle(palette),
                                ),
                              ),
                              TextButton(
                                onPressed: widget.onRetry,
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (widget.error == null &&
                      !widget.busy &&
                      widget.content == null)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: AppEmptyState(
                        icon: Icons.explore_off_outlined,
                        title: '这个频道暂时没有推荐',
                        scrollable: false,
                      ),
                    ),
                  if (widget.content != null)
                    SliverIgnorePointer(
                      key: const ValueKey('home-content'),
                      ignoring: widget.busy,
                      sliver: SliverMainAxisGroup(
                        slivers: [
                          SliverToBoxAdapter(
                            child: ListenableBuilder(
                              listenable: widget.runtime,
                              builder: (context, _) => _ContinueCard(
                                runtime: widget.runtime,
                                onOpenPlayer: widget.onOpenPlayer,
                              ),
                            ),
                          ),
                          if (widget.content != null)
                            HomeRankingSection(
                              client: widget.client,
                              categoryId: widget.categoryId,
                              onOpenAlbum: widget.onOpenAlbum,
                            ),
                          for (final (index, section) in sections.indexed)
                            HomeAlbumSection(
                              section: section,
                              headingOverride: index == 0 ? '换一批' : null,
                              onOpenAlbum: widget.onOpenAlbum,
                              moreLabel: index == 0 ? '全部专辑' : '更多',
                              onMore: () {
                                AppLog.instance.trace(
                                  "lib/pages/home_page.dart::_HomeFeedState.build.closure#2",
                                );
                                if (section.moreCategoryId != null) {
                                  widget.onBrowse(section);
                                  return;
                                }
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => HomeSectionPage(
                                      section: section,
                                      onOpenAlbum: widget.onOpenAlbum ?? (_) {},
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps an off-screen discovery page alive so switching tabs does not refetch.
class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_KeepAlivePage.createState",
    );
    return _KeepAlivePageState();
  }
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_KeepAlivePageState.wantKeepAlive.get",
    );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_KeepAlivePageState.build",
    );
    super.build(context);
    return widget.child;
  }
}

String _safeError(Object error) {
  AppLog.instance.trace("lib/pages/home_page.dart::_safeError");
  return error is XmlyException ? error.message : '加载失败，请稍后重试';
}

/// v7 第03/04屏「继续收听」：只留一条，白卡 + 50 封面 + 34 播放键。
class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.runtime, this.onOpenPlayer});

  final AppRuntime runtime;
  final VoidCallback? onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final player = runtime.player;
    return StreamBuilder<void>(
      stream: player.progressChanges,
      builder: (context, _) => _buildCard(context),
    );
  }

  Widget _buildCard(BuildContext context) {
    final player = runtime.player;
    final track = player.current;
    if (track == null) return const SizedBox.shrink();
    final palette = AppPalette.of(context);
    final duration = player.duration;
    final position = player.position;
    final remaining = duration - position;
    final progress = duration > 0 ? (position / duration).clamp(0.0, 1.0) : 0.0;
    final meta = [
      if (track.artist.isNotEmpty)
        track.artist
      else if (track.album.isNotEmpty)
        track.album,
      remaining > 0 ? '剩 ${(remaining / 60).ceil()} 分钟' : '已听完',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: onOpenPlayer,
        child: Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: palette.hairline),
          ),
          child: Row(
            children: [
              AppCoverImage(
                uri: track.displayCoverUrl,
                size: 50,
                borderRadius: BorderRadius.circular(10),
                fallback: Icon(
                  Icons.album_outlined,
                  size: 20,
                  color: palette.textFaint,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      track.title.isEmpty ? '继续收听' : track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.3,
                        color: palette.textFaint,
                      ),
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3,
                        backgroundColor: palette.sunken,
                        valueColor: AlwaysStoppedAnimation(palette.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 34,
                height: 34,
                child: Material(
                  color: palette.textPrimary,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      if (player.playing) {
                        player.pause();
                      } else {
                        player.resume();
                      }
                    },
                    child: Center(
                      child: AppIcon(
                        player.playing ? 'i-pause' : 'i-play',
                        size: 14,
                        color: palette.onAccent,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
