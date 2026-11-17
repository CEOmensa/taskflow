import 'package:flutter/material.dart';

import '../colors.dart';
import 'app_text_field.dart';

/// 统一搜索栏（搜索图标 + 输入框 + 一键清空）。
///
/// 为什么要单独抽一个：V2.1 之前任务页和消息页各写了一个「带放大镜的输入框」，
/// 两处的图标大小、清空按钮、提示文案全不一样——用户看不出这是同一个功能，
/// 改样式还得改两遍（验收清单「组件与复用」那一条点的就是这个）。
///
/// 约定：
/// - **有字才出现清空按钮**，没字时右侧留空，不摆一个点了没反应的图标；
/// - 清空只清输入框并回调空串，**不动筛选状态**——「清空搜索」和「重置筛选」
///   是两件事，混在一起会让用户以为自己把筛选也丢了；
/// - 需要额外动作（例如任务页的「关闭搜索」）时用 [trailing] 覆盖右侧按钮。
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.autofocus = false,
    this.trailing,
    this.textInputAction = TextInputAction.search,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final bool autofocus;

  /// 覆盖右侧按钮。给 null 时是默认的「一键清空」。
  final Widget? trailing;

  final TextInputAction textInputAction;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (BuildContext context, TextEditingValue value, Widget? _) {
        final bool hasText = value.text.isNotEmpty;
        final Widget? suffix = trailing ??
            (hasText
                ? IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: palette.textHint,
                    ),
                    tooltip: '清空搜索',
                    onPressed: () {
                      controller.clear();
                      onChanged('');
                    },
                  )
                : null);

        return AppTextField(
          controller: controller,
          hintText: hintText,
          prefixIcon: Icons.search_rounded,
          textInputAction: textInputAction,
          autofocus: autofocus,
          onChanged: onChanged,
          suffix: suffix,
        );
      },
    );
  }
}
