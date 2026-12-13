import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../services/app_log.dart';

/// The same account-owned actions remain visible on album detail surfaces.
///
/// Two buttons, one weight: a quiet 订阅 on the left and a full-width ink
/// 开始播放 on the right. The previous version used #FF414A for both the label
/// and the fill, which fought the cover art and read as an error state.
class AlbumActionBar extends StatelessWidget {
  const AlbumActionBar({
    required this.subscribed,
    required this.subscriptionBusy,
    required this.onSubscribe,
    required this.playLabel,
    required this.onPlay,
    this.subscriptionError,
    this.playBusy = false,
    super.key,
  });

  final bool? subscribed;
  final bool subscriptionBusy, playBusy;
  final String? subscriptionError;
  final String playLabel;
  final VoidCallback? onSubscribe, onPlay;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/album_action_bar.dart::AlbumActionBar.build",
    );
    final palette = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? palette.textPrimary : const Color(0xFF14161A);
    final onInk = dark ? const Color(0xFF14161A) : Colors.white;
    final done = subscribed == true;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.raised,
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (subscriptionError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        subscriptionError!,
                        style: TextStyle(fontSize: 12, color: palette.accent),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  Row(
                    children: [
                      SizedBox(
                        width: 104,
                        child: Material(
                          color: done ? palette.sunken : palette.accentSoft,
                          borderRadius: BorderRadius.circular(11),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(11),
                            onTap: subscriptionBusy ? null : onSubscribe,
                            child: SizedBox(
                              height: 46,
                              child: Center(
                                child: subscriptionBusy
                                    ? SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: palette.accent,
                                        ),
                                      )
                                    : Text(
                                        done ? '已订阅' : '订阅',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          height: 1.2,
                                          fontWeight: FontWeight.w600,
                                          color: done
                                              ? palette.textFaint
                                              : palette.accent,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Material(
                          color: ink,
                          borderRadius: BorderRadius.circular(11),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(11),
                            onTap: playBusy ? null : onPlay,
                            child: SizedBox(
                              height: 46,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (playBusy)
                                    SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: onInk,
                                      ),
                                    )
                                  else
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      size: 21,
                                      color: onInk,
                                    ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      playLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        height: 1.2,
                                        fontWeight: FontWeight.w600,
                                        color: onInk,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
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
