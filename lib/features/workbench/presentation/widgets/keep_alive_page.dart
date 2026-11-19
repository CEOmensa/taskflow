import 'package:flutter/material.dart';

/// 让 [PageView] 里的某一页在滑走之后**不被销毁**。
///
/// `PageView` 默认只保留当前页：滑到第三页再滑回来，第一页的 State 会被
/// 重建——搜索词、筛选条件、滚动位置全部归零。工作台要求「切换后保留各页
/// 的滚动位置、搜索内容和筛选状态」，所以每一页都要包一层这个。
///
/// 只做一件事：`wantKeepAlive = true`。不要在这里塞业务逻辑，
/// 它存在的唯一理由就是让 `AutomaticKeepAliveClientMixin` 生效。
class KeepAlivePage extends StatefulWidget {
  const KeepAlivePage({super.key, required this.child});

  final Widget child;

  @override
  State<KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    // 必须先调 super.build：keepAlive 的登记发生在这里。
    super.build(context);
    return widget.child;
  }
}
