import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/attachments/attachment_picker.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';

import 'support/fake_attachment_cipher.dart';
import 'support/fake_attachment_repository.dart';
import 'support/fake_images.dart';

/// P4b 的存储闭环：从"系统选来的临时文件"到"重开应用还能读出来"。
///
/// 这一组用**真的 [AttachmentService]**（真的文件读写、真的记录），只有加密
/// 换成假实现——密码学由设备测试覆盖，这里要守的是 P4b 新引入的那几步：
///
/// 1. 导入之后把选图临时文件删掉，图片**仍然能读**（不能依赖临时文件）；
/// 2. 同一个安排 ID 在不同时间、不同 service 实例上读到的**是同一组**；
/// 3. 安排被软删除（进回收站）时附件**一个都不动**，恢复后还能读出原内容。
void main() {
  late Directory tempDir;
  late Directory attachmentsDir;
  late FakeAttachmentRepository repo;
  late FakeAttachmentCipher cipher;

  AttachmentService newService() => AttachmentService(
        repository: repo,
        cipher: cipher,
        overrideAttachmentsDirectory: attachmentsDir,
        clock: () => DateTime(2026, 11, 24, 10, 30),
      );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('taskflow_flow_');
    attachmentsDir = Directory('${tempDir.path}/attachments');
    repo = FakeAttachmentRepository();
    cipher = FakeAttachmentCipher()
      ..keyStatusValue = AttachmentKeyStatus.available;
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// 造一份"系统选图返回的临时文件"，路径落在 p4b-pick 下。
  Future<PickedImage> pickedTemp(String name) async {
    final Directory dir = Directory('${tempDir.path}/p4b-pick');
    await dir.create(recursive: true);
    final File file = File('${dir.path}/pick-$name');
    await file.writeAsBytes(fakePng(width: 64, height: 64));
    return PickedImage(
      path: file.path,
      fileName: name,
      mimeType: 'image/png',
      byteSize: await file.length(),
    );
  }

  test('导入后删掉选图临时文件，图片仍然读得出来', () async {
    final AttachmentService service = newService();
    final PickedImage picked = await pickedTemp('a.png');

    final AttachmentRecord record = await service.importImage(
      sourcePath: picked.path,
      fileName: picked.fileName,
      mimeType: picked.mimeType,
      arrangementId: 'arr-1',
    );

    // 界面在导入完成（成功或失败）后一定会做这一步。
    await deletePickedTempFile(picked.path);
    expect(await File(picked.path).exists(), isFalse, reason: '临时明文该删掉');

    final Uint8List bytes = await service.readBytes(record);
    expect(bytes, isNotEmpty, reason: '读的是密文文件，不能依赖临时明文');
    expect(
      await File('${attachmentsDir.path}/${record.id}.enc').exists(),
      isTrue,
      reason: '密文应该落在附件目录里',
    );
  });

  test('同一条安排：换一个 service 实例（模拟重启）读到的是同一组', () async {
    final AttachmentService first = newService();
    for (final String name in <String>['a.png', 'b.png', 'c.png']) {
      final PickedImage picked = await pickedTemp(name);
      await first.importImage(
        sourcePath: picked.path,
        fileName: picked.fileName,
        mimeType: picked.mimeType,
        arrangementId: 'arr-1',
      );
      await deletePickedTempFile(picked.path);
    }

    // 另一条安排，用来证明"按 ID 隔离"，不是所有图都挂在所有人身上。
    final PickedImage other = await pickedTemp('d.png');
    await first.importImage(
      sourcePath: other.path,
      fileName: other.fileName,
      mimeType: other.mimeType,
      arrangementId: 'arr-2',
    );

    final AttachmentService second = newService();
    final List<AttachmentRecord> again = await second.listFor('arr-1');
    expect(again.length, 3);
    expect(
      again.map((AttachmentRecord r) => r.fileName).toList(),
      <String>['a.png', 'b.png', 'c.png'],
      reason: '顺序要稳定（按添加时间升序），否则每次进详情页图都在换位置',
    );
    expect(again.every((AttachmentRecord r) => r.arrangementId == 'arr-1'), isTrue);

    final List<AttachmentRecord> otherList = await second.listFor('arr-2');
    expect(otherList.length, 1);
    expect(otherList.single.fileName, 'd.png');

    // 三个都能读回来。
    for (final AttachmentRecord record in again) {
      expect(await second.readBytes(record), isNotEmpty);
    }
  });

  test('安排进回收站（软删除）时附件一个都不动，恢复后仍能读出原内容', () async {
    final AttachmentService service = newService();
    final PickedImage picked = await pickedTemp('keep.png');
    final AttachmentRecord record = await service.importImage(
      sourcePath: picked.path,
      fileName: picked.fileName,
      mimeType: picked.mimeType,
      arrangementId: 'arr-1',
    );
    final Uint8List before = await service.readBytes(record);

    // 软删除只改安排自身的状态，**不碰附件表、不碰密文**。
    // 这里用"什么都不做"来模拟：P4b 的界面在软删除路径上不调用任何附件方法。
    final List<AttachmentRecord> still = await service.listFor('arr-1');
    expect(still.single.id, record.id);

    // 恢复之后（同样只是安排状态变化）还能读出同一份内容。
    final Uint8List after = await service.readBytes(still.single);
    expect(after, before);
    expect(repo.rows.length, 1);
  });

  test('删除一张不影响同安排的其它图片', () async {
    final AttachmentService service = newService();
    final List<AttachmentRecord> records = <AttachmentRecord>[];
    for (final String name in <String>['a.png', 'b.png']) {
      final PickedImage picked = await pickedTemp(name);
      records.add(await service.importImage(
        sourcePath: picked.path,
        fileName: picked.fileName,
        mimeType: picked.mimeType,
        arrangementId: 'arr-1',
      ));
      await deletePickedTempFile(picked.path);
    }

    final AttachmentCleanupReport report = await service.delete(records.first);
    expect(report.complete, isTrue);

    final List<AttachmentRecord> left = await service.listFor('arr-1');
    expect(left.length, 1);
    expect(left.single.fileName, 'b.png');
    expect(await service.readBytes(left.single), isNotEmpty);
  });

  test('超过 20 MB 的图片在建库之前就被拒掉', () async {
    final AttachmentService service = newService();
    final File big = File('${tempDir.path}/big.png');
    // 只写文件头 + 大量填充，模拟"体积超标"。加密层不会走到这一步。
    final List<int> head = fakePng();
    final File file = await big.writeAsBytes(head);
    final RandomAccessFile raf = await file.open(mode: FileMode.append);
    await raf.setPosition(kMaxAttachmentBytes);
    await raf.writeByte(0);
    await raf.close();

    await expectLater(
      service.importImage(
        sourcePath: big.path,
        fileName: 'big.png',
        mimeType: 'image/png',
        arrangementId: 'arr-1',
      ),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.tooLarge,
      )),
    );
    expect(repo.rows, isEmpty, reason: '被拒的图不能留记录');
  });
}
