import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/xmly_anchor.dart' show AnchorProfile;
import '../api/xmly_client.dart' show XmlyClient;
import '../api/xmly_discovery.dart';
import '../common/theme.dart';
import '../common/widgets/app_top_bar.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_tab_button.dart';
import '../common/widgets/content_paging.dart';
import '../common/widgets/local_panel.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import 'anchor_page.dart';
import 'catalogue_page.dart';

void _recordFailure(Object error, StackTrace stack) {
  AppLog.instance.trace('lib/pages/discovery_browse_page.dart::_recordFailure');
  if (AppLog.instance.errorWasRecorded(error)) return;
  AppLog.instance.write(
    error is XmlyException ? AppLogLevel.warning : AppLogLevel.error,
    'discovery_browse',
    'Discovery content load failed',
    error: error,
    stackTrace: stack,
  );
}

String _errorText(Object error) {
  AppLog.instance.trace('lib/pages/discovery_browse_page.dart::_errorText');
  return error is XmlyException ? error.message : '暂时无法加载，请稍后重试';
}

void _openAlbum(
  BuildContext context,
  AppRuntime runtime,
  Album album,
  TrackDownload? onDownload,
  AlbumPlayback? onPlayAlbum,
) {
  AppLog.instance.trace('lib/pages/discovery_browse_page.dart::_openAlbum');
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_openAlbum.closure#1',
        );
        return AlbumPageView(
          runtime: runtime,
          albumId: album.id,
          onDownload: onDownload,
          onPlayAlbum: onPlayAlbum,
        );
      },
    ),
  );
}

class _BrowseScroll extends StatelessWidget {
  const _BrowseScroll({
    required this.slivers,
    required this.onRefresh,
    this.scrollKey,
  });
  final List<Widget> slivers;
  final Future<void> Function() onRefresh;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_BrowseScroll.build',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_BrowseScroll.build.closure#1',
        );
        final edge = constraints.maxWidth < 700 ? 12.0 : 24.0;
        final inset = math.max(edge, (constraints.maxWidth - 960) / 2);
        return RefreshIndicator(
          onRefresh: onRefresh,
          child: CustomScrollView(
            key: scrollKey,
            primary: false,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  inset,
                  12,
                  inset,
                  AppMetric.dockClearance,
                ),
                sliver: SliverMainAxisGroup(slivers: slivers),
              ),
            ],
          ),
        );
      },
    );
  }
}

Widget _loading(bool busy) {
  AppLog.instance.trace('lib/pages/discovery_browse_page.dart::_loading');
  return SliverToBoxAdapter(
    child: SizedBox(
      height: 4,
      child: busy
          ? const LinearProgressIndicator(semanticsLabel: '正在加载内容')
          : null,
    ),
  );
}

Widget _notice(String text, {VoidCallback? onRetry}) {
  AppLog.instance.trace('lib/pages/discovery_browse_page.dart::_notice');
  return SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重试'),
            ),
          ],
        ],
      ),
    ),
  );
}

Widget _heading(BuildContext context, String title, {Widget? trailing}) {
  AppLog.instance.trace('lib/pages/discovery_browse_page.dart::_heading');
  return SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
          if (trailing != null) trailing,
        ],
      ),
    ),
  );
}

class DiscoveryCategoriesView extends StatefulWidget {
  const DiscoveryCategoriesView({
    required this.runtime,
    this.onDownload,
    this.onPlayAlbum,
    super.key,
  });
  final AppRuntime runtime;
  final TrackDownload? onDownload;
  final AlbumPlayback? onPlayAlbum;

  @override
  State<DiscoveryCategoriesView> createState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::DiscoveryCategoriesView.createState',
    );
    return _DiscoveryCategoriesViewState();
  }
}

