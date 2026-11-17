/// 全局间距与尺寸令牌（Spacing & Sizing）。
///
/// 依据《TaskFlow UI/UX 设计规范 V1.0》第 6 节：
/// 建立 **4pt** 倍数网格系统，杜绝随意写死的像素值。
/// 所有页面的边距、卡片内边距、按钮高度等必须引用这里的值。
class AppSpacing {
  const AppSpacing._();

  /// 页面左右安全边距（Page Margin）— 规范统一 20dp
  static const double page = 20;

  /// 卡片内边距（Card Padding）— 规范统一 16dp
  static const double cardPadding = 16;

  /// 卡片之间的间距
  static const double cardGap = 12;

  /// 模块（Section）之间的间距 — 规范 24dp
  static const double sectionGap = 24;

  /// 标题与内容之间的间距 — 规范 12dp
  static const double titleContentGap = 12;

  /// 列表项之间的间距
  static const double itemGap = 8;

  /// 4pt 网格基础刻度
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  /// 控件固定高度
  static const double buttonHeight = 48;
  static const double smallButtonHeight = 40;
  static const double inputHeight = 48;

  /// 图标尺寸
  static const double icon = 24;
  static const double iconLarge = 24;
  static const double iconSmall = 16;

  /// 底部导航高度（内容区，实际还会叠加系统手势区域 SafeArea.bottom）
  static const double bottomNavHeight = 64;

  /// 头像尺寸
  static const double avatar = 40;

  /// 页面内容最大宽度：宽屏 Android 平板/大屏上内容居中留白，防止拉伸变形
  static const double maxContentWidth = 600;
}
