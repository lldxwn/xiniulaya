import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";

/// A 40dp recessed search field: sunken fill, no visible border, accent focus.
class AppSearchField extends StatefulWidget {
  const AppSearchField({
    this.controller,
    this.hintText = '搜索',
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.focusNode,
    this.maxLength,
    this.textInputAction,
    super.key,
  });

  final TextEditingController? controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Hard limit on the query length; no counter is rendered when set.
  final int? maxLength;

  /// Keyboard action key, for example [TextInputAction.search].
  final TextInputAction? textInputAction;

  @override
  State<AppSearchField> createState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_search_field.dart::AppSearchField.createState",
    );
    return _AppSearchFieldState();
  }
}

class _AppSearchFieldState extends State<AppSearchField> {
  late final TextEditingController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_search_field.dart::_AppSearchFieldState.initState",
    );

    super.initState();
    _controller = widget.controller ?? TextEditingController();
    _ownsController = widget.controller == null;
    _controller.addListener(_textChanged);
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/common/widgets/app_search_field.dart::_AppSearchFieldState.dispose",
    );

    _controller.removeListener(_textChanged);
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _textChanged() {
    AppLog.instance.trace(
      "lib/common/widgets/app_search_field.dart::_AppSearchFieldState._textChanged",
    );

    if (!mounted) return;
    setState(() {
      AppLog.instance.trace(
        "lib/common/widgets/app_search_field.dart::_AppSearchFieldState._textChanged.closure#1",
      );
    });
  }

  void _clear() {
    AppLog.instance.trace(
      "lib/common/widgets/app_search_field.dart::_AppSearchFieldState._clear",
    );

    _controller.clear();
    widget.onChanged?.call('');
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_search_field.dart::_AppSearchFieldState.build",
    );

    final palette = AppPalette.of(context);
    final maxLength = widget.maxLength;
    return SizedBox(
      height: AppMetric.fieldHeight,
      child: TextField(
        controller: _controller,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        maxLength: maxLength,
        textInputAction: widget.textInputAction,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        textAlignVertical: TextAlignVertical.center,
        style: TextStyle(fontSize: 14, height: 1.2, color: palette.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          constraints: const BoxConstraints.tightFor(
            height: AppMetric.fieldHeight,
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 0),
          hintText: widget.hintText,
          hintStyle: TextStyle(
            fontSize: 14,
            height: 1.2,
            color: palette.textFaint,
          ),
          counterText: maxLength == null ? null : '',
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 18,
            color: palette.textFaint,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 36,
          ),
          suffixIcon: _controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清空',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  onPressed: _clear,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: palette.textFaint,
                  ),
                ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 36,
          ),
        ),
      ),
    );
  }
}
