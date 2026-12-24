import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";
import "logged_network_image.dart";

/// A flat list row: no card, no elevation, no border.
///
/// Rows are separated by whitespace only. A selected row is tinted with
/// [AppPalette.accentSoft] and rounded, which is the single exception allowed
/// by the redesign.
class AppListRow extends StatelessWidget {
  const AppListRow({
    required this.title,
    this.subtitle,
    this.coverUri,
    this.leading,
    this.trailing,
    this.onTap,
    this.height = AppMetric.rowHeight,
    this.selected = false,
    this.titleMaxLines = 2,
    this.showChevron = false,
    super.key,
  });

  final String title;
  final String? subtitle;

  /// Remote cover; rendered as a 48dp square with an 8dp corner.
  final Uri? coverUri;

  /// Optional slot before the cover, for example [AppRankBadge].
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final double height;
  final bool selected;
  final int titleMaxLines;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_list_row.dart::AppListRow.build",
    );

    final palette = AppPalette.of(context);
    final radius = BorderRadius.circular(AppMetric.radiusRow);
    final subtitle = this.subtitle;
    return Semantics(
      selected: selected,
      button: onTap != null,
      child: Material(
        color: selected ? palette.accentSoft : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Row(
              children: [
                if (leading != null) ...[leading!, const SizedBox(width: 8)],
                if (coverUri != null) ...[
                  _cover(palette),
                  // v7 列表行：46 封面 + 11 间距。
                  const SizedBox(width: 11),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: titleMaxLines,
                        overflow: TextOverflow.ellipsis,
                        // v7 主行 12.5/600。
                        style: AppType.listTitle(palette)
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // v7 副行 10/ink3。
                          style: AppType.listSubtitle(palette)
                              .copyWith(fontSize: 10, color: palette.textFaint),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                if (showChevron)
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: palette.textFaint,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cover(AppPalette palette) {
    AppLog.instance.trace(
      "lib/common/widgets/app_list_row.dart::AppListRow._cover",
    );

    final uri = coverUri;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: 46,
        child: ColoredBox(
          color: palette.sunken,
          child: uri == null
              ? Icon(Icons.album_outlined, size: 20, color: palette.textFaint)
              : Image(
                  image: LoggedNetworkImage(uri.toString()),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) {
                    AppLog.instance.trace(
                      "lib/common/widgets/app_list_row.dart::AppListRow._cover.closure#1",
                    );
                    return Icon(
                      Icons.album_outlined,
                      size: 20,
                      color: palette.textFaint,
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// A compact ordinal seal used by ranking lists.
class AppRankBadge extends StatelessWidget {
  const AppRankBadge({required this.rank, this.width = 22, super.key});

  final int rank;
  final double width;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_list_row.dart::AppRankBadge.build",
    );

    final palette = AppPalette.of(context);
    final top = rank <= 3;
    return SizedBox(
      width: width,
      child: Text(
        '$rank'.padLeft(2, '0'),
        textAlign: TextAlign.center,
        maxLines: 1,
        style: AppType.caption(palette).copyWith(
          fontSize: 12,
          fontWeight: top ? FontWeight.w600 : FontWeight.w400,
          color: top ? palette.accent : palette.textFaint,
        ),
      ),
    );
  }
}

/// A row for a track or album inside a chart: rank seal, cover, title, meta.
class AppTrackRow extends StatelessWidget {
  const AppTrackRow({
    required this.title,
    this.subtitle,
    this.coverUri,
    this.rank,
    this.trailing,
    this.onTap,
    this.height = AppMetric.rowHeightCover,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Uri? coverUri;
  final int? rank;
  final Widget? trailing;
  final VoidCallback? onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_list_row.dart::AppTrackRow.build",
    );

    final rank = this.rank;
    return AppListRow(
      title: title,
      subtitle: subtitle,
      coverUri: coverUri,
      leading: rank == null ? null : AppRankBadge(rank: rank),
      trailing: trailing,
      onTap: onTap,
      height: height,
    );
  }
}
