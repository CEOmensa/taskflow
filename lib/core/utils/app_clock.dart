/// 全局可注入时钟。
///
/// 为什么要有这个东西：
/// 页面里散落 `DateTime.now()` 之后，**时间相关的逻辑几乎没法测**——
/// `flutter test` 里的 `pump(Duration)` 只推进 fake async 的计时器，
/// 不会改变 `DateTime.now()` 的返回值，所以「跨分钟刷新」「跨天刷新」
/// 这类行为在测试里永远触发不了。
///
/// 这里把「当前时间」收敛成一个可替换的函数：
/// - 生产代码永远走 [AppClock.now]，不直接写 `DateTime.now()`；
/// - 测试用 [AppClock.use] 注入一个可控时间，用 [AppClock.reset] 还原。
///
/// 注意：**这不是时区/夏令时抽象**，也不做时间源修正，
/// 只是把唯一的取时间入口收拢，便于测试。
class AppClock {
  const AppClock._();

  static DateTime Function() _provider = DateTime.now;

  /// 当前时间。业务代码统一从这里取。
  static DateTime now() => _provider();

  /// 仅供测试：替换时间源。传 `null` 表示还原为系统时间。
  static void use(DateTime Function() provider) {
    _provider = provider;
  }

  /// 仅供测试：还原为系统时间，避免影响其他用例。
  static void reset() {
    _provider = DateTime.now;
  }
}
