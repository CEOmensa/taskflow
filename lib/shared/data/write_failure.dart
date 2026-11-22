/// 本地写入失败的统一异常（项目二，R1 修复）。
///
/// ## 为什么要单独一个异常类型
///
/// write-through 之后，「数据库没写成功」和「业务门禁拒绝」是两件完全不同的事：
///
/// | 情形 | 返回 | 界面该做什么 |
/// |---|---|---|
/// | 业务门禁拒绝（消息在回收站、安排已删除……） | `false` / `null` | 说清原因，不做动画 |
/// | 数据库提交失败（磁盘满、库损坏、句柄失效） | 抛 [LocalWriteException] | 说「本地保存失败」，界面退回原状态 |
///
/// 如果两者都返回 `false`，调用方只能写一个含糊的「操作失败」，
/// 用户无法判断该重试还是该放弃。分开之后，页面文案才能是准确的。
///
/// ## 为什么不用 `String`
///
/// 异常里带的是原始错误对象（可能是 `DatabaseException`），
/// 但**不把它拼进用户可见文案**——里面可能有 SQL 片段和文件路径。
/// 页面只拿 [userMessage]，技术细节留给日志。
library;

import '../../core/constants/app_strings.dart';

class LocalWriteException implements Exception {
  const LocalWriteException(this.operation, this.cause);

  /// 触发失败的动作名，例如 `toggle`、`save`、`delete`。只用于日志。
  final String operation;

  /// 底层原始错误。**不要**直接展示给用户。
  final Object cause;

  /// 给用户看的一句话。明确说「没有生效」，避免用户以为已经保存。
  static const String message = AppStrings.writeFailed;

  String get userMessage => message;

  @override
  String toString() => 'LocalWriteException($operation): ${cause.runtimeType}';
}
