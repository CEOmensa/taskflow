import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';

import 'support/fake_images.dart';

/// 附件存储层的单元测试（项目二，P4a）。
///
/// ## 为什么用假 cipher
///
/// 真实加密走 Android Keystore，`flutter test` 里没有它。但**这一层真正要守的
/// 不是密码学**（那是 `AttachmentCipherBridge` 的职责，靠设备测试），
/// 而是编排逻辑：
///
/// - 密钥缺失时不能偷偷新建，把"旧附件全废"伪装成"某张图坏了"；
/// - 导入失败不能留下孤儿密文；写库失败必须回滚文件；
/// - 读出来的内容必须能和记录对上，对不上宁可报错也不能显示错图；
/// - 删除后记录和文件都要消失，删不掉要如实报告；
/// - 清理器只碰自己写的文件，不误删有效附件、导入中的半成品、别人的文件。
///
/// ## 关于"文件删不掉"
///
/// Windows 上没有跨平台办法稳定制造"文件被占用、删除失败"。
/// 因此 [AttachmentCleanupReport.pendingFiles] 的赋值分支**没有可靠用例**，
/// 只靠代码审阅 + 孤儿清理兜底用例覆盖。docs 里如实记录，不写成"已验证"。
void main() {
  late Directory tempDir;
  late Directory attachmentsDir;
  late _FakeRepository repo;
  late _FakeCipher cipher;
  late AttachmentService service;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('taskflow_att_');
    attachmentsDir = Directory('${tempDir.path}/attachments');
    repo = _FakeRepository();
    cipher = _FakeCipher();
    service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: attachmentsDir,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> makePng({
    String name = 'photo',
    int width = 32,
    int height = 32,
    int padding = 256,
  }) async {
    final File file = File('${tempDir.path}/$name.png');
    await file.writeAsBytes(
      fakePng(width: width, height: height, padding: padding),
      flush: true,
    );
    return file;
  }

  group('导入（正常路径）', () {
    test('首次使用：允许创建密钥，写入元数据，密文不含明文', () async {
      final File source = await makePng();
      expect(cipher.keyStatusValue, AttachmentKeyStatus.absent);

      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'photo.png',
        mimeType: 'image/png',
        arrangementId: 'arr-1',
      );

      expect(cipher.lastAllowCreateKey, isTrue);
      expect(cipher.keyStatusValue, AttachmentKeyStatus.available);

      expect(record.fileName, 'photo.png');
      expect(record.mimeType, 'image/png');
      expect(record.arrangementId, 'arr-1');
      expect(record.cipherVersion, 1);
      expect(record.nonce, isNotEmpty);
      expect(record.sha256, isNotEmpty);
      expect(record.byteSize, await source.length());
      // 相对路径：不能出现绝对路径，否则重装后全部失效
      expect(record.storagePath, startsWith('$kAttachmentDirName/'));
      expect(record.storagePath, isNot(contains(tempDir.path)));
      expect(record.storagePath, endsWith(kAttachmentExtension));

      final File stored = await service.fileOf(record);
      expect(await stored.exists(), isTrue);
      // 密文开头不能还是 PNG 魔数（说明真的加密了，不是原样拷贝）
      final List<int> onDisk = await stored.readAsBytes();
      expect(onDisk.sublist(0, 4), isNot(<int>[0x89, 0x50, 0x4E, 0x47]));

      expect(repo.rows.length, 1);
    });
  });

  group('密钥生命周期（本轮修补的重点）', () {
    test('已有附件记录但密钥缺失：拒绝新建，旧记录与密文都保留', () async {
      final File source = await makePng();
      final AttachmentRecord old = await service.importImage(
        sourcePath: source.path,
        fileName: 'old.png',
        mimeType: 'image/png',
      );
      final File oldFile = await service.fileOf(old);
      expect(await oldFile.exists(), isTrue);

      // 模拟密钥被系统清掉
      cipher.keyStatusValue = AttachmentKeyStatus.absent;

      final File source2 = await makePng(name: 'new');
      await expectLater(
        service.importImage(
          sourcePath: source2.path,
          fileName: 'new.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.keyMissing,
        )),
      );

      // 关键：不许建新密钥
      expect(cipher.keyStatusValue, AttachmentKeyStatus.absent);
      expect(cipher.lastAllowCreateKey, isFalse);
      // 旧记录与旧密文必须完好
      expect(repo.rows.containsKey(old.id), isTrue);
      expect(await oldFile.exists(), isTrue);
      // 也没有留下新文件
      expect((await _filesIn(attachmentsDir)).length, 1);
      expect(repo.rows.length, 1);
    });

    test('记录被误删但密文还在、密钥缺失：仍拒绝新建', () async {
      await attachmentsDir.create(recursive: true);
      final File leftover =
          File('${attachmentsDir.path}/att-1700000000000000-abcd.enc');
      await leftover.writeAsBytes(<int>[1, 2, 3], flush: true);
      cipher.keyStatusValue = AttachmentKeyStatus.absent;

      expect(await service.canCreateKey(), isFalse);

      final File source = await makePng();
      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'x.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.keyMissing,
        )),
      );
      // 残留密文不能被删：它是"曾存在过附件"的唯一证据
      expect(await leftover.exists(), isTrue);
    });

    test('密钥永久失效：添加与读取都报 keyInvalid，不新建', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'old.png',
        mimeType: 'image/png',
      );
      cipher.keyStatusValue = AttachmentKeyStatus.invalid;

      expect(await service.canCreateKey(), isFalse);

      await expectLater(
        service.readBytes(record),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.keyInvalid,
        )),
      );

      final File source2 = await makePng(name: 'new2');
      await expectLater(
        service.importImage(
          sourcePath: source2.path,
          fileName: 'new2.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.keyInvalid,
        )),
      );
      expect(repo.rows.length, 1);
    });

    test('没有任何附件时允许创建（首次使用的判据）', () async {
      expect(await service.canCreateKey(), isTrue);
    });
  });

  group('导入（拒绝路径）', () {
    test('超过 20 MB 直接拒绝，不落盘也不入库', () async {
      final File source = File('${tempDir.path}/big.png');
      // 写合法 PNG 头，再用稀疏写入把长度撑到超限
      final Uint8List head = fakePng(width: 32, height: 32);
      final RandomAccessFile handle = await source.open(mode: FileMode.write);
      await handle.writeFrom(head);
      await handle.setPosition(kMaxAttachmentBytes);
      await handle.writeByte(0);
      await handle.close();

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'big.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.tooLarge,
        )),
      );

      expect(repo.rows, isEmpty);
      expect(await _filesIn(attachmentsDir), isEmpty);
    });

    test('非图片 MIME 拒绝', () async {
      final File source = File('${tempDir.path}/a.pdf');
      await source.writeAsBytes(utf8.encode('%PDF-1.4'), flush: true);

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'a.pdf',
          mimeType: 'application/pdf',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.unsupportedType,
        )),
      );
      expect(await _filesIn(attachmentsDir), isEmpty);
    });

    test('自称 image/png 但文件头不是图片 → 拒绝，不落盘', () async {
      final File source = File('${tempDir.path}/fake.png');
      await source.writeAsBytes(utf8.encode('not an image at all'), flush: true);

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'fake.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.unsupportedType,
        )),
      );
      expect(repo.rows, isEmpty);
      expect(await _filesIn(attachmentsDir), isEmpty);
    });

    test('像素尺寸异常的图片被拒绝（解压炸弹）', () async {
      final File source =
          await makePng(width: 30000, height: 30000, padding: 64);

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'bomb.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.tooLarge,
        )),
      );
      expect(repo.rows, isEmpty);
    });

    test('源文件不存在时报 notFound', () async {
      await expectLater(
        service.importImage(
          sourcePath: '${tempDir.path}/missing.png',
          fileName: 'missing.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.notFound,
        )),
      );
    });

    test('加密失败不留孤儿文件，也不入库', () async {
      cipher.failEncrypt = true;
      final File source = await makePng();

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'x.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>()),
      );

      expect(repo.rows, isEmpty);
      expect(await _filesIn(attachmentsDir), isEmpty);
    });

    test('写库失败回滚已写下的密文文件', () async {
      repo.failSave = true;
      final File source = await makePng();

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'x.png',
          mimeType: 'image/png',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.database,
        )),
      );

      // 关键：文件必须被删掉，否则磁盘上躺着一份没人认识的密文
      expect(await _filesIn(attachmentsDir), isEmpty);
      expect(repo.rows, isEmpty);
    });
  });

  group('读取（错误必须可区分）', () {
    test('正常往返：解出来的字节与原始一致', () async {
      final File source = await makePng(padding: 512);
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'r.png',
        mimeType: 'image/png',
      );

      final Uint8List bytes = await service.readBytes(record);
      expect(bytes, orderedEquals(await source.readAsBytes()));
    });

    test('密文被篡改 → authTagFailed（不是 notFound，也不是 corrupt）', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 't.png',
        mimeType: 'image/png',
      );
      cipher.tamperedPaths.add((await service.fileOf(record)).path);

      await expectLater(
        service.readBytes(record),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.authTagFailed,
        )),
      );
    });

    test('记录 nonce 与文件头不符 → corrupt（记录指向了别的文件）', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'n.png',
        mimeType: 'image/png',
      );

      await expectLater(
        service.readBytes(record.copyWith(nonce: 'AAAAAAA=')),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.corrupt,
        )),
      );
    });

    test('明文哈希与记录不符 → authTagFailed（内容不是这条记录的图）', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'h.png',
        mimeType: 'image/png',
      );

      final AttachmentRecord mismatch = AttachmentRecord(
        id: record.id,
        arrangementId: record.arrangementId,
        fileName: record.fileName,
        mimeType: record.mimeType,
        byteSize: record.byteSize,
        sha256: 'deadbeef',
        nonce: record.nonce,
        cipherVersion: record.cipherVersion,
        storagePath: record.storagePath,
        createdAt: record.createdAt,
      );

      await expectLater(
        service.readBytes(mismatch),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.authTagFailed,
        )),
      );
    });

    test('文件已被清掉 → notFound', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'gone.png',
        mimeType: 'image/png',
      );
      await (await service.fileOf(record)).delete();

      await expectLater(
        service.readBytes(record),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.notFound,
        )),
      );
    });
  });

  group('删除（三种语义里的"永久删除"）', () {
    test('单条：记录与文件同时消失，报告完整', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'd.png',
        mimeType: 'image/png',
      );
      final File stored = await service.fileOf(record);

      final AttachmentCleanupReport report = await service.delete(record);

      expect(report.rowsRemoved, 1);
      expect(report.filesRemoved, 1);
      expect(report.complete, isTrue);
      expect(repo.rows, isEmpty);
      expect(await stored.exists(), isFalse);
    });

    test('重复删除幂等，不抛异常', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'idem.png',
        mimeType: 'image/png',
      );
      await service.delete(record);
      final AttachmentCleanupReport second = await service.delete(record);
      expect(second.rowsRemoved, 1);
      // 文件本来就不在了，不算删失败
      expect(second.complete, isTrue);
      expect(second.filesRemoved, 0);
    });

    test('按安排删除：只删这条安排下的图片', () async {
      final File a1 = await makePng(name: 'a1');
      final File a2 = await makePng(name: 'a2');
      final File b1 = await makePng(name: 'b1');
      final AttachmentRecord ra1 = await service.importImage(
          sourcePath: a1.path,
          fileName: 'a1.png',
          mimeType: 'image/png',
          arrangementId: 'A');
      final AttachmentRecord ra2 = await service.importImage(
          sourcePath: a2.path,
          fileName: 'a2.png',
          mimeType: 'image/png',
          arrangementId: 'A');
      final AttachmentRecord rb1 = await service.importImage(
          sourcePath: b1.path,
          fileName: 'b1.png',
          mimeType: 'image/png',
          arrangementId: 'B');

      final AttachmentCleanupReport report =
          await service.deleteForArrangement('A');

      expect(report.rowsRemoved, 2);
      expect(report.filesRemoved, 2);
      expect(repo.rows.keys, <String>[rb1.id]);
      expect(await (await service.fileOf(ra1)).exists(), isFalse);
      expect(await (await service.fileOf(ra2)).exists(), isFalse);
      expect(await (await service.fileOf(rb1)).exists(), isTrue);
    });

    test('清空数据：全部记录与文件都消失', () async {
      for (int i = 0; i < 3; i++) {
        final File f = await makePng(name: 'c$i');
        await service.importImage(
            sourcePath: f.path, fileName: 'c$i.png', mimeType: 'image/png');
      }
      final AttachmentCleanupReport report = await service.deleteAll();
      expect(report.rowsRemoved, 3);
      expect(report.filesRemoved, 3);
      expect(repo.rows, isEmpty);
      expect(await _filesIn(attachmentsDir), isEmpty);
    });
  });

  group('对账：安排没了，附件不能变成永久垃圾', () {
    test('指向已不存在安排的记录被删；arrangementId 为空的不动', () async {
      final File f1 = await makePng(name: 'r1');
      final File f2 = await makePng(name: 'r2');
      final File f3 = await makePng(name: 'r3');
      final AttachmentRecord orphan = await service.importImage(
          sourcePath: f1.path,
          fileName: 'r1.png',
          mimeType: 'image/png',
          arrangementId: 'gone');
      final AttachmentRecord alive = await service.importImage(
          sourcePath: f2.path,
          fileName: 'r2.png',
          mimeType: 'image/png',
          arrangementId: 'alive');
      final AttachmentRecord unattached = await service.importImage(
          sourcePath: f3.path, fileName: 'r3.png', mimeType: 'image/png');

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async => id == 'alive',
      );

      expect(report.rowsRemoved, 1);
      expect(report.filesRemoved, 1);
      expect(repo.rows.keys.toSet(), <String>{alive.id, unattached.id});
      expect(await (await service.fileOf(orphan)).exists(), isFalse);
      expect(await (await service.fileOf(alive)).exists(), isTrue);
      expect(await (await service.fileOf(unattached)).exists(), isTrue);
    });

    test('探测本身抛异常时保守跳过，不删记录', () async {
      final File f = await makePng(name: 'p');
      await service.importImage(
          sourcePath: f.path,
          fileName: 'p.png',
          mimeType: 'image/png',
          arrangementId: 'x');

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async => throw StateError('boom'),
      );

      expect(report.rowsRemoved, 0);
      expect(repo.rows.length, 1);
    });
  });

  group('孤儿清理的安全边界', () {
    test('未被引用的旧文件被删，被引用的保留', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
          sourcePath: source.path,
          fileName: 'keep.png',
          mimeType: 'image/png');
      final File kept = await service.fileOf(record);

      final File orphan =
          File('${attachmentsDir.path}/att-1700000000000000-0001.enc');
      await orphan.writeAsBytes(<int>[1, 2, 3], flush: true);
      await orphan
          .setLastModified(DateTime.now().subtract(const Duration(days: 2)));

      final AttachmentCleanupReport report = await service.purgeOrphans();

      expect(report.filesRemoved, 1);
      expect(report.complete, isTrue);
      expect(await kept.exists(), isTrue);
      expect(await orphan.exists(), isFalse);
    });

    test('保护窗口内的新文件不删（可能是正在导入的）', () async {
      await attachmentsDir.create(recursive: true);
      final File fresh =
          File('${attachmentsDir.path}/att-1700000000000000-0002.enc');
      await fresh.writeAsBytes(<int>[1, 2, 3], flush: true);

      final AttachmentCleanupReport report =
          await service.purgeOrphans(minAge: const Duration(hours: 1));

      expect(report.filesRemoved, 0);
      expect(await fresh.exists(), isTrue);
    });

    test('不属于本功能的文件一律不碰', () async {
      await attachmentsDir.create(recursive: true);
      final File foreign1 = File('${attachmentsDir.path}/notes.txt');
      final File foreign2 = File('${attachmentsDir.path}/IMG_0001.jpg');
      final File foreign3 = File('${attachmentsDir.path}/att-abc.enc');
      for (final File f in <File>[foreign1, foreign2, foreign3]) {
        await f.writeAsBytes(<int>[1, 2, 3], flush: true);
        await f.setLastModified(
            DateTime.now().subtract(const Duration(days: 9)));
      }

      final AttachmentCleanupReport report = await service.purgeOrphans();

      expect(report.filesRemoved, 0);
      expect(await foreign1.exists(), isTrue);
      expect(await foreign2.exists(), isTrue);
      expect(await foreign3.exists(), isTrue);
    });

    test('残留的 .part 半成品在保护期后被清掉', () async {
      await attachmentsDir.create(recursive: true);
      final File part =
          File('${attachmentsDir.path}/att-1700000000000000-0003.enc.part');
      await part.writeAsBytes(<int>[9, 9], flush: true);
      await part
          .setLastModified(DateTime.now().subtract(const Duration(days: 1)));

      final AttachmentCleanupReport report = await service.purgeOrphans();

      expect(report.filesRemoved, 1);
      expect(await part.exists(), isFalse);
    });

    test('目录不存在时返回空报告，不抛异常', () async {
      if (await attachmentsDir.exists()) {
        await attachmentsDir.delete(recursive: true);
      }
      final AttachmentCleanupReport report = await service.purgeOrphans();
      expect(report.filesRemoved, 0);
      expect(report.complete, isTrue);
    });
  });

  group('中断点（进程在某一步被杀之后的世界）', () {
    test('只写了 .part（加密中途被杀）→ 保护期后被回收', () async {
      await attachmentsDir.create(recursive: true);
      final File part =
          File('${attachmentsDir.path}/att-1700000000000000-0004.enc.part');
      await part.writeAsBytes(<int>[0x54, 0x01], flush: true);
      await part
          .setLastModified(DateTime.now().subtract(const Duration(hours: 2)));

      await service.purgeOrphans();
      expect(await part.exists(), isFalse);
      expect(repo.rows, isEmpty);
    });

    test('密文写完、数据库提交前被杀 → 密文被回收，不留半条记录', () async {
      await attachmentsDir.create(recursive: true);
      final File enc =
          File('${attachmentsDir.path}/att-1700000000000000-0005.enc');
      await enc.writeAsBytes(<int>[0x54, 0x01, 1, 2, 3], flush: true);
      await enc
          .setLastModified(DateTime.now().subtract(const Duration(hours: 2)));

      final AttachmentCleanupReport report = await service.purgeOrphans();
      expect(report.filesRemoved, 1);
      expect(await enc.exists(), isFalse);
      expect(repo.rows, isEmpty);
    });

    test('数据库提交后、返回成功前被杀 → 记录与文件都在，清理器不动它', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
          sourcePath: source.path,
          fileName: 'committed.png',
          mimeType: 'image/png');
      final File stored = await service.fileOf(record);

      // 把文件做旧，排除保护窗口的影响
      await stored
          .setLastModified(DateTime.now().subtract(const Duration(days: 3)));
      final AttachmentCleanupReport report = await service.purgeOrphans();

      expect(report.filesRemoved, 0);
      expect(await stored.exists(), isTrue);
      expect(repo.rows.length, 1);
    });

    test('删除记录后、删文件前被杀 → 文件由清理器回收', () async {
      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
          sourcePath: source.path,
          fileName: 'half.png',
          mimeType: 'image/png');
      final File stored = await service.fileOf(record);

      // 模拟"只删了记录就断了"
      repo.rows.remove(record.id);
      await stored
          .setLastModified(DateTime.now().subtract(const Duration(days: 3)));

      final AttachmentCleanupReport report = await service.purgeOrphans();
      expect(report.filesRemoved, 1);
      expect(await stored.exists(), isFalse);
    });

    test('清理与导入同时进行：刚写下的文件在保护窗口内，不会被删', () async {
      // 先跑一次清理（目录可能还不存在）
      await service.purgeOrphans();

      final File source = await makePng();
      final AttachmentRecord record = await service.importImage(
          sourcePath: source.path,
          fileName: 'racing.png',
          mimeType: 'image/png');

      // 立刻再清理：此时文件 mtime 是"刚刚"，必须留在保护窗口里
      final AttachmentCleanupReport report = await service.purgeOrphans();
      expect(report.filesRemoved, 0);
      expect(await (await service.fileOf(record)).exists(), isTrue);
    });
  });
}

