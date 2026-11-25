/// 测试用的纯内存附件网关（创建带图流程用）。
///
/// 与 `attachment_ui_test.dart` 里那份相比只保留"创建"链路要用的四个动作：
/// 界面在创建时只做 `importImage`，撤销时做 `listFor + delete`。
library;

import 'dart:typed_data';

import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';

class FakeAttachmentGateway implements AttachmentGateway {
  final List<AttachmentRecord> records = <AttachmentRecord>[];

  /// 非空时 `importImage` 抛这个异常（模拟某张图存不上）。
  AttachmentException? importError;

  /// 只让**第 N 次**导入失败（从 1 开始）；null 表示每次都失败。
  int? failAt;

  int importCalls = 0;
  int deleteCalls = 0;
  final List<String> importedPaths = <String>[];
  final List<String?> importedArrangementIds = <String?>[];

  int _seq = 0;

  @override
  Future<List<AttachmentRecord>> listFor(String arrangementId) async {
    return records
        .where((AttachmentRecord r) => r.arrangementId == arrangementId)
        .toList(growable: false);
  }

  @override
  Future<AttachmentRecord> importImage({
    required String sourcePath,
    required String fileName,
    required String mimeType,
    String? arrangementId,
  }) async {
    importCalls++;
    importedPaths.add(sourcePath);
    importedArrangementIds.add(arrangementId);
    final AttachmentException? error = importError;
    final int? at = failAt;
    if (error != null && (at == null || importCalls == at)) {
      throw error;
    }
    _seq++;
    final AttachmentRecord record = AttachmentRecord(
      id: 'att-$_seq',
      arrangementId: arrangementId ?? '',
      fileName: fileName,
      mimeType: mimeType,
      byteSize: 1024,
      sha256: 'deadbeef',
      storagePath: 'attachments/att-$_seq.enc',
      createdAt: DateTime(2026, 11, 15, 15, 30, _seq),
    );
    records.add(record);
    return record;
  }

  @override
  Future<Uint8List> readBytes(AttachmentRecord record) async {
    // 一个合法的 1×1 PNG。创建链路不解码它，但别返回空字节假装成功。
    return Uint8List.fromList(<int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    ]);
  }

  @override
  Future<AttachmentCleanupReport> delete(AttachmentRecord record) async {
    deleteCalls++;
    records.removeWhere((AttachmentRecord r) => r.id == record.id);
    return const AttachmentCleanupReport(rowsRemoved: 1, filesRemoved: 1);
  }
}