class _DiscoveryCategoriesViewState extends State<DiscoveryCategoriesView> {
  List<CategoryGroup> _groups = const [];
  CategoryGroup? _group;
  DiscoveryPageResult<CategoryChannel>? _channels;
  int _generation = 0;
  Completer<void>? _cancel;
  bool _busy = false;
  String? _error;
  int _requestedPage = 1;

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.initState',
    );
    super.initState();
    _load(reloadGroups: true);
  }

  @override
  void didUpdateWidget(covariant DiscoveryCategoriesView oldWidget) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.didUpdateWidget',
    );
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) _load(reloadGroups: true);
  }

  Future<void> _load({
    bool reloadGroups = false,
    CategoryGroup? group,
    int page = 1,
  }) async {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._load',
    );
    _cancel?.complete();
    final cancel = _cancel = Completer<void>();
    final generation = ++_generation;
    final client = widget.runtime.client;
    final changedGroup = group != null && group.id != _group?.id;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._load.closure#1',
      );
      if (group != null) _group = group;
      if (changedGroup) _channels = null;
      _busy = true;
      _error = null;
      _requestedPage = page;
    });
    try {
      await client.withReadPolicy(
        () async {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._load.closure#2',
          );
          final api = XmlyDiscovery(client);
          if (reloadGroups || _groups.isEmpty) {
            final groups = await api.categoryGroups();
            if (!mounted || generation != _generation) return;
            CategoryGroup? selected;
            for (final candidate in groups) {
              if (candidate.id == _group?.id) selected = candidate;
            }
            setState(() {
              AppLog.instance.trace(
                'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._load.closure#2.closure#1',
              );
              _groups = groups;
              _group = selected ?? (groups.isEmpty ? null : groups.first);
            });
          }
          final selected = _group;
          if (selected == null) return;
          final channels = await api.categoryChannels(selected.id, page: page);
          if (!mounted || generation != _generation) return;
          setState(() {
            AppLog.instance.trace(
              'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._load.closure#2.closure#2',
            );
            _channels = channels;
          });
        },
        rateLimitRetries: 0,
        cancelled: cancel.future,
      );
    } catch (error, stack) {
      if (!mounted || generation != _generation) return;
      _recordFailure(error, stack);
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._load.closure#3',
        );
        _error = _errorText(error);
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._load.closure#4',
          );
          _busy = false;
        });
      }
    }
  }

  void _open(CategoryChannel? channel) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._open',
    );
    final group = _group;
    if (group == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState._open.closure#1',
          );
          return CategoryAlbumsPage(
            runtime: widget.runtime,
            group: group,
            channel: channel,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.dispose',
    );
    _generation++;
    _cancel?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build',
    );
    final channels = _channels;
    return _BrowseScroll(
      scrollKey: const PageStorageKey('discovery-categories'),
      onRefresh: () {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build.closure#1',
        );
        return _load(reloadGroups: true, page: channels?.page ?? 1);
      },
      slivers: [
        _loading(_busy),
        if (_groups.isNotEmpty)
          SliverToBoxAdapter(
            child: AppTabStrip(
              children: [
                for (final group in _groups)
                  AppTabButton(
                    label: group.title,
                    compact: MediaQuery.sizeOf(context).width < 420,
                    selected: group.id == _group?.id,
                    onPressed: () {
                      AppLog.instance.trace(
                        'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build.closure#2',
                      );
                      if (group.id != _group?.id) _load(group: group);
                    },
                  ),
              ],
            ),
          ),
        if (_group != null)
          _heading(
            context,
            '${_group!.title}精选',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 16,
                  color: AppPalette.of(context).accent,
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: '刷新分类',
                  onPressed: _busy
                      ? null
                      : () {
                          AppLog.instance.trace(
                            'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build.closure#3',
                          );
                          _load(page: channels?.page ?? 1);
                        },
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
        if (_error != null)
          _notice(
            _error!,
            onRetry: _busy
                ? null
                : () {
                    AppLog.instance.trace(
                      'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build.closure#5',
                    );
                    _load(reloadGroups: _groups.isEmpty, page: _requestedPage);
                  },
          ),
        if (channels != null && channels.items.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 9,
                mainAxisSpacing: 9,
                mainAxisExtent: 62,
              ),
              itemCount: channels.items.length,
              itemBuilder: (context, index) {
                AppLog.instance.trace(
                  'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build.closure#6.closure#1',
                );
                final channel = channels.items[index];
                return Material(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(11),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      AppLog.instance.trace(
                        'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build.closure#6.closure#1.closure#1',
                      );
                      _open(channel);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            channel.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                              color: AppPalette.of(context).textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '进入 ›',
                            style: TextStyle(
                              fontSize: 9,
                              height: 1.2,
                              color: AppPalette.of(context).textFaint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        if (!_busy &&
            _error == null &&
            (channels == null || channels.items.isEmpty))
          _notice('暂无内容'),
        if (channels != null)
          SliverToBoxAdapter(
            child: ContentPaging(
              page: channels.page,
              total: channels.total,
              pageSize: channels.pageSize,
              busy: _busy,
              onPage: (page) {
                AppLog.instance.trace(
                  'lib/pages/discovery_browse_page.dart::_DiscoveryCategoriesViewState.build.closure#7',
                );
                return _load(page: page);
              },
            ),
          ),
      ],
    );
  }
}

class CategoryAlbumsPage extends StatefulWidget {
  const CategoryAlbumsPage({
    required this.runtime,
    required this.group,
    this.channel,
    this.onDownload,
    this.onPlayAlbum,
    super.key,
  });
  final AppRuntime runtime;
  final CategoryGroup group;
  final CategoryChannel? channel;
  final TrackDownload? onDownload;
  final AlbumPlayback? onPlayAlbum;

  @override
  State<CategoryAlbumsPage> createState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::CategoryAlbumsPage.createState',
    );
    return _CategoryAlbumsPageState();
  }
}

