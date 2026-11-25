/// 创建安排时「待选图片 → 加密入库」的公共编排（V2.12）。
///
/// 这里只放两个入口都要用的事：
/// 1. [DiscardTempFile] 的类型定义；
/// 2. 安排落库之后逐张导入 / 取消时清理 / 撤销时清库的窄接口函数。
///
/// 界面仍然只负责「选、看、移除」，加密存储只走 [AttachmentGateway]。
/// 抽出来是为了让「快速添加」和「消息转清单」共用同一份失败记账，
/// 不在两个面板里各写一套。
library;

import '../../../data/attachments/attachment_picker.dart';
import '../../../data/attachments/attachment_service.dart';
import '../../../data/models/persistence_models.dart';
import '../../../data/security/attachment_cipher.dart';

/// 删掉一张还没入库的临时图片。
///
/// 做成可注入函数是为了让 `flutter test` 的 FakeAsync 不被真实文件 I/O 卡住。
typedef DiscardTempFile = Future<void> Function(String path);

/// 逐张导入的结果。
///
/// [imported] / [failed] 记的是**传入列表里的序号（从 0 开始）**，
/// 展示给用户时才 +1 说「第几张」；文件名里可能有隐私信息，不播报。
class PickedImageImportReport {
  const PickedImageImportReport({
    required this.imported,
    required this.failed,
    this.firstError,
  });

  final List<int> imported;
  final List<int> failed;

  /// 第一条失败原因（已经是可直接展示的中文）。
  ///
  /// 只报「第几张没存上」不够：密钥不可用、空间不足、格式不对要给用户不同
  /// 的下一步动作，所以把附件服务的异常说明一并带上来。
  final String? firstError;

  bool get complete => failed.isEmpty;
}

/// 把选好的图逐张加密入库，一张失败不影响其它张。
///
/// 三条承诺：
/// 1. 每张成功或失败后都删该张临时明文；
/// 2. 返回准确的成功 / 失败序号，不把部分失败说成全部成功；
/// 3. 不重建安排、不自动重试——重试由调用方按失败序号决定。
Future<PickedImageImportReport> importPickedImages({
  required AttachmentGateway? gateway,
  required String arrangementId,
  required List<PickedImage> images,
  required DiscardTempFile discardTemp,
  Iterable<int>? onlyIndexes,

  /// 失败的图片是否立刻删临时明文。
  ///
  /// 快速添加面板提交后就关闭，失败图没人再持有，必须立刻删；
  /// 消息转清单面板会保留失败项供用户重试，传 false 让临时文件留到
  /// 重试成功或用户取消面板，避免「提示失败却再也点不到那张图」。
  bool discardFailed = true,
}) async {
  final List<int> indexes = onlyIndexes?.toList() ??
      List<int>.generate(images.length, (int i) => i);
  final List<int> imported = <int>[];
  final List<int> failed = <int>[];
  String? firstError;
  for (final int index in indexes) {
    final PickedImage image = images[index];
    try {
      if (gateway == null) {
        throw const AttachmentException(
          AttachmentFailure.database,
          '附件功能当前不可用',
        );
      }
      await gateway.importImage(
        sourcePath: image.path,
        fileName: image.fileName,
        mimeType: image.mimeType,
        arrangementId: arrangementId,
      );
      imported.add(index);
    } catch (error) {
      failed.add(index);
      firstError ??= error is AttachmentException
          ? error.userMessage
          : '图片保存失败，请重试';
    }
    // 清理失败不能把已经导入成功的一张说成失败。
    if (imported.contains(index) || discardFailed) {
      try {
        await discardTemp(image.path);
      } catch (_) {
        // deletePickedTempFile 本身不抛；注入的实现抛了也不能掩盖导入结果。
      }
    }
  }
  return PickedImageImportReport(
    imported: imported,
    failed: failed,
    firstError: firstError,
  );
}

/// 安排还没写进去时，清掉全部待选图片（只是临时明文）。
Future<void> discardPickedImages(
  List<PickedImage> images,
  DiscardTempFile discardTemp,
) async {
  for (final PickedImage image in images) {
    await discardTemp(image.path);
  }
}

/// 撤销新建时清掉这条安排名下的附件。
///
/// 走窄接口 `listFor + delete`，不碰运维级批量删除；删不掉不阻塞撤销，
/// 残留密文由启动对账按 `orphaned_at` 兜底。
Future<void> purgeAttachments(
  AttachmentGateway? gateway,
  String arrangementId,
) async {
  if (gateway == null) {
    return;
  }
  try {
    final List<AttachmentRecord> records = await gateway.listFor(arrangementId);
    for (final AttachmentRecord record in records) {
      await gateway.delete(record);
    }
  } catch (_) {
    // 不阻塞撤销，也不声称已经清干净。
  }
}

/// 把成功 / 失败序号翻译成用户能读懂的一句话。
///
/// [prefix] 是「安排已保存」那句；图片结果必须接在后面说清，
/// 不能用一句「已保存」盖掉丢图。
String describeImageImport(String prefix, PickedImageImportReport report) {
  if (report.imported.isEmpty && report.failed.isEmpty) {
    return prefix;
  }
  if (report.failed.isEmpty) {
    return '$prefix · ${report.imported.length} 张图片已加密保存';
  }
  final String which = report.failed.length == 1
      ? '第 ${report.failed.single + 1} 张'
      : '第 ${report.failed.map((int i) => i + 1).join('、')} 张';
  return '$prefix；但$which图片没存上（共 '
      '${report.imported.length + report.failed.length} 张）：'
      '${report.firstError ?? '请重试'}，可以在这条安排的详情页重新添加';
}
