import 'dart:async';

import 'package:flutter/material.dart';

import '../common/widgets/app_scrollbar.dart';
import '../api/xmly_experience.dart';
import '../api/xmly_client.dart';
import '../common/theme.dart';
import '../common/widgets/app_empty_state.dart';
import '../common/widgets/app_segmented_tabs.dart';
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
    super.key,
  });
  final AppRuntime runtime;
  final TrackDownload onDownload;
  final AlbumPlayback onPlayAlbum;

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
          return Scaffold(
            appBar: AppTopBar(title: '搜索'),
            body: DiscoveryPage(
              runtime: widget.runtime,
              onDownload: widget.onDownload,
              onPlayAlbum: widget.onPlayAlbum,
            ),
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
        ValueListenableBuilder<double>(
          valueListenable: _sectionProgress,
          builder: (context, progress, _) {
            AppLog.instance.trace(
              'lib/pages/home_page.dart::_HomePageState.build.closure#1',
            );
            return AppSegmentedTabs(
              key: const ValueKey('discoverySections'),
              labels: const ['推荐', '分类', '排行'],
              progress: progress,
              selected: _section,
              onSelected: _openSection,
            );
          },
        ),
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
  Widget _channelSwitcher() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomePageState._channelSwitcher',
    );
    final tabsCurrent = _tabsPageId == _pageId;
    final channelCount = _channels.length;
    final tabCount = tabsCurrent ? _tabs.length : 0;
    if (channelCount <= 1 && tabCount <= 1) return const SizedBox.shrink();
    HomeChannel? channel;
    for (final item in _channels) {
      if (item.pageId == _pageId) {
        channel = item;
        break;
      }
    }
    HomeTab? tab;
    if (tabsCurrent) {
      for (final item in _tabs) {
        if (item.tabId == _tabId) {
          tab = item;
          break;
        }
      }
    }
    final palette = AppPalette.of(context);
    final title = channel?.title;
    final label = title == null
        ? tab?.title ?? ''
        : tab == null
        ? title
        : '$title · ${tab.title}';
    if (label.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      key: const ValueKey('homeChannelFilter'),
      tooltip: '切换频道',
      position: PopupMenuPosition.under,
      onSelected: _selectFilter,
      itemBuilder: (context) {
        AppLog.instance.trace(
          'lib/pages/home_page.dart::_HomePageState._channelSwitcher.closure#1',
        );
        return <PopupMenuEntry<String>>[
          if (channelCount > 1)
            for (final item in _channels)
              CheckedPopupMenuItem<String>(
                value: 'channel:${item.pageId}',
                checked: item.pageId == _pageId,
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          if (channelCount > 1 && tabCount > 1) const PopupMenuDivider(),
          if (tabCount > 1)
            for (final item in _tabs)
              CheckedPopupMenuItem<String>(
                value: 'tab:${item.tabId}',
                checked: item.tabId == _tabId,
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
        ];
      },
      icon: Icon(
        Icons.swap_horiz_rounded,
        size: 21,
        color: palette.textSecondary,
      ),
    );
  }

  /// Applies a [PopupMenuButton] value from [_channelSwitcher].
  void _selectFilter(String value) {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomePageState._selectFilter',
    );
    if (value.startsWith('channel:')) {
      final pageId = int.tryParse(value.substring('channel:'.length));
      if (pageId == null || pageId == _pageId) return;
      _loadHome(pageId);
      return;
    }
    if (!value.startsWith('tab:')) return;
    final pageId = _pageId;
    final tabId = int.tryParse(value.substring('tab:'.length));
    if (pageId == null || tabId == null || tabId == _tabId) return;
    if (_tabsPageId != pageId) return;
    _loadHome(pageId, tabId: tabId);
  }

  Widget _discoveryHeader() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._discoveryHeader",
    );
    return AppTopBar(
      title: '发现',
      actions: [
        _channelSwitcher(),
        IconButton(
          key: const ValueKey('homeSearch'),
          tooltip: '搜索',
          onPressed: _search,
          icon: const Icon(Icons.search_rounded, size: 21),
        ),
        IconButton(
          key: const ValueKey('homeBrowseAlbums'),
          tooltip: '全部专辑',
          onPressed: () {
            AppLog.instance.trace(
              "lib/pages/home_page.dart::_HomePageState._discoveryHeader.closure#1",
            );
            _openBrowse();
          },
          icon: const Icon(Icons.grid_view_rounded, size: 20),
        ),
      ],
    );
  }
}

class _HomeFeed extends StatefulWidget {
  const _HomeFeed({
    required this.content,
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
                      ),
                    ),
                  if (widget.content != null)
                    SliverIgnorePointer(
                      key: const ValueKey('home-content'),
                      ignoring: widget.busy,
                      sliver: SliverMainAxisGroup(
                        slivers: [
                          if (widget.content != null)
                            HomeRankingSection(
                              client: widget.client,
                              categoryId: widget.categoryId,
                              onOpenAlbum: widget.onOpenAlbum,
                            ),
                          for (final section in sections)
                            HomeAlbumSection(
                              section: section,
                              onOpenAlbum: widget.onOpenAlbum,
                              moreLabel: '全部专辑',
                              onMore: section.moreCategoryId == null
                                  ? null
                                  : () {
                                      AppLog.instance.trace(
                                        "lib/pages/home_page.dart::_HomeFeedState.build.closure#2",
                                      );
                                      return widget.onBrowse(section);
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
