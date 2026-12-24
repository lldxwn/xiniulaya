import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_log.dart';
import '../theme.dart';

/// A titled group of rows — a white card with a 1px hairline, matching the
/// v7 design language "white stays clean, hierarchy comes from strokes".
/// Rows are separated by 1px hairlines; no shadow, no tinted well.
class AppGroup extends StatelessWidget {
  const AppGroup({
    required this.children,
    this.title,
    this.note,
    this.padding = const EdgeInsets.symmetric(horizontal: 2),
    super.key,
  });

  final String? title;
  final String? note;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::AppGroup.build",
    );
    final palette = AppPalette.of(context);
    final rows = <Widget>[];
    for (var index = 0; index < children.length; index++) {
      if (index > 0) {
        rows.add(
          Divider(
            height: 1,
            thickness: 1,
            indent: 14,
            endIndent: 14,
            color: palette.hairline,
          ),
        );
      }
      rows.add(children[index]);
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
              child: Text(
                title!,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  letterSpacing: .2,
                  color: palette.textSecondary,
                ),
              ),
            ),
          // Material（而不是 DecoratedBox）：ListTile 的墨水与背景要画在
          // 最近的 Material 上，否则 debug 下会抛
          // “ListTile background color may be invisible” 断言并红屏。
          Material(
            color: palette.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppMetric.radiusCard),
              side: BorderSide(color: palette.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
              child: Text(
                note!,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: palette.textFaint,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Equal-width segmented switch with a sliding light pill.
///
/// Replaces [SegmentedButton] in sheets: the Material default is 48dp tall with
/// an outlined container, which read as a second header rather than a switch.
class AppSegmentedControl<T> extends StatelessWidget {
  const AppSegmentedControl({
    required this.options,
    required this.selected,
    required this.onChanged,
    this.height = 40,
    super.key,
  });

  /// Label paired with its value, in display order.
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T>? onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::AppSegmentedControl.build",
    );
    final palette = AppPalette.of(context);
    final enabled = onChanged != null;
    return Opacity(
      opacity: enabled ? 1 : .55,
      child: Container(
        height: height,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: palette.sunken,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            for (final option in options)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: option.$1 == selected,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: enabled && option.$1 != selected
                        ? () {
                            AppLog.instance.trace(
                              "lib/common/widgets/app_controls.dart::AppSegmentedControl.build.closure#1",
                            );
                            onChanged!(option.$1);
                          }
                        : null,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: option.$1 == selected
                            ? palette.raised
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: option.$1 == selected
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: .06),
                                  blurRadius: 6,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Text(
                        option.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.2,
                          fontWeight: option.$1 == selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: option.$1 == selected
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Single row of equal-width choice chips that always fill the available width.
///
/// The selected chip is filled with the accent). Labels scale down instead of
/// wrapping, so five shortcuts always stay on one line on narrow phones and at
/// large system font sizes.
class AppChoiceChips extends StatelessWidget {
  const AppChoiceChips({
    required this.labels,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  /// One label per index; [selected] is the index, or -1 for none.
  final List<String> labels;
  final int selected;
  final ValueChanged<int>? onSelected;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::AppChoiceChips.build",
    );
    final palette = AppPalette.of(context);
    return Row(
      children: [
        for (var index = 0; index < labels.length; index++) ...[
          if (index > 0) const SizedBox(width: 7),
          Expanded(
            child: Semantics(
              button: true,
              selected: index == selected,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onSelected == null
                    ? null
                    : () {
                        AppLog.instance.trace(
                          "lib/common/widgets/app_controls.dart::AppChoiceChips.build.closure#1",
                        );
                        onSelected!(index);
                      },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: index == selected
                        ? palette.accentSoft
                        : palette.raised,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: index == selected
                          ? palette.accent.withValues(alpha: .45)
                          : palette.hairlineStrong,
                    ),
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        labels[index],
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.2,
                          fontWeight: index == selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: index == selected
                              ? palette.accent
                              : palette.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Label plus value row used by every settings surface.
class AppFieldRow extends StatelessWidget {
  const AppFieldRow({
    required this.title,
    required this.child,
    this.caption,
    this.onTap,
    this.padding = const EdgeInsets.fromLTRB(14, 12, 10, 12),
    super.key,
  });

  final String title;
  final String? caption;
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::AppFieldRow.build",
    );
    final palette = AppPalette.of(context);
    final content = Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                if (caption != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    caption!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: palette.textFaint,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          child,
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }
}

/// 1-second stepper with an inline editable value, plus 0–90s quick presets.
///
/// The previous implementation wrapped a [TextFormField] with a floating label
/// inside a shrunk card; on 360dp the label escaped its box and overlapped the
/// inheritance caption. Here the label is a sibling row and the field has no
/// decoration at all.
class AppSecondsStepper extends StatefulWidget {
  const AppSecondsStepper({
    required this.title,
    required this.caption,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.presets = const [0, 15, 30, 60, 90],
    this.enabled = true,
    this.captionActionLabel,
    this.onCaptionAction,
    super.key,
  });

  final String title;
  final String caption;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  /// Preset values in seconds; 0 renders as 不跳过.
  final List<int> presets;
  final bool enabled;

  /// Inline link on the caption line, e.g. 恢复继承. Kept on one line so the
  /// row height never changes when it appears or disappears.
  final String? captionActionLabel;
  final VoidCallback? onCaptionAction;

  @override
  State<AppSecondsStepper> createState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::AppSecondsStepper.createState",
    );
    return _AppSecondsStepperState();
  }
}

class _AppSecondsStepperState extends State<AppSecondsStepper> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.value}',
  );
  late final FocusNode _focus = FocusNode();
  bool _invalid = false;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.initState",
    );
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState._focusChanged",
    );
    if (mounted)
      setState(() {
        AppLog.instance.trace(
          "lib/common/widgets/app_controls.dart::_AppSecondsStepperState._focusChanged.closure#1",
        );
      });
  }

  @override
  void didUpdateWidget(covariant AppSecondsStepper oldWidget) {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.didUpdateWidget",
    );
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value && !_focus.hasFocus) {
      _controller.text = '${widget.value}';
      _invalid = false;
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.dispose",
    );
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState._commit",
    );
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed < widget.min || parsed > widget.max) {
      setState(() {
        AppLog.instance.trace(
          "lib/common/widgets/app_controls.dart::_AppSecondsStepperState._commit.closure#1",
        );
        _invalid = true;
      });
      _controller.text = '${widget.value}';
      _focus.unfocus();
      return;
    }
    setState(() {
      AppLog.instance.trace(
        "lib/common/widgets/app_controls.dart::_AppSecondsStepperState._commit.closure#2",
      );
      _invalid = false;
    });
    _focus.unfocus();
    if (parsed != widget.value) widget.onChanged(parsed);
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.build",
    );
    final palette = AppPalette.of(context);
    final value = widget.value;
    final enabled = widget.enabled;
    Widget keyButton({
      required IconData icon,
      required String tooltip,
      required VoidCallback? onTap,
    }) {
      AppLog.instance.trace(
        "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.build.keyButton",
      );
      return Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          enabled: onTap != null,
          label: tooltip,
          child: Material(
            color: palette.raised,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: palette.hairlineStrong),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              child: SizedBox(
                width: 40,
                height: 38,
                child: Icon(
                  icon,
                  size: 19,
                  color: onTap == null
                      ? palette.textFaint
                      : palette.textPrimary,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final stacked = MediaQuery.textScalerOf(context).scale(14) > 19;
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14.5,
            height: 1.3,
            fontWeight: FontWeight.w500,
            color: palette.textPrimary,
          ),
        ),
        const SizedBox(height: 3),
        if (_invalid)
          Text(
            '请输入 ${widget.min}–${widget.max} 之间的秒数',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.3,
              color: palette.accent,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          )
        else
          Row(
            children: [
              Flexible(
                child: Text(
                  widget.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.3,
                    color: palette.textFaint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (widget.captionActionLabel != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onCaptionAction,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text(
                      widget.captionActionLabel!,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        color: palette.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
    final stepper = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        keyButton(
          icon: Icons.remove_rounded,
          tooltip: '${widget.title}减少 1 秒',
          onTap: !enabled || value <= widget.min
              ? null
              : () {
                  AppLog.instance.trace(
                    "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.build.closure#1",
                  );
                  widget.onChanged(value - 1);
                },
        ),
        const SizedBox(width: 6),
        Container(
          width: 84,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: palette.raised,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _focus.hasFocus
                  ? palette.accent.withValues(alpha: .55)
                  : palette.hairlineStrong,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  enabled: enabled,
                  textAlign: TextAlign.center,
                  textInputAction: TextInputAction.done,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(4),
                  ],
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    constraints: BoxConstraints(minHeight: 20),
                  ),
                  onTap: () {
                    AppLog.instance.trace(
                      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.build.closure#2",
                    );
                    _controller.selection = TextSelection(
                      baseOffset: 0,
                      extentOffset: _controller.text.length,
                    );
                  },
                  onSubmitted: (_) {
                    AppLog.instance.trace(
                      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.build.closure#3",
                    );
                    _commit();
                  },
                  onEditingComplete: _commit,
                ),
              ),
              Text(
                '秒',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.2,
                  color: palette.textFaint,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        keyButton(
          icon: Icons.add_rounded,
          tooltip: '${widget.title}增加 1 秒',
          onTap: !enabled || value >= widget.max
              ? null
              : () {
                  AppLog.instance.trace(
                    "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.build.closure#4",
                  );
                  widget.onChanged(value + 1);
                },
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (stacked) ...[
            label,
            const SizedBox(height: 10),
            stepper,
          ] else
            Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: 8),
                stepper,
              ],
            ),
          const SizedBox(height: 10),
          AppChoiceChips(
            labels: [
              for (final seconds in widget.presets)
                seconds == 0 ? '不跳过' : '$seconds 秒',
            ],
            selected: widget.presets.indexOf(value),
            onSelected: !enabled
                ? null
                : (index) {
                    AppLog.instance.trace(
                      "lib/common/widgets/app_controls.dart::_AppSecondsStepperState.build.closure#5",
                    );
                    widget.onChanged(widget.presets[index]);
                  },
          ),
        ],
      ),
    );
  }
}