Future<List<FileSystemEntity>> _filesIn(Directory dir) async {
  if (!await dir.exists()) {
    return const <FileSystemEntity>[];
  }
  return dir.list().toList();
}

/// 假加密器：可逆 XOR + 可控的密钥状态。
///
/// 不是密码学，只是"能把明文字节变成另一串字节并且能变回来"，
/// 用来验证存储层的编排，而不是验证加密强度。
class _FakeCipher implements AttachmentCipher {
  static const int _key = 0x5A;

  AttachmentKeyStatus keyStatusValue = AttachmentKeyStatus.absent;

  bool failEncrypt = false;
  bool failDecrypt = false;
  bool lastAllowCreateKey = false;

  /// 这些路径下的密文模拟"认证标签失败"。
  final Set<String> tamperedPaths = <String>{};

  /// 记录每个文件"应有的" nonce，用于模拟文件被替换。
  final Map<String, String> nonces = <String, String>{};

  int _seq = 0;

  /// 确定性的"摘要"：真实 SHA-256 在 Dart 标准库没有，
  /// 而本项目坚持零第三方依赖，所以用一个足够区分内容的替代品。
  static String digestOf(List<int> bytes) {
    int a = 0x811c9dc5;
    for (final int b in bytes) {
      a = ((a ^ b) * 0x01000193) & 0xFFFFFFFF;
    }
    return a.toRadixString(16).padLeft(8, '0') +
        bytes.length.toRadixString(16).padLeft(8, '0');
  }

