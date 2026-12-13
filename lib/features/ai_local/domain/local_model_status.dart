import 'package:flutter/foundation.dart';

/// 本地模型的四级状态。
///
/// 这四级是**刻意分开**的，因为它们在用户眼里是四件不同的事：
///
/// | 级别 | 含义 | 能做什么 |
/// |---|---|---|
/// | [absent] | 没有模型文件 | 什么都不能 |
/// | [fileOk] | 文件在位，GGUF 头与架构解析通过 | **仍然不能推理**，引擎没加载过 |
/// | [engineReady] | 原生引擎真的加载成功（拿到句柄） | 理论上能跑，还没跑过 |
/// | [verified] | 一次合成推理真的产出了 token | 才允许对用户说"可用" |
///
/// 把 [fileOk] 显示成"可用"是这类功能最常见的谎：文件是 GGUF 不代表这个
/// 架构被当前引擎支持、不代表内存装得下、不代表能解码。
enum LocalModelStage {
  /// 没有模型。
  absent,

  /// 正在导入（复制 / 校验中）。
  importing,

  /// 文件在位且格式检查通过，但引擎尚未加载。
  fileOk,

  /// 正在加载引擎。
  loading,

  /// 引擎已加载，尚未验证推理。
  engineReady,

  /// 已验证：至少跑通了一次推理。
  verified,

  /// 上一次操作失败。文件可能仍在。
  failed,
}

@immutable
class LocalModelStatus {
  const LocalModelStatus({
    this.filePresent = false,
    this.fileChecked = false,
    this.engineLoaded = false,
    this.inferenceVerified = false,
    this.importing = false,
    this.loading = false,
    this.failure,
    this.contextLength = 0,
    this.loadMillis = 0,
    this.inferenceMillis = 0,
  });

  /// 文件存在。
  final bool filePresent;

  /// 文件通过格式检查（GGUF 头、版本、架构可读）。
  final bool fileChecked;

  /// 原生引擎加载成功。
  final bool engineLoaded;

  /// 至少一次合成推理成功产出 token。
  final bool inferenceVerified;

  final bool importing;
  final bool loading;
  final String? failure;
  final int contextLength;
  final int loadMillis;

  /// 最近一次测试推理的耗时（毫秒）。0 = 没跑过，**不是"跑了但很快"**。
  ///
  /// 放在状态里而不是页面里：卸载/换模型之后必须一起消失，否则界面会
  /// 出现"完成一次测试推理 · 耗时 644 ms"却没打勾的自相矛盾。
  final int inferenceMillis;

  /// 只有跑到"推理验证成功"才算可用。**这是唯一的口径。**
  bool get usable => engineLoaded && inferenceVerified;

  LocalModelStage get stage {
    if (importing) {
      return LocalModelStage.importing;
    }
    if (loading) {
      return LocalModelStage.loading;
    }
    if (!filePresent) {
      return failure == null ? LocalModelStage.absent : LocalModelStage.failed;
    }
    if (engineLoaded && inferenceVerified) {
      return LocalModelStage.verified;
    }
    if (engineLoaded) {
      return LocalModelStage.engineReady;
    }
    if (failure != null && !fileChecked) {
      return LocalModelStage.failed;
    }
    if (fileChecked) {
      return LocalModelStage.fileOk;
    }
    return failure == null ? LocalModelStage.absent : LocalModelStage.failed;
  }

  /// 给用户看的一句话。宁可啰嗦，也不把"检查通过"说成"可用"。
  String get label {
    switch (stage) {
      case LocalModelStage.absent:
        return failure ?? '还没有导入模型';
      case LocalModelStage.importing:
        return '正在导入模型文件…';
      case LocalModelStage.fileOk:
        return '模型文件已就位，格式检查通过（尚未加载，暂时不能推理）';
      case LocalModelStage.loading:
        return '正在加载模型到内存…';
      case LocalModelStage.engineReady:
        return '引擎已加载，尚未验证推理（点"验证一次"确认能跑）';
      case LocalModelStage.verified:
        return '模型可用（已跑通一次本地推理）';
      case LocalModelStage.failed:
        return failure ?? '本地模型不可用';
    }
  }

  LocalModelStatus copyWith({
    bool? filePresent,
    bool? fileChecked,
    bool? engineLoaded,
    bool? inferenceVerified,
    bool? importing,
    bool? loading,
    String? failure,
    bool clearFailure = false,
    int? contextLength,
    int? loadMillis,
    int? inferenceMillis,
  }) {
    return LocalModelStatus(
      filePresent: filePresent ?? this.filePresent,
      fileChecked: fileChecked ?? this.fileChecked,
      engineLoaded: engineLoaded ?? this.engineLoaded,
      inferenceVerified: inferenceVerified ?? this.inferenceVerified,
      importing: importing ?? this.importing,
      loading: loading ?? this.loading,
      failure: clearFailure ? null : (failure ?? this.failure),
      contextLength: contextLength ?? this.contextLength,
      loadMillis: loadMillis ?? this.loadMillis,
      inferenceMillis: inferenceMillis ?? this.inferenceMillis,
    );
  }

  @override
  String toString() => 'LocalModelStatus(file=$filePresent, checked=$fileChecked, '
      'loaded=$engineLoaded, verified=$inferenceVerified, stage=${stage.name})';
}