class _CategoryAlbumsPageState extends State<CategoryAlbumsPage> {
  CategoryChannelInfo? _info;
  String? _infoError;
  bool _infoBusy = false;
  int _infoGeneration = 0;
  Completer<void>? _infoCancel;
  Map<int, int> _metadata = {};
  DiscoveryPageResult<Album>? _albums;
  int _sort = 1;
  int _generation = 0;
  Completer<void>? _cancel;
  bool _busy = false;
  String? _error;
  int _requestedPage = 1;

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.initState',
    );
    super.initState();
    _load();
    if (widget.channel != null && !_searchMode) _loadInfo();
  }

  /// Every sub-category page now uses keyword search results: the metadata
  /// channel list is sparse and misses many albums.
  bool get _searchMode =>
      widget.channel != null && widget.channel!.title.trim().isNotEmpty;

  Future<void> _loadInfo() async {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._loadInfo',
    );
    final channel = widget.channel;
    if (channel == null) return;
    _infoCancel?.complete();
    final cancel = _infoCancel = Completer<void>();
    final generation = ++_infoGeneration;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._loadInfo.closure#1',
      );
      _infoBusy = true;
      _infoError = null;
    });
    try {
      final client = widget.runtime.client;
      final info = await client.withReadPolicy(
        () {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._loadInfo.closure#2',
          );
          return XmlyDiscovery(client)
              .categoryInfo(channel.relationMetadataValueId);
        },
        rateLimitRetries: 0,
        cancelled: cancel.future,
      );
      if (!mounted || generation != _infoGeneration) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._loadInfo.closure#3',
        );
        _info = info;
      });
    } catch (error, stack) {
      if (!mounted || generation != _infoGeneration) return;
      _recordFailure(error, stack);
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._loadInfo.closure#4',
        );
        _infoError = _errorText(error);
      });
    } finally {
      if (mounted && generation == _infoGeneration) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._loadInfo.closure#5',
          );
          _infoBusy = false;
        });
      }
    }
  }

  Future<void> _load({int page = 1, bool clear = false}) async {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._load',
    );
    _cancel?.complete();
    final cancel = _cancel = Completer<void>();
    final generation = ++_generation;
    final client = widget.runtime.client;
    final sort = _sort;
    final metadata = Map<int, int>.of(_metadata);
    setState(() {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._load.closure#1',
      );
      if (clear) {
        _albums = null;
      }
      _busy = true;
      _error = null;
      _requestedPage = page;
    });
    try {
      final channel = widget.channel;
      final result = await client.withReadPolicy(
        () {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._load.closure#2',
          );
          if (_searchMode) {
            return _searchAlbums(client, channel!.title, page);
          }
          return XmlyDiscovery(client).categoryAlbums(
            groupId: widget.group.id,
            metadataValueId: widget.channel?.relationMetadataValueId,
            page: page,
            sort: sort,
            metadata: metadata,
          );
        },
        rateLimitRetries: 0,
        cancelled: cancel.future,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._load.closure#3',
        );
        _albums = result;
      });
    } catch (error, stack) {
      if (!mounted || generation != _generation) return;
      _recordFailure(error, stack);
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._load.closure#4',
        );
        _error = _errorText(error);
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._load.closure#5',
          );
          _busy = false;
        });
      }
    }
  }

  Future<DiscoveryPageResult<Album>> _searchAlbums(
    XmlyClient client,
    String keyword,
    int page,
  ) async {
    const pageSize = 20;
    final result = await client.search(
      keyword.trim(),
      kind: 'album',
      page: page,
      pageSize: pageSize,
    );
    return DiscoveryPageResult<Album>(
      items: result.albums,
      page: page,
      pageSize: pageSize,
      total: result.totals['album'] ?? result.albums.length,
    );
  }

  Future<void> _filters() async {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters',
    );
    final info = _info;
    if (info == null) return;
    var draft = Map<int, int>.of(_metadata);
    final result = await showLocalPanel<Map<int, int>>(
      context: context,
      title: '筛选',
      width: 620,
      builder: (panelContext) {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1',
        );
        return StatefulBuilder(
          builder: (context, update) {
            AppLog.instance.trace(
              'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1',
            );
            return Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      for (final dimension in info.reachableDimensions(
                        draft,
                      )) ...[
                        Text(
                          dimension.title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('全部'),
                              selected: !draft.containsKey(dimension.id),
                              onSelected: (_) {
                                AppLog.instance.trace(
                                  'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#1',
                                );
                                update(() {
                                  AppLog.instance.trace(
                                    'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#1.closure#1',
                                  );
                                  draft = info.selectValue(
                                    draft,
                                    dimension.id,
                                    null,
                                  );
                                });
                              },
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                            ),
                            for (final value in dimension.values)
                              ChoiceChip(
                                label: Text(value.title),
                                selected: draft[dimension.id] == value.id,
                                onSelected: (_) {
                                  AppLog.instance.trace(
                                    'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#2',
                                  );
                                  update(() {
                                    AppLog.instance.trace(
                                      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#2.closure#1',
                                    );
                                    draft = info.selectValue(
                                      draft,
                                      dimension.id,
                                      value.id,
                                    );
                                  });
                                },
                                materialTapTargetSize:
                                    MaterialTapTargetSize.padded,
                              ),
                          ],
                        ),
                        const SizedBox(height: 24),
                      ],
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () {
                            AppLog.instance.trace(
                              'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#3',
                            );
                            update(() {
                              AppLog.instance.trace(
                                'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#3.closure#1',
                              );
                              draft = {};
                            });
                          },
                          child: const Text('重置'),
                        ),
                        OutlinedButton(
                          onPressed: () {
                            AppLog.instance.trace(
                              'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#4',
                            );
                            Navigator.of(panelContext).pop();
                          },
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () {
                            AppLog.instance.trace(
                              'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#1.closure#1.closure#5',
                            );
                            Navigator.of(panelContext)
                                .pop(info.pruneSelections(draft));
                          },
                          child: const Text('应用'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
    if (!mounted || result == null) return;
    if (result.length == _metadata.length &&
        result.entries.every((entry) {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#2',
          );
          return _metadata[entry.key] == entry.value;
        }))
      return;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState._filters.closure#3',
      );
      _metadata = result;
    });
    await _load(clear: true);
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.dispose',
    );
    _generation++;
    _infoGeneration++;
    _cancel?.complete();
    _infoCancel?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.build',
    );
    final albums = _albums;
    return Scaffold(
      appBar: AppTopBar(
        title: albums == null
            ? (widget.channel?.title ?? '分类专辑')
            : '${albums.total} 部',
        actions: [
          if (!_searchMode && _info != null && _info!.dimensions.isNotEmpty)
            IconButton(
              tooltip: '筛选',
              onPressed: _filters,
              icon: Badge(
                isLabelVisible: _metadata.isNotEmpty,
                label: Text('${_metadata.length}'),
                backgroundColor: AppPalette.of(context).accent,
                child: AppIcon(
                  'i-filter',
                  size: 20,
                  color: AppPalette.of(context).textPrimary,
                ),
              ),
            ),
        ],
      ),
      body: _BrowseScroll(
        scrollKey: const PageStorageKey('category-albums'),
        onRefresh: () {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.build.closure#1',
          );
          return _load(page: albums?.page ?? 1);
        },
        slivers: [
          if (!_searchMode)
            SliverToBoxAdapter(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: AppPalette.of(context).hairline),
                  ),
                ),
                child: _PillStrip(
                  children: [
                    for (final (sort, title) in const [
                      (1, '综合'),
                      (2, '最新'),
                      (3, '最多播放'),
                    ])
                      _Pill(
                        label: title,
                        selected: _sort == sort,
                        onTap: () {
                          AppLog.instance.trace(
                            'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.build.closure#2',
                          );
                          if (_sort == sort) return;
                          setState(() {
                            AppLog.instance.trace(
                              'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.build.closure#2.closure#1',
                            );
                            _sort = sort;
                          });
                          _load(clear: true);
                        },
                      ),
                    if (_info != null && _info!.dimensions.isNotEmpty)
                      _Pill(
                        label: _metadata.isEmpty
                            ? '筛选'
                            : '筛选 ${_metadata.length}',
                        selected: false,
                        accentText: _metadata.isNotEmpty,
                        leading: AppIcon(
                          'i-filter',
                          size: 14,
                          color: _metadata.isEmpty
                              ? AppPalette.of(context).textSecondary
                              : AppPalette.of(context).accent,
                        ),
                        onTap: _filters,
                      ),
                  ],
                ),
              ),
            ),
          if (!_searchMode && _infoError != null)
            _notice('筛选条件暂时无法加载', onRetry: _infoBusy ? null : _loadInfo),
          const SliverToBoxAdapter(child: SizedBox(height: 6)),
          _loading(_busy || _infoBusy),
          if (_error != null)
            _notice(
              _error!,
              onRetry: _busy
                  ? null
                  : () {
                      AppLog.instance.trace(
                        'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.build.closure#3',
                      );
                      _load(page: _requestedPage);
                    },
            ),
          if (albums != null && albums.items.isNotEmpty)
            SliverList.builder(
              itemCount: albums.items.length,
              itemBuilder: (context, index) {
                final album = albums.items[index];
                return _AlbumBrowseRow(
                  album: album,
                  onTap: () {
                    AppLog.instance.trace(
                      'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.build.closure#4',
                    );
                    _openAlbum(
                      context,
                      widget.runtime,
                      album,
                      widget.onDownload,
                      widget.onPlayAlbum,
                    );
                  },
                );
              },
            ),
          if (!_busy &&
              _error == null &&
              (albums == null || albums.items.isEmpty))
            _notice('暂无内容'),
          if (albums != null)
            SliverToBoxAdapter(
              child: ContentPaging(
                page: albums.page,
                total: albums.total,
                pageSize: albums.pageSize,
                busy: _busy,
                onPage: (page) {
                  AppLog.instance.trace(
                    'lib/pages/discovery_browse_page.dart::_CategoryAlbumsPageState.build.closure#5',
                  );
                  return _load(page: page);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class DiscoveryRankingView extends StatefulWidget {
  const DiscoveryRankingView({
    required this.runtime,
    this.onDownload,
    this.onPlayAlbum,
    super.key,
  });
  final AppRuntime runtime;
  final TrackDownload? onDownload;
  final AlbumPlayback? onPlayAlbum;

  @override
  State<DiscoveryRankingView> createState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::DiscoveryRankingView.createState',
    );
    return _DiscoveryRankingViewState();
  }
}

class _DiscoveryRankingViewState extends State<DiscoveryRankingView> {
  List<RankCategory>? _categories;
  bool _busy = false;
  String? _error;
  int _generation = 0;
  Completer<void>? _cancel;

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState.initState',
    );
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DiscoveryRankingView oldWidget) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState.didUpdateWidget',
    );
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) _load();
  }

  Future<void> _load() async {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState._load',
    );
    _cancel?.complete();
    final cancel = _cancel = Completer<void>();
    final generation = ++_generation;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState._load.closure#1',
      );
      _busy = true;
      _error = null;
    });
    try {
      final client = widget.runtime.client;
      final categories = await client.withReadPolicy(
        () {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState._load.closure#2',
          );
          return XmlyDiscovery(client).rankTabs();
        },
        rateLimitRetries: 0,
        cancelled: cancel.future,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState._load.closure#3',
        );
        _categories = categories;
      });
    } catch (error, stack) {
      if (!mounted || generation != _generation) return;
      _recordFailure(error, stack);
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState._load.closure#4',
        );
        _error = _errorText(error);
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState._load.closure#5',
          );
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState.dispose',
    );
    _generation++;
    _cancel?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState.build',
    );
    final categories = _categories;
    if (categories != null &&
        categories.any((category) {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_DiscoveryRankingViewState.build.closure#1',
          );
          return category.tabs.isNotEmpty;
        })) {
      return _RankBrowser(
        runtime: widget.runtime,
        categories: categories,
        onDownload: widget.onDownload,
        onPlayAlbum: widget.onPlayAlbum,
        tabsBusy: _busy,
        tabsError: _error,
        reloadTabs: _load,
      );
    }
    return _BrowseScroll(
      onRefresh: _load,
      slivers: [
        _loading(_busy),
        if (_error != null) _notice(_error!, onRetry: _busy ? null : _load),
        if (!_busy && _error == null) _notice('暂无内容'),
      ],
    );
  }
}

