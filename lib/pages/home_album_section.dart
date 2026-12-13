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
class HomeAlbumSection extends StatelessWidget {
  const HomeAlbumSection({
    required this.section,
    required this.onOpenAlbum,
    this.onMore,
    this.moreLabel = '更多',
    this.showHeading = true,
    super.key,
  });

  final HomeSection section;
  final ValueChanged<Album>? onOpenAlbum;
  final VoidCallback? onMore;
  final String moreLabel;
  final bool showHeading;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/home_album_section.dart::HomeAlbumSection.build",
    );

    final scaler = MediaQuery.textScalerOf(context);
    final showCover = MediaQuery.sizeOf(context).width >= 320;
    return SliverMainAxisGroup(
      slivers: [
        if (showHeading)
          SliverToBoxAdapter(
            child: AppSectionHeader(
              title: section.isRanking
                  ? '排行榜 · ${section.title}'
                  : section.title,
              onMore: onMore,
              moreLabel: moreLabel,
            ),
          ),
        SliverLayoutBuilder(
          builder: (context, constraints) {
            AppLog.instance.trace(
              "lib/pages/home_album_section.dart::HomeAlbumSection.build.closure#1",
            );

            final width = constraints.crossAxisExtent;
            final gap = width >= 840 ? 12.0 : 10.0;
            final scale = math.max(1.0, scaler.scale(16) / 16);
            final minimumWidth = width >= 720
                ? 180.0
                : width >= 480
                ? 148.0
                : 124.0;
            final columns = math.max(
              1,
              ((width + gap) / (minimumWidth * scale + gap)).floor(),
            );
            final cardWidth = (width - gap * (columns - 1)) / columns;
            final coverSize = cardWidth - 4;
            // Paragraph heights round up; reserve the same whole logical pixels.
            final titleHeight = (scaler.scale(15) * 1.35 * 2).ceilToDouble();
            final subtitleHeight = (scaler.scale(12) * 1.35).ceilToDouble();
            final metaHeight = (scaler.scale(11) * 1.3).ceilToDouble();
            final extent =
                (showCover ? coverSize + 6 : 0) +
                titleHeight +
                subtitleHeight +
                metaHeight +
                16;
            return SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: gap,
                mainAxisSpacing: 12,
                mainAxisExtent: extent,
              ),
              itemCount: section.albums.length,
              itemBuilder: (context, index) {
                AppLog.instance.trace(
                  "lib/pages/home_album_section.dart::HomeAlbumSection.build.closure#1.closure#1",
                );

                final album = section.albums[index];
                return _AlbumCard(
                  key: ValueKey(album.id),
                  album: album,
                  stats: section.stats[album.id],
                  coverSize: coverSize,
                  titleHeight: titleHeight,
                  showCover: showCover,
                  onTap: onOpenAlbum == null
                      ? null
                      : () {
                          AppLog.instance.trace(
                            "lib/pages/home_album_section.dart::HomeAlbumSection.build.closure#1.closure#1.closure#1",
                          );
                          onOpenAlbum!(album);
                        },
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.album,
    required this.stats,
    required this.coverSize,
    required this.titleHeight,
    required this.showCover,
    required this.onTap,
    super.key,
  });

  final Album album;
  final HomeAlbumStats? stats;
  final double coverSize, titleHeight;
  final bool showCover;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/home_album_section.dart::_AlbumCard.build",
    );

    final palette = AppPalette.of(context);
    final stats = this.stats;
    final details = [
      if (album.total > 0) '${album.total} 集',
      if (stats?.playCount != null)
        '${_count(stats!.playCount!)} 播放'
      else if (stats?.subscribeCount != null)
        '${_count(stats!.subscribeCount!)} 订阅',
      if (stats?.finished == true) '完结',
      if (stats?.score != null) '${stats!.score!.toStringAsFixed(1)} 分',
    ];
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppMetric.radiusRow),
      hoverColor: palette.accent.withValues(alpha: .05),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showCover) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppMetric.radiusCover),
              child: SizedBox.square(
                dimension: coverSize,
                child: ColoredBox(
                  color: palette.sunken,
                  child: _cover(palette),
                ),
              ),
            ),
            const SizedBox(height: 6),
          ],
          SizedBox(
            height: titleHeight,
            child: Text(
              album.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.listTitle(palette),
            ),
          ),
          Text(
            album.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.listSubtitle(palette),
          ),
          const SizedBox(height: 2),
          Text(
            details.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.caption(palette),
          ),
        ],
      ),
    );
  }

  Widget _cover(AppPalette palette) {
    AppLog.instance.trace(
      "lib/pages/home_album_section.dart::_AlbumCard._cover",
    );

    final uri = album.coverUrl;
    if (uri == null) {
      return Icon(Icons.album_outlined, color: palette.textFaint);
    }
    return Image(
      image: LoggedNetworkImage(uri.toString()),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) {
        AppLog.instance.trace(
          "lib/pages/home_album_section.dart::_AlbumCard._cover.closure#1",
        );
        return Icon(Icons.album_outlined, color: palette.textFaint);
      },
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
