import 'dart:io';

import 'gguf_metadata.dart';

/// 导入前拒收模型文件的原因。
///
/// 每条都对应界面上的一句人话说明——用户看到的不能是"导入失败"四个字。
enum ModelRejectReason {
  /// 选中的文件读不到（已被删除、无权限）。
  notFound,

  /// 0 字节。
  empty,

  /// 不是 GGUF（magic 不匹配）。
  notGguf,

  /// GGUF 版本不支持。
  unsupportedVersion,

  /// 文件被截断或元数据损坏。
  damaged,

  /// 缺少架构字段，引擎无法决定怎么加载。
  noArchitecture,

  /// 剩余空间不够放下这个文件。
  insufficientSpace,

  /// 其他 IO 错误。
  unreadable,
}

/// 一次导入前检查的结果。
class ModelImportCheck {
  const ModelImportCheck._({
    this.metadata,
    this.reject,
    this.rejectDetail,
    this.warnings = const <String>[],
    this.fileBytes = 0,
  });

  const ModelImportCheck.accepted({
    required GgufMetadata metadata,
    required int fileBytes,
    List<String> warnings = const <String>[],
  }) : this._(
          metadata: metadata,
          warnings: warnings,
          fileBytes: fileBytes,
        );

  const ModelImportCheck.rejected(
    ModelRejectReason reason, {
    String? detail,
    GgufMetadata? metadata,
    int fileBytes = 0,
  }) : this._(
          reject: reason,
          rejectDetail: detail,
          metadata: metadata,
          fileBytes: fileBytes,
        );

  /// 解析到的元数据；被拒时可能为 null。
  final GgufMetadata? metadata;
  final ModelRejectReason? reject;
  final String? rejectDetail;

  /// 不阻断导入、但界面上应当说明的提醒。
  final List<String> warnings;
  final int fileBytes;

  bool get acceptable => reject == null && metadata != null;

  /// 给用户看的中文原因。
  String? get rejectMessage {
    switch (reject) {
      case null:
        return null;
      case ModelRejectReason.notFound:
        return '找不到这个文件，可能已被移动或删除';
      case ModelRejectReason.empty:
        return '文件是空的（0 字节）';
      case ModelRejectReason.notGguf:
        return '这不是 GGUF 模型文件。请选择 .gguf 格式的模型权重，'
            '而不是压缩包、配置文件或改过扩展名的其他文件';
      case ModelRejectReason.unsupportedVersion:
        return 'GGUF 版本不受支持：${rejectDetail ?? '未知'}';
      case ModelRejectReason.damaged:
        return '模型文件不完整或已损坏：${rejectDetail ?? '读取中断'}';
      case ModelRejectReason.noArchitecture:
        return '模型文件缺少架构信息，引擎无法判断如何加载';
      case ModelRejectReason.insufficientSpace:
        return '手机剩余空间不足，${rejectDetail ?? '放不下这个模型文件'}';
      case ModelRejectReason.unreadable:
        return '无法读取该文件：${rejectDetail ?? '未知错误'}';
    }
  }
}

/// 导入前检查。
///
/// 结论的措辞必须克制：**通过检查只代表"格式看起来合法、空间够"**，
/// 不代表模型一定能被引擎加载，更不代表它能正常推理。真实加载结果
/// 只能由原生层给出，界面不能把这两件事混为一谈。
class ModelImportValidator {
  const ModelImportValidator();

  /// 复制时要额外留出的余量：临时文件写入、文件系统元数据、以及留给系统
  /// 自己的缓冲。不预留的话，"刚好够"往往在复制末尾失败，还留下半个文件。
  static const int spaceMarginBytes = 64 * 1024 * 1024;

  /// 小于此值不太可能是完整的量化权重（最小的 0.5B Q4 也有约 300MB）。
  /// 只作提醒，不阻断——避免把结构合法的小文件判死。
  static const int plausibleMinBytes = 200 * 1024 * 1024;

  /// [availableBytes] 为 null 表示**读不到剩余空间**（原生桥还没实现时就是这样）。
  /// 这种情况不阻断导入，但要明确记一条提醒——宁可让用户知道"空间没查"，
  /// 也不能假装查过了。
  Future<ModelImportCheck> check({
    required File file,
    required int? availableBytes,
  }) async {
    final List<String> warnings = <String>[];

    if (!await file.exists()) {
      return const ModelImportCheck.rejected(ModelRejectReason.notFound);
    }

    final int length;
    try {
      length = await file.length();
    } on FileSystemException catch (error) {
      return ModelImportCheck.rejected(
        ModelRejectReason.unreadable,
        detail: error.osError?.message ?? error.message,
      );
    }
    if (length <= 0) {
      return const ModelImportCheck.rejected(ModelRejectReason.empty);
    }

    // 空间先查：省得把一个 1GB 文件读完元数据才发现放不下。
    if (availableBytes == null) {
      warnings.add('读不到手机剩余空间，已跳过空间检查；导入中途空间不足会失败');
    } else if (availableBytes < length + spaceMarginBytes) {
      return ModelImportCheck.rejected(
        ModelRejectReason.insufficientSpace,
        detail: '需要约 ${_mb(length + spaceMarginBytes)}，'
            '当前可用 ${_mb(availableBytes)}',
      );
    }

    GgufMetadata metadata;
    try {
      metadata = await GgufReader.readFile(file);
    } on GgufFormatException catch (error) {
      return ModelImportCheck.rejected(
        _mapFormatProblem(error.problem),
        detail: error.detail,
        fileBytes: length,
      );
    }

    if (length < plausibleMinBytes) {
      warnings.add('文件只有 ${_mb(length)}，明显小于常见量化模型，可能不是完整权重');
    }
    if (metadata.contextLength != null && metadata.contextLength! <= 0) {
      warnings.add('元数据里的上下文长度异常（${metadata.contextLength}）');
    }

    return ModelImportCheck.accepted(
      metadata: metadata,
      fileBytes: length,
      warnings: warnings,
    );
  }

  static ModelRejectReason _mapFormatProblem(GgufFormatProblem problem) {
    switch (problem) {
      case GgufFormatProblem.badMagic:
        return ModelRejectReason.notGguf;
      case GgufFormatProblem.unsupportedVersion:
        return ModelRejectReason.unsupportedVersion;
      case GgufFormatProblem.truncated:
      case GgufFormatProblem.corruptedValue:
        return ModelRejectReason.damaged;
      case GgufFormatProblem.missingArchitecture:
        return ModelRejectReason.noArchitecture;
      case GgufFormatProblem.unreadable:
        return ModelRejectReason.unreadable;
    }
  }

  static String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
}
