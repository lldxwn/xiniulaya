import 'dart:async';

import 'package:flutter/material.dart';

import '../api/xmly_discovery.dart';
import '../api/xmly_experience.dart';
import '../api/xmly_ranking.dart';
import '../common/theme.dart';
import '../common/widgets/app_toast.dart';
import '../common/widgets/logged_network_image.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import 'anchor_page.dart';
import 'catalogue_page.dart' show AlbumPageView, TrackDownload, AlbumPlayback;
import 'download_page.dart' show requestDownloads;

typedef _SearchScope = ({String label, String kind});

/// v7 第 11 屏：搜索。
///
/// 四个范围（综合 / 专辑 / 声音 / 主播）各自请求各自的接口；首页态给出热搜、
/// 最近搜索、搜索发现三段，结果页按专辑 / 声音 / 主播分组，声音行直接可播放、
/// 下一首、入队、下载。原实现是「把整个发现页塞进搜索入口」，等于没有搜索页。
class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({
    required this.runtime,
    this.onDownload,
    this.onPlayAlbum,
    super.key,
  });

  final AppRuntime runtime;
  final TrackDownload? onDownload;
  final AlbumPlayback? onPlayAlbum;

  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  static const _scopes = <_SearchScope>[
    (label: '综合', kind: 'all'),
    (label: '专辑', kind: 'album'),
    (label: '声音', kind: 'track'),
    (label: '主播', kind: 'user'),
  ];

  static const _hotPool = <(String, String)>[
    ('白夜行 有声书', '有声书'),
    ('三体 广播剧', '广播剧'),
    ('明朝那些事儿', '历史'),
    ('郭德纲 相声', '相声'),
    ('睡前故事', '儿童'),
    ('人类简史', '人文'),
    ('盗墓笔记', '悬疑'),
    ('平凡的世界', '文学'),
    ('红楼梦 评书', '评书'),
    ('福尔摩斯探案集', '悬疑'),
    ('儿童睡前故事', '儿童'),
    ('曾国藩家书', '历史'),
    ('相声精选', '相声'),
    ('唐朝那些事儿', '历史'),
    ('小王子', '儿童'),
    ('围城 有声书', '有声书'),
    ('白鹿原', '文学'),
    ('鬼吹灯', '悬疑'),
  ];

  int _hotOffset = 0;
  List<HotWord> _serverHot = const [];
  int _hotGeneration = 0;
  HomeSection? _ranking;
  bool _rankingBusy = false, _rankingFailed = false;
  int _rankingGeneration = 0;
  bool _hotVisible = true;

  bool get _showHotWords => _hotVisible && widget.runtime.showHotWords;

  List<(String, String)> get _hot {
    final source = _serverHot.isNotEmpty
        ? [for (final item in _serverHot) (item.displayWord, '')]
        : _hotPool;
    final start = _hotOffset % source.length;
    return [for (var i = 0; i < 6; i++) source[(start + i) % source.length]];
  }

  final _history = <String>[];

  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scopePages = PageController();
  Timer? _debounce;

  int _scope = 0;
  int? _targetScope;
  int _requestToken = 0;
  String _submitted = '';
  SearchPage? _result;
  String? _error;
  bool _loading = false;
  int _page = 1;
  bool _exhausted = false;

  @override
  void initState() {
    super.initState();
    _history.addAll(_readHistory());
    _hotVisible = widget.runtime.showHotWords;
    _controller.addListener(_onInput);
    widget.runtime.addListener(_onRuntimeChanged);
    _loadHomeDiscovery();
  }

  void _onRuntimeChanged() {
    if (!mounted) return;
    final enabled = widget.runtime.showHotWords;
    if (enabled == _hotVisible) return;
    _hotVisible = enabled;
    if (!enabled) {
      _hotGeneration++;
      _rankingGeneration++;
      setState(() {
        _rankingBusy = false;
        _rankingFailed = false;
      });
      return;
    }
    setState(() {});
    if (_serverHot.isEmpty) _loadHotWords();
    if (_ranking == null && !_rankingBusy && !_rankingFailed) {
      _loadRanking();
    }
  }

  void _loadHomeDiscovery() {
    if (!_showHotWords) return;
    _loadHotWords();
    _loadRanking();
  }

  Future<void> _loadHotWords() async {
    final generation = ++_hotGeneration;
    final client = widget.runtime.anonymous;
    try {
      final words = await XmlyDiscovery(client).hotWords();
      if (!mounted || generation != _hotGeneration || !_showHotWords) return;
      if (words.isEmpty) return;
      setState(() {
        _serverHot = words;
        _hotOffset = 0;
      });
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'search',
        '热搜词加载失败，使用本地词库',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> _loadRanking() async {
    if (_rankingBusy || !_showHotWords) return;
    final generation = ++_rankingGeneration;
    setState(() {
      _rankingBusy = true;
      _rankingFailed = false;
    });
    final client = widget.runtime.anonymous;
    try {
      final section = await XmlyRanking(client).hot();
      if (!mounted || generation != _rankingGeneration || !_showHotWords) {
        return;
      }
      setState(() {
        _ranking = section;
        _rankingBusy = false;
      });
    } catch (error, stack) {
      if (!mounted || generation != _rankingGeneration) return;
      AppLog.instance.write(
        AppLogLevel.warning,
        'search',
        '搜索发现榜单加载失败',
        error: error,
        stackTrace: stack,
      );
      setState(() {
        _rankingBusy = false;
        _rankingFailed = true;
      });
    }
  }

  List<String> _readHistory() {
    final settings = widget.runtime.storage.state['settings'];
    final raw = settings is Map ? settings['searchHistory'] : null;
    if (raw is! List) return const [];
    final seen = <String>{};
    final result = <String>[];
    for (final value in raw) {
      if (value is! String) continue;
      final text = value.trim();
      if (text.isEmpty || text.length > 200 || !seen.add(text)) continue;
      result.add(text);
      if (result.length >= 10) break;
    }
    return result;
  }

  Future<void> _persistHistory() async {
    try {
      await widget.runtime.storage.transaction((state) {
        final settings = state['settings'];
        if (settings is Map) {
          settings['searchHistory'] = List<String>.from(_history);
        }
      });
    } catch (_) {
      // History is a convenience; a failed write must not break search.
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.runtime.removeListener(_onRuntimeChanged);
    _hotGeneration++;
    _rankingGeneration++;
    _controller.dispose();
    _focus.dispose();
    _scopePages.dispose();
    super.dispose();
  }

  int _loadedFor(SearchPage result, int scope) {
    return switch (scope) {
      1 => result.albums.length,
      2 => result.tracks.length,
      3 => result.anchors.length,
      _ => result.albums.length + result.tracks.length + result.anchors.length,
    };
  }

  int _totalFor(SearchPage result, int scope) {
    return switch (scope) {
      1 => result.totals['album'] ?? result.albums.length,
      2 => result.totals['track'] ?? result.tracks.length,
      3 => result.totals['user'] ?? result.anchors.length,
      _ => result.total,
    };
  }

  bool _hasMoreFor(SearchPage? result, int scope) {
    // 综合页每个分组只展示前 3 条，分页加载不会增加可见内容；
    // 想看更多应进入对应分类标签页。
    if (scope == 0 || result == null || _exhausted) return false;
    return _loadedFor(result, scope) < _totalFor(result, scope);
  }

  bool get _hasMore => _hasMoreFor(_result, _scope);

  void _loadMore() {
    if (_loading || !_hasMore || _submitted.isEmpty) return;
    unawaited(_run(_submitted, append: true));
  }

  void _onInput() {
    setState(() {});
    final value = _controller.text.trim();
    if (value.isEmpty) {
      _debounce?.cancel();
      setState(() {
        _result = null;
        _error = null;
        _submitted = '';
      });
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 420), () {
      if (!mounted || _controller.text.trim() != value) return;
      _run(value);
    });
  }

  Future<void> _run(
    String query, {
    bool append = false,
    bool resetScope = true,
  }) async {
    final text = query.trim();
    if (text.isEmpty) return;
    if (text.length > 200) {
      AppToast.show(context, '关键词最多 200 字');
      return;
    }
    final page = append ? _page + 1 : 1;
    final previous = _result;
    if (!append && resetScope) {
      _scope = 0;
      _targetScope = null;
      if (_scopePages.hasClients) _scopePages.jumpToPage(0);
    }
    final scope = _scope;
    final token = ++_requestToken;
    setState(() {
      _loading = true;
      _error = null;
      _submitted = text;
      if (!append) {
        _result = null;
        _exhausted = false;
      }
    });
    try {
      final data = await widget.runtime.client.search(
        text,
        kind: _scopes[scope].kind,
        page: page,
      );
      if (!mounted || token != _requestToken) return;
      _remember(text);
      setState(() {
        _page = page;
        if (append && _result != null) {
          final merged = _merge(_result!, data);
          final added = _loadedFor(merged, scope) - _loadedFor(_result!, scope);
          _result = merged;
          // 服务端重复返回同一页时停止自动续载，避免无限请求。
          if (added <= 0) _exhausted = true;
        } else {
          _result = data;
          _exhausted = false;
        }
      });
    } catch (error) {
      if (!mounted || token != _requestToken) return;
      final message = error is XmlyException ? error.message : '搜索失败，请重试';
      if (append && previous != null) {
        AppToast.show(context, message);
      } else {
        setState(() => _error = message);
      }
    } finally {
      if (mounted && token == _requestToken) {
        setState(() => _loading = false);
      }
    }
  }

  SearchPage _merge(SearchPage a, SearchPage b) {
    String key(Track t) => t.id;
    String keyA(Album t) => t.id;
    String keyU(AnchorSearchResult t) => t.uid;
    return SearchPage(
      tracks: [
        ...a.tracks,
        ...b.tracks.where(
          (item) => !a.tracks.any((old) => key(old) == key(item)),
        ),
      ],
      albums: [
        ...a.albums,
        ...b.albums.where(
          (item) => !a.albums.any((old) => keyA(old) == keyA(item)),
        ),
      ],
      anchors: [
        ...a.anchors,
        ...b.anchors.where(
          (item) => !a.anchors.any((old) => keyU(old) == keyU(item)),
        ),
      ],
      totals: b.totals.isEmpty ? a.totals : b.totals,
      page: b.page,
      pageSize: b.pageSize,
      total: b.total,
      kind: b.kind,
    );
  }

  void _remember(String text) {
    final value = text.trim();
    if (value.isEmpty) return;
    _history.remove(value);
    _history.insert(0, value);
    if (_history.length > 10) _history.removeRange(10, _history.length);
    unawaited(_persistHistory());
  }

  void _forget(String text) {
    if (!_history.remove(text)) return;
    setState(() {});
    unawaited(_persistHistory());
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空最近搜索？'),
        content: const Text('清空后无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(_history.clear);
    unawaited(_persistHistory());
  }

  void _submit(String text) {
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
    _focus.unfocus();
    _run(text);
  }

  void _changeScope(int index, {bool fromSwipe = false}) {
    if (index == _scope) return;
    setState(() {
      _scope = index;
      _result = null;
      _error = null;
      _page = 1;
      _exhausted = false;
    });
    if (!fromSwipe && _scopePages.hasClients) {
      _targetScope = index;
      _scopePages
          .animateToPage(
            index,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (_targetScope == index) _targetScope = null;
          });
    }
    final text = _submitted.isEmpty ? _controller.text.trim() : _submitted;
    if (text.isNotEmpty) _run(text, resetScope: false);
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/search_page.dart::_GlobalSearchPageState.build',
    );
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(palette),
            if (_submitted.isNotEmpty) _scopeBar(palette),
            Expanded(
              child: _submitted.isEmpty
                  ? _homeState(palette)
                  : PageView.builder(
                      controller: _scopePages,
                      itemCount: _scopes.length,
                      onPageChanged: (index) {
                        if (_targetScope != null) return;
                        _changeScope(index, fromSwipe: true);
                      },
                      itemBuilder: (context, scope) =>
                          _resultState(palette, scope),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 顶栏

  Widget _header(AppPalette palette) {
    final hasText = _controller.text.isNotEmpty;
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          SizedBox(
            width: 46,
            child: IconButton(
              tooltip: '返回',
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 17),
              onPressed: () {
                if (_submitted.isNotEmpty) {
                  _controller.clear();
                  _focus.unfocus();
                } else {
                  Navigator.of(context).maybePop();
                }
              },
            ),
          ),
          Expanded(
            child: Container(
              height: 38,
              decoration: BoxDecoration(
                color: palette.sunken,
                borderRadius: BorderRadius.circular(19),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 11),
                  Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: palette.textFaint,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focus,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      maxLength: 200,
                      buildCounter: (
                        _, {
                        required currentLength,
                        required isFocused,
                        maxLength,
                      }) => null,
                      onSubmitted: _submit,
                      textAlignVertical: TextAlignVertical.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.2,
                        color: palette.textPrimary,
                      ),
                      cursorColor: palette.accent,
                      decoration: InputDecoration(
                        isDense: true,
                        isCollapsed: true,
                        filled: false,
                        constraints: const BoxConstraints(),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        hintText: '搜索专辑、声音、主播',
                        hintStyle: TextStyle(
                          fontSize: 12.5,
                          height: 1.2,
                          color: palette.textFaint,
                        ),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (hasText)
                    SizedBox(
                      width: 30,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _controller.clear();
                          _focus.requestFocus();
                        },
                        child: Icon(
                          Icons.cancel_rounded,
                          size: 15,
                          color: palette.textFaint,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            style: TextButton.styleFrom(
              foregroundColor: palette.textSecondary,
              minimumSize: const Size(48, 40),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              '取消',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400),
            ),
          ),
        ],
      ),
    );
  }

  Widget _scopeBar(AppPalette palette) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: [
          for (var i = 0; i < _scopes.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _changeScope(i),
              child: Padding(
                padding: const EdgeInsets.only(right: 20),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _scopes[i].label,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: i == _scope
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: i == _scope
                            ? palette.textPrimary
                            : palette.textFaint,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      width: 18,
                      height: 2,
                      decoration: BoxDecoration(
                        color: i == _scope
                            ? palette.accent
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 首页态

  Widget _homeState(AppPalette palette) {
    final current = widget.runtime.player.current;
    final showHot = _showHotWords;
    final children = <Widget>[];
    if (showHot) {
      children.addAll([
        _sectionTitle(palette, '热搜', trailing: '换一批'),
        _hotGrid(palette),
      ]);
    }
    if (_history.isNotEmpty) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 22));
      children.addAll([
        _sectionTitle(palette, '最近搜索', trailing: '清空'),
        const SizedBox(height: 10),
        _recentSearches(palette),
      ]);
    }
    if (showHot) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 22));
      children.addAll([
        _sectionTitle(palette, '搜索发现'),
        const SizedBox(height: 10),
        if (current != null)
          _discoveryCard(
            palette,
            eyebrow: '继续听',
            title: '《${current.album.isEmpty ? current.title : current.album}》',
            caption: '上次听到 ${current.title}',
            onTap: () => widget.runtime.player.playTrack(current),
          ),
        if (current != null) const SizedBox(height: 10),
        _rankingDiscoveryCard(palette),
      ]);
    }
    if (children.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 96),
          child: Center(
            child: Text(
              '输入关键词搜索专辑、声音、主播',
              style: TextStyle(fontSize: 12, color: palette.textFaint),
            ),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 40),
      children: children,
    );
  }

  Widget _rankingDiscoveryCard(AppPalette palette) {
    final ranking = _ranking;
    if (ranking == null) {
      if (_rankingFailed) {
        return _discoveryCard(
          palette,
          eyebrow: '本周新上榜',
          title: '榜单暂时不可用',
          caption: '点击重试',
          onTap: _loadRanking,
        );
      }
      return _discoveryCard(
        palette,
        eyebrow: '本周新上榜',
        title: _rankingBusy ? '榜单加载中…' : '本周新上榜',
        caption: _rankingBusy ? '正在获取最新榜单' : '按播放量排序的专辑榜',
        onTap: _loadRanking,
      );
    }
    final albums = ranking.albums;
    if (albums.isEmpty) {
      return _discoveryCard(
        palette,
        eyebrow: '本周新上榜',
        title: '榜单暂时不可用',
        caption: '点击重试',
        onTap: _loadRanking,
      );
    }
    final first = albums.first;
    final title = ranking.title.isEmpty ? '热播榜' : ranking.title;
    return _discoveryCard(
      palette,
      eyebrow: '本周新上榜',
      title: '$title · ${albums.length} 部',
      caption: first.title.isEmpty ? '按播放量排序的专辑榜' : '榜首：${first.title}',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumPageView(
            runtime: widget.runtime,
            albumId: first.id,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          ),
        ),
      ),
    );
  }

  Widget _recentSearches(AppPalette palette) {
    final textStyle = TextStyle(
      fontSize: 12,
      height: 1.2,
      color: palette.textSecondary,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final maxChip = maxWidth * 0.6;
        final scaler = MediaQuery.textScalerOf(context);
        final rows = <List<Widget>>[[]];
        var used = 0.0;
        const gap = 8.0;
        for (final item in _history) {
          final painter = TextPainter(
            text: TextSpan(text: item, style: textStyle),
            textScaler: scaler,
            maxLines: 1,
            textDirection: TextDirection.ltr,
          )..layout();
          final width = (painter.width + 44).clamp(64.0, maxChip);
          if (rows.last.isNotEmpty && used + gap + width > maxWidth) {
            if (rows.length >= 2) break;
            rows.add([]);
            used = 0;
          }
          if (rows.last.isNotEmpty) used += gap;
          rows.last.add(
            SizedBox(
              width: width,
              child: Material(
                color: palette.sunken,
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _submit(item),
                  onLongPress: () => _forget(item),
                  child: SizedBox(
                    height: 32,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12, right: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              item,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textStyle,
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _forget(item),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.close_rounded,
                                size: 13,
                                color: palette.textFaint,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          used += width;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var r = 0; r < rows.length; r++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: r == rows.length - 1 ? 0 : gap,
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < rows[r].length; i++) ...[
                      if (i > 0) const SizedBox(width: gap),
                      rows[r][i],
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _sectionTitle(AppPalette palette, String title, {String? trailing}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
        ),
        if (trailing != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (trailing == '清空') {
                unawaited(_confirmClearHistory());
              } else {
                final count = _serverHot.isNotEmpty
                    ? _serverHot.length
                    : _hotPool.length;
                if (count <= 1) return;
                setState(() {
                  _hotOffset = (_hotOffset + 6) % count;
                });
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                trailing,
                style: TextStyle(fontSize: 10.5, color: palette.textFaint),
              ),
            ),
          ),
      ],
    );
  }

  Widget _hotGrid(AppPalette palette) {
    Widget cell(int index) {
      final item = _hot[index];
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _submit(item.$1),
        child: SizedBox(
          height: 34,
          child: Row(
            children: [
              SizedBox(
                width: 16,
                child: Text(
                  '${index + 1}',
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: index < 3 ? palette.accent : palette.textFaint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  item.$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (item.$2.isNotEmpty)
                Text(
                  item.$2,
                  style: TextStyle(fontSize: 9, color: palette.textFaint),
                ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(children: [for (var i = 0; i < 3; i++) cell(i)]),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(children: [for (var i = 3; i < 6; i++) cell(i)]),
          ),
        ],
      ),
    );
  }

  Widget _discoveryCard(
    AppPalette palette, {
    required String eyebrow,
    required String title,
    required String caption,
    required VoidCallback onTap,
  }) {
    return Material(
      color: palette.sunken,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      eyebrow,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.2,
                        color: palette.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      title,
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
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: palette.textFaint),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: palette.textFaint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 结果态

  Widget _resultState(AppPalette palette, int scope) {
    if (_error != null) {
      return _message(
        palette,
        icon: Icons.error_outline_rounded,
        title: _error!,
        action: '重试',
        onTap: () => _run(_submitted),
      );
    }
    final result = _result;
    if (_loading && result == null) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (result == null) return const SizedBox.shrink();
    final sections = <Widget>[];
    if (scope == 0 || scope == 1) {
      sections.addAll(_albumSection(palette, result, scope));
    }
    if (scope == 0 || scope == 2) {
      sections.addAll(_trackSection(palette, result, scope));
    }
    if (scope == 0 || scope == 3) {
      sections.addAll(_anchorSection(palette, result, scope));
    }
    if (sections.isEmpty) {
      return _message(
        palette,
        icon: Icons.search_off_rounded,
        title: '没有找到「$_submitted」',
        action: null,
      );
    }
    final hasMore = _hasMoreFor(result, scope);
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (scope == _scope &&
            notification.metrics.axis == Axis.vertical &&
            !_loading &&
            hasMore &&
            notification.metrics.pixels >=
                notification.metrics.maxScrollExtent - 200) {
          _loadMore();
        }
        return false;
      },
      child: ListView(
        key: ValueKey('search-result-$_submitted-$scope'),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 40),
        children: [
          ...sections,
          if (_loading && scope == _scope)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (hasMore)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: OutlinedButton(
                  onPressed: _loadMore,
                  child: const Text('加载更多'),
                ),
              ),
            )
          else if (_page > 1)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Center(
                child: Text(
                  '已显示全部',
                  style: TextStyle(fontSize: 10.5, color: palette.textFaint),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _message(
    AppPalette palette, {
    required IconData icon,
    required String title,
    String? action,
    VoidCallback? onTap,
  }) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 30, color: palette.textFaint),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: palette.textSecondary),
          ),
          if (action != null && onTap != null) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: onTap,
              child: Text(
                action,
                style: TextStyle(fontSize: 12, color: palette.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _groupHeader(
    AppPalette palette,
    String title,
    int total, {
    String unit = '',
    VoidCallback? onMore,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            '共 $total $unit',
            style: TextStyle(fontSize: 10, color: palette.textFaint),
          ),
          const Spacer(),
          if (onMore != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onMore,
              child: Row(
                children: [
                  Text(
                    '全部',
                    style: TextStyle(fontSize: 10.5, color: palette.textFaint),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 15,
                    color: palette.textFaint,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _albumSection(AppPalette palette, SearchPage result, int scope) {
    if (result.albums.isEmpty) return const [];
    final total = result.totals['album'] ?? result.albums.length;
    final shown = scope == 0 ? result.albums.take(3) : result.albums;
    return [
      _groupHeader(
        palette,
        '专辑',
        total,
        unit: '个',
        onMore: scope == 0 ? () => _changeScope(1) : null,
      ),
      for (final album in shown) _albumRow(palette, album, total),
    ];
  }

  Widget _albumRow(AppPalette palette, Album album, int total) {
    final meta = <String>[
      if (album.artist.isNotEmpty) album.artist,
      if (album.total > 0) '${album.total} 集',
    ];
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumPageView(
            runtime: widget.runtime,
            albumId: album.id,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            _cover(palette, album.coverUrl, 46, 8),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    album.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    meta.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: palette.textFaint),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _subscribeChip(palette, album),
          ],
        ),
      ),
    );
  }

  Widget _subscribeChip(AppPalette palette, Album album) {
    return _SubscribeChip(
      runtime: widget.runtime,
      albumId: album.id,
      palette: palette,
    );
  }

  List<Widget> _trackSection(AppPalette palette, SearchPage result, int scope) {
    if (result.tracks.isEmpty) return const [];
    final total = result.totals['track'] ?? result.tracks.length;
    final shown = scope == 0 ? result.tracks.take(3) : result.tracks;
    return [
      _groupHeader(
        palette,
        '声音',
        total,
        unit: '条',
        onMore: scope == 0 ? () => _changeScope(2) : null,
      ),
      for (final track in shown) _trackRow(palette, track),
    ];
  }

  Widget _trackRow(AppPalette palette, Track track) {
    final subtitle = <String>[
      if (track.album.isNotEmpty) track.album,
      if (track.duration > 0) _time(track.duration),
    ];
    return InkWell(
      onTap: () => _play(track),
      onLongPress: () => _trackMenu(track),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            _cover(palette, track.displayCoverUrl, 44, 8),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.3,
                      fontWeight: FontWeight.w500,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: palette.textFaint),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: '播放',
              onPressed: () => _play(track),
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              icon: Icon(
                Icons.play_circle_outline_rounded,
                size: 19,
                color: palette.textSecondary,
              ),
            ),
            IconButton(
              tooltip: '更多',
              onPressed: () => _trackMenu(track),
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 30, height: 34),
              icon: Icon(
                Icons.more_vert_rounded,
                size: 18,
                color: palette.textFaint,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _anchorSection(
    AppPalette palette,
    SearchPage result,
    int scope,
  ) {
    if (result.anchors.isEmpty) return const [];
    final total = result.totals['user'] ?? result.anchors.length;
    final shown = scope == 0 ? result.anchors.take(3) : result.anchors;
    return [
      _groupHeader(
        palette,
        '主播',
        total,
        unit: '位',
        onMore: scope == 0 ? () => _changeScope(3) : null,
      ),
      for (final anchor in shown) _anchorRow(palette, anchor),
    ];
  }

  Widget _anchorRow(AppPalette palette, AnchorSearchResult anchor) {
    final meta = <String>[
      if ((anchor.albumsCount ?? 0) > 0) '${anchor.albumsCount} 个专辑',
      if ((anchor.followersCount ?? 0) > 0)
        '${_count(anchor.followersCount!)} 粉丝',
    ];
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnchorPage(
            runtime: widget.runtime,
            uid: anchor.uid,
            initialName: anchor.nickname,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            ClipOval(
              child: SizedBox(
                width: 42,
                height: 42,
                child: anchor.avatarUrl == null
                    ? _fallbackAvatar(palette, anchor.nickname)
                    : Image(
                        image: LoggedNetworkImage(anchor.avatarUrl.toString()),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            _fallbackAvatar(palette, anchor.nickname),
                      ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    anchor.nickname,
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
                    const SizedBox(height: 4),
                    Text(
                      meta.join(' · '),
                      style: TextStyle(fontSize: 10, color: palette.textFaint),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: palette.textFaint,
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 行为

  Future<void> _play(Track track) async {
    try {
      await widget.runtime.player.playTrack(
        track,
        accountIdentity: widget.runtime.client.identity,
      );
    } catch (error) {
      if (!mounted) return;
      AppToast.show(
        context,
        error is XmlyException ? error.message : '暂时无法播放，请重试',
      );
      return;
    }
  }

  void _trackMenu(Track track) {
    final palette = AppPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheet) {
        Widget item(IconData icon, String label, VoidCallback onTap) {
          return InkWell(
            onTap: () {
              Navigator.of(sheet).pop();
              onTap();
            },
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  const SizedBox(width: 20),
                  Icon(icon, size: 18, color: palette.textSecondary),
                  const SizedBox(width: 12),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 7),
              Container(
                width: 34,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.hairlineStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 9),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
              item(Icons.play_arrow_rounded, '播放', () => _play(track)),
              item(
                Icons.skip_next_rounded,
                '下一首播放',
                () => widget.runtime.player.playNext(
                  track,
                  accountIdentity: widget.runtime.client.identity,
                ),
              ),
              item(
                Icons.queue_music_rounded,
                '加入播放队列',
                () => widget.runtime.player.addToQueue(
                  track,
                  accountIdentity: widget.runtime.client.identity,
                ),
              ),
              item(
                Icons.download_rounded,
                '下载声音',
                () => requestDownloads(context, widget.runtime, [track]),
              ),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------- 小组件

  Widget _cover(AppPalette palette, Uri? uri, double size, double radius) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: ColoredBox(
          color: palette.sunken,
          child: uri == null
              ? Icon(
                  Icons.graphic_eq_rounded,
                  size: size * 0.4,
                  color: palette.textFaint,
                )
              : Image(
                  image: LoggedNetworkImage(uri.toString()),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Icon(
                    Icons.graphic_eq_rounded,
                    size: size * 0.4,
                    color: palette.textFaint,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _fallbackAvatar(AppPalette palette, String name) {
    return ColoredBox(
      color: palette.accentSoft,
      child: Center(
        child: Text(
          name.isEmpty ? '主' : name.substring(0, 1),
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: palette.accent,
          ),
        ),
      ),
    );
  }

  static String _time(double seconds) {
    final total = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String _count(int value) {
    if (value >= 100000000) {
      return '${(value / 100000000).toStringAsFixed(1)} 亿';
    }
    if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)} 万';
    return '$value';
  }
}

/// 搜索结果里的订阅胶囊：点一下真订阅（走 [XmlyExperience.setSubscribed]），
/// 不是只改一个字。
class _SubscribeChip extends StatefulWidget {
  const _SubscribeChip({
    required this.runtime,
    required this.albumId,
    required this.palette,
  });

  final AppRuntime runtime;
  final String albumId;
  final AppPalette palette;

  @override
  State<_SubscribeChip> createState() => _SubscribeChipState();
}

class _SubscribeChipState extends State<_SubscribeChip> {
  bool _busy = false;
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final label = _done ? '已订阅' : '订阅';
    return SizedBox(
      height: 28,
      child: Material(
        color: _done ? palette.sunken : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: _done ? palette.hairline : palette.hairlineStrong,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _busy || _done ? null : _subscribe,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              child: _busy
                  ? SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: palette.textFaint,
                      ),
                    )
                  : Text(
                      label,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.2,
                        color: _done
                            ? palette.textFaint
                            : palette.textSecondary,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _subscribe() async {
    final client = widget.runtime.client;
    if (!client.accountAvailable) {
      AppToast.show(context, '登录后才能订阅专辑');
      return;
    }
    setState(() => _busy = true);
    try {
      await XmlyExperience(client)
          .setSubscribed(widget.albumId, subscribed: true);
      widget.runtime.libraryChanged();
      if (mounted) setState(() => _done = true);
    } catch (error) {
      if (!mounted) return;
      AppToast.show(
        context,
        error is XmlyException ? error.message : '订阅未完成，请重试',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