class _RankBrowser extends StatefulWidget {
  const _RankBrowser({
    required this.runtime,
    required this.categories,
    this.onDownload,
    this.onPlayAlbum,
    this.tabsBusy = false,
    this.tabsError,
    this.reloadTabs,
  });
  final AppRuntime runtime;
  final List<RankCategory> categories;
  final bool tabsBusy;
  final String? tabsError;
  final Future<void> Function()? reloadTabs;
  final TrackDownload? onDownload;
  final AlbumPlayback? onPlayAlbum;

  @override
  State<_RankBrowser> createState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowser.createState',
    );
    return _RankBrowserState();
  }
}

class _RankBrowserState extends State<_RankBrowser> {
  late RankCategory _category;
  late RankTab _tab;
  List<RankBlock>? _blocks;
  bool _busy = false;
  String? _error;
  int _generation = 0;
  Completer<void>? _cancel;

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState.initState',
    );
    super.initState();
    _selectInitial();
    _load();
  }

  void _selectInitial() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState._selectInitial',
    );
    _category = widget.categories.firstWhere((category) {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_RankBrowserState._selectInitial.closure#1',
      );
      return category.tabs.isNotEmpty;
    });
    _tab = _category.tabs.first;
  }

  @override
  void didUpdateWidget(covariant _RankBrowser oldWidget) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState.didUpdateWidget',
    );
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime ||
        oldWidget.categories != widget.categories) {
      final oldId = _category.id;
      final oldRankingId = _tab.rankingId;
      RankCategory? selected;
      for (final category in widget.categories) {
        if (category.id == oldId && category.tabs.isNotEmpty)
          selected = category;
      }
      if (selected == null) {
        _selectInitial();
      } else {
        _category = selected;
        _tab = selected.tabs.firstWhere(
          (tab) {
            AppLog.instance.trace(
              'lib/pages/discovery_browse_page.dart::_RankBrowserState.didUpdateWidget.closure#1',
            );
            return tab.rankingId == oldRankingId;
          },
          orElse: () {
            AppLog.instance.trace(
              'lib/pages/discovery_browse_page.dart::_RankBrowserState.didUpdateWidget.closure#2',
            );
            return selected!.tabs.first;
          },
        );
      }
      _load(clear: _tab.rankingId != oldRankingId);
    }
  }

  Future<void> _load({bool clear = false}) async {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState._load',
    );
    _cancel?.complete();
    final cancel = _cancel = Completer<void>();
    final generation = ++_generation;
    final rankingId = _tab.rankingId;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_RankBrowserState._load.closure#1',
      );
      if (clear) _blocks = null;
      _busy = true;
      _error = null;
    });
    try {
      final client = widget.runtime.client;
      final blocks = await client.withReadPolicy(
        () {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_RankBrowserState._load.closure#2',
          );
          return XmlyDiscovery(client).rankElements(rankingId);
        },
        rateLimitRetries: 0,
        cancelled: cancel.future,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_RankBrowserState._load.closure#3',
        );
        _blocks = blocks;
      });
    } catch (error, stack) {
      if (!mounted || generation != _generation) return;
      _recordFailure(error, stack);
      setState(() {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_RankBrowserState._load.closure#4',
        );
        _error = _errorText(error);
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_RankBrowserState._load.closure#5',
          );
          _busy = false;
        });
      }
    }
  }

  void _selectTab(RankTab tab) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState._selectTab',
    );
    if (tab.rankingId == _tab.rankingId) return;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/discovery_browse_page.dart::_RankBrowserState._selectTab.closure#1',
      );
      _tab = tab;
    });
    _load(clear: true);
  }

  void _openAnchor(AnchorProfile anchor) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState._openAnchor',
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            'lib/pages/discovery_browse_page.dart::_RankBrowserState._openAnchor.closure#1',
          );
          return AnchorPage(
            runtime: widget.runtime,
            uid: anchor.uid,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState.dispose',
    );
    _generation++;
    _cancel?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankBrowserState.build',
    );
    final blocks = _blocks;
    return _BrowseScroll(
      scrollKey: const PageStorageKey('discovery-ranks'),
      onRefresh: () {
        AppLog.instance.trace(
          'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#1',
        );
        return _load();
      },
      slivers: [
        if (widget.categories.length > 1)
          SliverToBoxAdapter(
            child: _PillStrip(
              children: [
                for (final category in widget.categories)
                  _Pill(
                    label: category.title,
                    selected: _category.id == category.id,
                    onTap: category.tabs.isEmpty
                        ? null
                        : () {
                            AppLog.instance.trace(
                              'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#2',
                            );
                            if (category.id == _category.id) return;
                            setState(() {
                              AppLog.instance.trace(
                                'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#2.closure#1',
                              );
                              _category = category;
                              _tab = category.tabs.first;
                            });
                            _load(clear: true);
                          },
                  ),
              ],
            ),
          ),
        SliverToBoxAdapter(
          child: _PillStrip(
            children: [
              for (final tab in _category.tabs)
                _Pill(
                  label: tab.title,
                  selected: _tab.rankingId == tab.rankingId,
                  onTap: () {
                    AppLog.instance.trace(
                      'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#3',
                    );
                    _selectTab(tab);
                  },
                ),
            ],
          ),
        ),
        _loading(_busy || widget.tabsBusy),
        if (widget.tabsError != null)
          _notice(
            widget.tabsError!,
            onRetry: widget.tabsBusy ? null : widget.reloadTabs,
          ),
        if (_error != null)
          _notice(
            _error!,
            onRetry: _busy
                ? null
                : () {
                    AppLog.instance.trace(
                      'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#5',
                    );
                    _load();
                  },
          ),
        if (blocks != null)
          for (final block in blocks) ...[
            if (block != blocks.first && block.title.isNotEmpty)
              _heading(context, block.title),
            if (block.contentType == 2 && block.albums.isNotEmpty)
              _RankAlbums(
                block: block,
                champion: block == blocks.first,
                onPlay: widget.onPlayAlbum == null
                    ? null
                    : (album) {
                        AppLog.instance.trace(
                          'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#6.play',
                        );
                        unawaited(
                          widget.onPlayAlbum!(album.id, '').catchError((
                            Object error,
                            StackTrace stack,
                          ) {
                            _recordFailure(error, stack);
                          }),
                        );
                      },
                onOpen: (album) {
                  AppLog.instance.trace(
                    'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#6',
                  );
                  _openAlbum(
                    context,
                    widget.runtime,
                    album,
                    widget.onDownload,
                    widget.onPlayAlbum,
                  );
                },
              )
            else if (block.contentType == 3 && block.anchors.isNotEmpty)
              SliverList.builder(
                itemCount: block.anchors.length,
                itemBuilder: (context, index) {
                  AppLog.instance.trace(
                    'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#7',
                  );
                  final anchor = block.anchors[index];
                  return _RankAnchorRow(
                    anchor: anchor,
                    position: block.positions[anchor.uid],
                    onTap: () {
                      AppLog.instance.trace(
                        'lib/pages/discovery_browse_page.dart::_RankBrowserState.build.closure#7.closure#1',
                      );
                      _openAnchor(anchor);
                    },
                  );
                },
              )
            else
              _notice('暂无内容'),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        if (!_busy && _error == null && (blocks == null || blocks.isEmpty))
          _notice('暂无内容'),
      ],
    );
  }
}

