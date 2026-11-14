/// 后续业务模块统一使用的错误抽象。
///
/// 项目一只定义类型与展示文案，不实现数据库 / 网络异常链路；
/// ErrorView 通过 [message] 拿到可读文案即可。
class AppFailure implements Exception {
  const AppFailure(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => 'AppFailure(${code ?? 'unknown'}): $message';

  static const AppFailure featureUnavailable = AppFailure(
    '该功能将在后续版本开放',
    code: 'feature_unavailable',
  );
}

/// 尚未开放的功能占位异常，供后续模块接入时复用。
class AppFeatureUnavailable extends AppFailure {
  const AppFeatureUnavailable(String featureName)
      : super('$featureName 将在后续版本开放', code: 'feature_unavailable');
}