  @override
  Future<AttachmentKeyStatus> keyStatus() async => keyStatusValue;

  @override
  Future<EncryptedAttachment> encryptFile({
    required String sourcePath,
    required String targetPath,
    required bool allowCreateKey,
  }) async {
    lastAllowCreateKey = allowCreateKey;

    if (keyStatusValue == AttachmentKeyStatus.invalid) {
      throw const AttachmentException(
          AttachmentFailure.keyInvalid, 'key invalid');
    }
    if (keyStatusValue == AttachmentKeyStatus.absent) {
      if (!allowCreateKey) {
        // 与原生层一致：没有许可就不建，直接报密钥缺失。
        throw const AttachmentException(
            AttachmentFailure.keyMissing, 'key missing');
      }
      keyStatusValue = AttachmentKeyStatus.available;
    }
    if (failEncrypt) {
      throw const AttachmentException(AttachmentFailure.io, 'encrypt failed');
    }

    final Uint8List plain = await File(sourcePath).readAsBytes();
    final Uint8List cipherBytes = Uint8List(plain.length);
    for (int i = 0; i < plain.length; i++) {
      cipherBytes[i] = plain[i] ^ _key;
    }
    await File(targetPath).writeAsBytes(cipherBytes, flush: true);

    _seq++;
    final String nonce = base64Encode(List<int>.filled(12, _seq & 0xFF));
    nonces[targetPath] = nonce;

    return EncryptedAttachment(
      nonce: nonce,
      sha256: digestOf(plain),
      plainSize: plain.length,
      cipherSize: cipherBytes.length,
    );
  }