class _RankAlbums extends StatelessWidget {
  const _RankAlbums({
    required this.block,
    required this.onOpen,
    this.onPlay,
    this.champion = false,
  });
  final RankBlock block;
  final ValueChanged<Album> onOpen;
  final ValueChanged<Album>? onPlay;
  final bool champion;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankAlbums.build',
    );
    return SliverList.builder(
      itemCount: block.albums.length,
      itemBuilder: (context, index) {
        final album = block.albums[index];
        final stats = block.stats[album.id];
        if (champion && index == 0) {
          return _RankChampionCard(
            album: album,
            playCount: stats?.playCount,
            onTap: () => onOpen(album),
          );
        }
        return _RankAlbumRow(
          album: album,
          position: block.positions[album.id],
          playCount: stats?.playCount,
          score: stats?.score,
          onTap: () => onOpen(album),
          onPlay: onPlay == null ? null : () => onPlay!(album),
        );
      },
    );
  }
}

/// 榜单行：等宽名次 + 52 封面 + 主播/集数 + 播放量小胶囊 + 30dp 播放键。
class _RankAlbumRow extends StatelessWidget {
  const _RankAlbumRow({
    required this.album,
    required this.position,
    required this.playCount,
    required this.score,
    required this.onTap,
    this.onPlay,
  });

