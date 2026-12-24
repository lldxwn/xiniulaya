import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/xmly_experience.dart';
import '../common/theme.dart';
import '../common/widgets/app_section_header.dart';
import '../common/widgets/logged_network_image.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';

/// Renders a home section as a quiet grid of albums.
///
/// The grid paints no background: whitespace separates sections, covers carry
/// the color, and every label uses the shared type scale.
class HomeAlbumSection extends StatefulWidget {
  const HomeAlbumSection({
    required this.section,
    required this.onOpenAlbum,
    this.onMore,
    this.moreLabel = '更多',
    this.showHeading = true,
    this.headingOverride,
    super.key,
  });

  final HomeSection section;
  final ValueChanged<Album>? onOpenAlbum;
  final VoidCallback? onMore;
  final String moreLabel;
  final bool showHeading;

  /// v7 第04屏把第一条横滑叫「换一批」，其余仍用频道给的标题。
  final String? headingOverride;

  @override
  State<HomeAlbumSection> createState() => _HomeAlbumSectionState();
}

class _HomeAlbumSectionState extends State<HomeAlbumSection> {
  int _batch = 0;
  bool _refreshing = false;

  @override
  void didUpdateWidget(covariant HomeAlbumSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section &&
        oldWidget.section.title != widget.section.title) {
      _batch = 0;
    }
  }

  List<Album> get _albums {
    final source = widget.section.albums;
    if (widget.headingOverride == null || source.length < 2) return source;
    final step = source.length > 8 ? 4 : 1;
    final offset = (_batch * step) % source.length;
    if (offset == 0) return source;
    return [...source.skip(offset), ...source.take(offset)];
  }

  Future<void> _nextBatch() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (!mounted) return;
    setState(() {
      _batch += 1;
      _refreshing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/home_album_section.dart::HomeAlbumSection.build",
    );

    final section = widget.section;
    final palette = AppPalette.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final cover = 104.0 * math.min(1.25, scaler.scale(16) / 16);
    final extent =
        cover +
        6 +
        (scaler.scale(12.5) * 1.3).ceilToDouble() +
        4 +
        (scaler.scale(9.5) * 1.35).ceilToDouble();
    return SliverMainAxisGroup(
      slivers: [
        if (widget.showHeading)
          SliverToBoxAdapter(
            child: AppSectionHeader(
              title:
                  widget.headingOverride ??
                  (section.isRanking
                      ? '排行榜 · ${section.title}'
                      : section.title),
              onTitleTap: widget.headingOverride == null ? null : _nextBatch,
              busy: _refreshing,
              onMore: widget.onMore,
              moreLabel: widget.moreLabel,
            ),
          ),
        SliverToBoxAdapter(
          child: SizedBox(
            height: extent,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: _albums.length,
              separatorBuilder: (_, _) => const SizedBox(width: 11),
              itemBuilder: (context, index) {
                AppLog.instance.trace(
                  "lib/pages/home_album_section.dart::HomeAlbumSection.build.closure#1",
                );
                final album = _albums[index];
                return SizedBox(
                  width: cover,
                  child: _AlbumCard(
                    key: ValueKey(album.id),
                    album: album,
                    stats: section.stats[album.id],
                    coverSize: cover,
                    palette: palette,
                    onTap: widget.onOpenAlbum == null
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/home_album_section.dart::HomeAlbumSection.build.closure#1.closure#1",
                            );
                            widget.onOpenAlbum!(album);
                          },
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 纵向专辑行：56 封面 + 标题 + 主播/集数，用于「全部专辑」等整页列表。
class HomeAlbumRow extends StatelessWidget {
  const HomeAlbumRow({
    required this.album,
    required this.onTap,
    this.stats,
    super.key,
  });

  final Album album;
  final HomeAlbumStats? stats;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/home_album_section.dart::HomeAlbumRow.build",
    );
    final palette = AppPalette.of(context);
    final meta = [
      if (album.artist.isNotEmpty)
        album.artist
      else if (stats?.playCount != null)
        '${_count(stats!.playCount!)} 播放',
      if (album.total > 0) '全 ${album.total} 集',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            AppCoverImage(
              uri: album.coverUrl,
              size: 56,
              borderRadius: BorderRadius.circular(10),
              fallback: Icon(Icons.album_outlined, color: palette.textFaint),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    album.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.3,
                        color: palette.textFaint,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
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
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.album,
    required this.stats,
    required this.coverSize,
    required this.palette,
    required this.onTap,
    super.key,
  });

  final Album album;
  final HomeAlbumStats? stats;
  final double coverSize;
  final AppPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/home_album_section.dart::_AlbumCard.build",
    );

    final stats = this.stats;
    // 设计稿只有一行副行：主播 · 全 N 集（或播放量）。
    final meta = [
      if (album.artist.isNotEmpty)
        album.artist
      else if (stats?.playCount != null)
        '${_count(stats!.playCount!)} 播放',
      if (album.total > 0) '全 ${album.total} 集',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: SizedBox.square(
              dimension: coverSize,
              child: ColoredBox(color: palette.sunken, child: _cover()),
            ),
          ),
          const SizedBox(height: 6),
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
              height: 1.35,
              color: palette.textFaint,
            ),
          ),
        ],
      ),
    );
  }

  Widget _cover() {
    return AppCoverImage(
      uri: album.coverUrl,
      size: coverSize,
      fallback: Icon(Icons.album_outlined, color: palette.textFaint),
    );
  }
}

String _count(int count) {
  AppLog.instance.trace("lib/pages/home_album_section.dart::_count");
  return count >= 100000000
      ? '${(count / 100000000).toStringAsFixed(1)}亿'
      : count >= 10000
      ? '${(count / 10000).toStringAsFixed(1)}万'
      : '$count';
}