  @override
  Future<DecryptedAttachment> decryptFile(String path) async {
    if (keyStatusValue == AttachmentKeyStatus.invalid) {
      throw const AttachmentException(
          AttachmentFailure.keyInvalid, 'key invalid');
    }
    if (keyStatusValue == AttachmentKeyStatus.absent) {
      throw const AttachmentException(
          AttachmentFailure.keyMissing, 'key missing');
    }
    if (failDecrypt || tamperedPaths.contains(path)) {
      throw const AttachmentException(
          AttachmentFailure.authTagFailed, 'tag mismatch');
    }

    final Uint8List cipherBytes = await File(path).readAsBytes();
    final Uint8List plain = Uint8List(cipherBytes.length);
    for (int i = 0; i < cipherBytes.length; i++) {
      plain[i] = cipherBytes[i] ^ _key;
    }
    return DecryptedAttachment(
      bytes: plain,
      nonce: nonces[path] ?? '',
      sha256: digestOf(plain),
    );
  }
}

/// 内存里的附件仓储。
class _FakeRepository implements AttachmentRepository {
  final Map<String, AttachmentRecord> rows = <String, AttachmentRecord>{};
  bool failSave = false;

  @override
  Future<List<AttachmentRecord>> loadAll() async => rows.values.toList();

  @override
  Future<List<AttachmentRecord>> forArrangement(String arrangementId) async =>
      rows.values
          .where((AttachmentRecord r) => r.arrangementId == arrangementId)
          .toList();

  @override
  Future<AttachmentRecord?> findById(String id) async => rows[id];

  @override
  Future<void> save(AttachmentRecord record) async {
    if (failSave) {
      throw StateError('db write failed');
    }
    rows[record.id] = record;
  }

  @override
  Future<void> delete(String id) async {
    rows.remove(id);
  }

  @override
  Future<void> deleteForArrangement(String arrangementId) async {
    rows.removeWhere(
        (_, AttachmentRecord r) => r.arrangementId == arrangementId);
  }
}