  final Album album;
  final int? position;
  final int? playCount;
  final double? score;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankAlbumRow.build',
    );
    final palette = AppPalette.of(context);
    final meta = [
      if (album.artist.isNotEmpty) album.artist,
      if (album.total > 0) '${album.total} 集',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
        child: Row(
          children: [
            _RankPosition(position: position),
            const SizedBox(width: 11),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: CoverImage(uri: album.coverUrl, size: 52),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    album.title.isEmpty ? album.id : album.title,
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
                      fontSize: 9.5,
                      height: 1.4,
                      color: palette.textFaint,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (playCount != null)
                        _RankStat(text: '${_count(playCount!)}次'),
                      if (playCount != null && score != null)
                        const SizedBox(width: 5),
                      if (score != null)
                        _RankStat(text: '${score!.toStringAsFixed(1)} 分'),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 34,
              height: 34,
              child: InkResponse(
                onTap: onPlay ?? onTap,
                radius: 18,
                child: Center(
                  child: AppIcon('i-play', size: 18, color: palette.textFaint),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// v7 第04屏榜首：深色卡而不是朱砂大块，突出「NO.1」这件事。
class _RankChampionCard extends StatelessWidget {
  const _RankChampionCard({
    required this.album,
    required this.playCount,
    required this.onTap,
  });
  final Album album;
  final int? playCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (album.artist.isNotEmpty) album.artist,
      if (album.total > 0) '全 ${album.total} 集',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF5A3F3C), Color(0xFF2A1B1A)],
            ),
          ),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NO.1 · 本周',
                    style: TextStyle(
                      fontSize: 8.5,
                      height: 1.2,
                      letterSpacing: 1.4,
                      color: Colors.white.withValues(alpha: .7),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: CoverImage(uri: album.coverUrl, size: 64),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              album.title.isEmpty ? album.id : album.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                height: 1.35,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            if (meta.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                meta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  height: 1.3,
                                  color: Colors.white.withValues(alpha: .62),
                                ),
                              ),
                            ],
                            if (playCount != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                '${_count(playCount!)}次播放',
                                style: TextStyle(
                                  fontSize: 9,
                                  height: 1.3,
                                  color: Colors.white.withValues(alpha: .5),
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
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

class _RankStat extends StatelessWidget {
  const _RankStat({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: palette.sunken,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 8.5,
          height: 1.2,
          color: palette.textFaint,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _RankPosition extends StatelessWidget {
  const _RankPosition({required this.position});
  final int? position;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankPosition.build',
    );
    final palette = AppPalette.of(context);
    final number = position?.toString().padLeft(2, '0') ?? '';
    final first = position == 1;
    final podium = position != null && position! <= 3;
    return SizedBox(
      width: 26,
      child: Text(
        number,
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.left,
        style: TextStyle(
          fontSize: first ? 15 : 13,
          height: 1.2,
          fontWeight: first
              ? FontWeight.w700
              : podium
              ? FontWeight.w600
              : FontWeight.w500,
          color: first
              ? palette.accent
              : podium
              ? palette.textSecondary
              : palette.textFaint,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _RankAnchorRow extends StatelessWidget {
  const _RankAnchorRow({
    required this.anchor,
    required this.position,
    required this.onTap,
  });
  final AnchorProfile anchor;
  final int? position;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/discovery_browse_page.dart::_RankAnchorRow.build',
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppMetric.radiusRow),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                _RankPosition(position: position),
                const SizedBox(width: 12),
                ClipOval(child: CoverImage(uri: anchor.avatar, size: 48)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        anchor.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (anchor.fans != null) '${_count(anchor.fans!)}粉丝',
                          if (anchor.tracks != null)
                            '${_count(anchor.tracks!)}声音',
                          if (anchor.albums != null)
                            '${_count(anchor.albums!)}专辑',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 分类结果行：56 封面、主播 · 集数 · 上下架状态，右侧留 34dp 触控。
class _AlbumBrowseRow extends StatelessWidget {
  const _AlbumBrowseRow({required this.album, required this.onTap});
  final Album album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final meta = [
      if (album.artist.isNotEmpty) album.artist,
      if (album.total > 0) '${album.total} 集',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 7, 10, 7),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: CoverImage(uri: album.coverUrl, size: 56),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    album.title.isEmpty ? album.id : album.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.4,
                        color: palette.textFaint,
                      ),
                    ),
                  ],
                  if (album.intro.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      album.intro,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.4,
                        color: palette.textFaint.withValues(alpha: .85),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            AppIcon('i-chev', size: 16, color: palette.textFaint),
          ],
        ),
      ),
    );
  }
}

String _count(int count) {
  AppLog.instance.trace('lib/pages/discovery_browse_page.dart::_count');
  if (count >= 100000000) return '${(count / 100000000).toStringAsFixed(1)}亿';
  if (count >= 10000) return '${(count / 10000).toStringAsFixed(1)}万';
  return '$count';
}

/// v7 `.pill` 行：高度 28、全圆角、选中用浅朱底 + 朱砂字。
class _PillStrip extends StatelessWidget {
  const _PillStrip({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(14, 4, 8, 8),
      child: Row(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: 7),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.selected,
    this.onTap,
    this.leading,
    this.accentText = false,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? leading;
  final bool accentText;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final textColor = selected || accentText
        ? palette.accent
        : palette.textSecondary;
    return Material(
      color: selected ? palette.accentSoft : palette.sunken,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 28,
          padding: EdgeInsets.fromLTRB(leading == null ? 11 : 9, 0, 11, 0),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 4)],
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: textColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
