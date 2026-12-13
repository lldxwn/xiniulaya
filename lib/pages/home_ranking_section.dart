import 'dart:async';

import 'package:flutter/material.dart';

import '../api/xmly_client.dart';
import '../api/xmly_experience.dart';
import '../api/xmly_ranking.dart';
import '../common/theme.dart';
import '../common/widgets/app_list_row.dart';
import '../common/widgets/app_section_header.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import 'home_section_page.dart';

class HomeRankingSection extends StatefulWidget {
  const HomeRankingSection({
    required this.client,
    required this.categoryId,
    required this.onOpenAlbum,
    super.key,
  });
  final XmlyClient client;
  final int categoryId;
  final ValueChanged<Album>? onOpenAlbum;
  @override
  State<HomeRankingSection> createState() {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::HomeRankingSection.createState",
    );
    return _HomeRankingSectionState();
  }
}

class _HomeRankingSectionState extends State<HomeRankingSection> {
  Completer<void>? _cancel;
  HomeSection? _ranking;
  int _generation = 0;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::_HomeRankingSectionState.initState",
    );

    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant HomeRankingSection oldWidget) {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::_HomeRankingSectionState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client) ||
        oldWidget.categoryId != widget.categoryId)
      _load();
  }

  Future<void> _load() async {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._load",
    );

    _cancel?.complete();
    final cancel = _cancel = Completer<void>();
    final generation = ++_generation;
    final client = widget.client;
    final category = widget.categoryId;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._load.closure#1",
      );
      _busy = true;
      _error = null;
      _ranking = null;
    });
    try {
      final ranking = await client.withReadPolicy(
        () {
          AppLog.instance.trace(
            "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._load.closure#2",
          );
          return XmlyRanking(client).hot(categoryId: category);
        },
        rateLimitRetries: 0,
        cancelled: cancel.future,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._load.closure#3",
        );
        _ranking = ranking;
        _busy = false;
      });
    } catch (error, stack) {
      if (!mounted || generation != _generation) return;
      AppLog.instance.write(
        AppLogLevel.warning,
        'home_ranking',
        'Home ranking load failed',
        error: error,
        stackTrace: stack,
      );
      setState(() {
        AppLog.instance.trace(
          "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._load.closure#4",
        );
        _error = '榜单暂时不可用';
        _busy = false;
      });
    }
  }

  void _openRanking() {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._openRanking",
    );

    final ranking = _ranking;
    final openAlbum = widget.onOpenAlbum;
    if (ranking == null || openAlbum == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._openRanking.closure#1",
          );
          return HomeSectionPage(section: ranking, onOpenAlbum: openAlbum);
        },
      ),
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::_HomeRankingSectionState.dispose",
    );

    _generation++;
    _cancel?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::_HomeRankingSectionState.build",
    );

    final ranking = _ranking;
    if (ranking != null && ranking.albums.isNotEmpty) {
      final albums = ranking.albums.take(9).toList();
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: AppSectionHeader(
              title: ranking.title.isEmpty ? '热播榜' : ranking.title,
              onMore: widget.onOpenAlbum == null ? null : _openRanking,
              moreLabel: '完整榜单',
            ),
          ),
          SliverList.builder(
            itemCount: albums.length,
            itemBuilder: (context, index) {
              AppLog.instance.trace(
                "lib/pages/home_ranking_section.dart::_HomeRankingSectionState.build.closure#1",
              );

              final album = albums[index];
              return AppTrackRow(
                key: ValueKey(album.id),
                rank: index + 1,
                coverUri: album.coverUrl,
                title: album.title,
                subtitle: _meta(album, ranking.stats[album.id]),
                height: AppMetric.rowHeightCover,
                onTap: widget.onOpenAlbum == null
                    ? null
                    : () {
                        AppLog.instance.trace(
                          "lib/pages/home_ranking_section.dart::_HomeRankingSectionState.build.closure#1.closure#1",
                        );
                        widget.onOpenAlbum!(album);
                      },
              );
            },
          ),
        ],
      );
    }
    final palette = AppPalette.of(context);
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppSectionHeader(title: '热播榜'),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                if (_busy)
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_error != null) ...[
                  Expanded(
                    child: Text(
                      _error!,
                      style: AppType.listSubtitle(palette),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('homeRankingRetry'),
                    onPressed: _load,
                    child: const Text('重试'),
                  ),
                ] else
                  Text('暂无上榜专辑', style: AppType.listSubtitle(palette)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One meta line: author, episode count and play count.
  String _meta(Album album, HomeAlbumStats? stats) {
    AppLog.instance.trace(
      "lib/pages/home_ranking_section.dart::_HomeRankingSectionState._meta",
    );

    final details = [
      if (album.artist.isNotEmpty) album.artist,
      if (album.total > 0) '${album.total} 集',
      if (stats?.playCount != null) '${_count(stats!.playCount!)} 播放',
    ];
    return details.join(' · ');
  }
}

String _count(int count) {
  AppLog.instance.trace("lib/pages/home_ranking_section.dart::_count");
  return count >= 100000000
      ? '${(count / 100000000).toStringAsFixed(1)}亿'
      : count >= 10000
      ? '${(count / 10000).toStringAsFixed(1)}万'
      : '$count';
}
