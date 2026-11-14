/// 全局间距与尺寸令牌。
///
/// 所有页面的边距、卡片内边距、按钮高度等必须引用这里的值，
/// 不允许在页面里散落魔法数字。
class AppSpacing {
  const AppSpacing._();

  /// 页面左右安全边距
  static const double page = 20;

  /// 卡片内边距
  static const double cardPadding = 16;

  /// 卡片之间的间距
  static const double cardGap = 12;

  /// 模块（Section）之间的间距
  static const double sectionGap = 26;

  /// 列表项之间的间距
  static const double itemGap = 10;

  /// 紧凑间距
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 20;
  static const double xxl = 28;

  /// 控件固定高度
  static const double buttonHeight = 48;
  static const double smallButtonHeight = 38;
  static const double inputHeight = 48;

  /// 图标尺寸
  static const double icon = 20;
  static const double iconLarge = 24;
  static const double iconSmall = 16;

  /// 底部导航高度（内容区，实际还会叠加系统手势区域）
  static const double bottomNavHeight = 64;

  /// 头像尺寸
  static const double avatar = 42;

  /// 页面内容最大宽度：宽屏设备上避免内容被拉得过散
  static const double maxContentWidth = 560;
}
