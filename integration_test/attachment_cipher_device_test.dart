import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';

/// 附件加密的**设备级**验证（项目二，P4a）。
///
/// ## 为什么必须跑在设备上
///
/// 单元测试用的是假 cipher，只能证明"编排逻辑对"。真正决定安全性的那部分
/// ——Android Keystore 里的密钥、AES-256-GCM 的密文、GCM 认证标签——
/// 只有真机/模拟器上的原生实现才能验证。
///
/// ## 跑法
///
/// ```
/// flutter test integration_test/attachment_cipher_device_test.dart -d emulator-5554
/// ```
///
/// ## 这份测试要证明什么
///
/// 1. **密文不是明文**：磁盘上的文件里找不到原始字节；
/// 2. **能原样解回来**：字节完全一致，nonce 与 SHA-256 与加密时返回的一致；
/// 3. **头部格式固定**：密文大小 = 明文 + 14（头）+ 16（GCM tag）；
/// 4. **篡改必被发现**：改动密文任意一处，解密必须抛 CORRUPT，
///    而不是"解出一段乱码然后显示给用户"；
/// 5. **记录与文件错配能被发现**：把 nonce 换掉，读取必须报损坏；
/// 6. **删除真的删掉**：数据库行和磁盘文件同时消失。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AttachmentCipher cipher;

  setUp(() async {
    cipher = PlatformAttachmentCipher();
    tempDir = await Directory.systemTemp.createTemp('taskflow_att_it_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('真实 AES-GCM 往返：密文不含明文，解密字节完全一致', (WidgetTester tester) async {
    // 用一段可辨认的字节，便于在密文里"搜"明文
    final List<int> plain = List<int>.generate(64 * 1024, (int i) => i % 251);
    final File source = File('${tempDir.path}/plain.bin');
    await source.writeAsBytes(plain, flush: true);

    final File target = File('${tempDir.path}/cipher.bin');
    final EncryptedAttachment encrypted = await cipher.encryptFile(
      sourcePath: source.path,
      targetPath: target.path,
    );

    expect(await target.exists(), isTrue);
    // 头部 2 字节 + 12 字节 IV + 密文 + 16 字节 tag
    expect(encrypted.plainSize, plain.length);
    expect(await target.length(), plain.length + 14 + 16);
    expect(encrypted.nonce, isNotEmpty);
    expect(encrypted.sha256, hasLength(64));

    // 磁盘上必须不是明文
    final Uint8List onDisk = await target.readAsBytes();
    expect(_containsRun(onDisk, plain.sublist(0, 32)), isFalse,
        reason: '密文文件里出现了明文的前 32 字节，说明根本没有加密');
    // 头部魔数 'T' + 版本 1
    expect(onDisk[0], 0x54);
    expect(onDisk[1], 0x01);

    // 解密
    final DecryptedAttachment decrypted = await cipher.decryptFile(target.path);
    expect(decrypted.bytes.length, plain.length);
    expect(decrypted.bytes, orderedEquals(plain));
    expect(decrypted.nonce, encrypted.nonce);
    expect(decrypted.sha256, encrypted.sha256);

    // 每次加密的 IV 必须不同，否则 GCM 的安全性直接崩掉
    final File target2 = File('${tempDir.path}/cipher2.bin');
    final EncryptedAttachment again = await cipher.encryptFile(
      sourcePath: source.path,
      targetPath: target2.path,
    );
    expect(again.nonce, isNot(encrypted.nonce),
        reason: '两次加密用了同一个 IV，GCM 会泄露明文');
  });

  testWidgets('篡改密文必定被 GCM 认证标签拦下', (WidgetTester tester) async {
    final File source = File('${tempDir.path}/plain2.bin');
    await source.writeAsBytes(List<int>.generate(4096, (int i) => i % 97), flush: true);
    final File target = File('${tempDir.path}/cipher2.bin');
    await cipher.encryptFile(sourcePath: source.path, targetPath: target.path);

    // 翻转密文中间的一个字节（跳过 14 字节头）
    final Uint8List bytes = await target.readAsBytes();
    final int index = 14 + (bytes.length - 14) ~/ 2;
    bytes[index] = bytes[index] ^ 0xFF;
    await target.writeAsBytes(bytes, flush: true);

    await expectLater(
      cipher.decryptFile(target.path),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.corrupt,
      )),
    );
  });

  testWidgets('文件被截断时报损坏，不返回半截图', (WidgetTester tester) async {
    final File source = File('${tempDir.path}/plain3.bin');
    await source.writeAsBytes(List<int>.generate(2048, (int i) => i % 53), flush: true);
    final File target = File('${tempDir.path}/cipher3.bin');
    await cipher.encryptFile(sourcePath: source.path, targetPath: target.path);

    final Uint8List bytes = await target.readAsBytes();
    await target.writeAsBytes(bytes.sublist(0, bytes.length - 100), flush: true);

    // 截断同样是"内容不对"，必须报损坏，而不是被当成磁盘问题
    await expectLater(
      cipher.decryptFile(target.path),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.corrupt,
      )),
    );
  });

  testWidgets('完整链路：导入 → 读取 → 记录错配被发现 → 删除', (WidgetTester tester) async {
    final _MemoryRepository repo = _MemoryRepository();
    final Directory attachmentsDir =
        Directory('${tempDir.path}/attachments');
    final AttachmentService service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: attachmentsDir,
    );

    final File source = File('${tempDir.path}/photo.jpg');
    await source.writeAsBytes(List<int>.generate(8192, (int i) => (i * 7) % 256), flush: true);

    final AttachmentRecord record = await service.importImage(
      sourcePath: source.path,
      fileName: 'photo.jpg',
      mimeType: 'image/jpeg',
      arrangementId: 'arr-device',
    );

    // 磁盘上只有密文
    final File stored = await service.fileOf(record);
    expect(await stored.exists(), isTrue);
    expect(record.storagePath, endsWith('.enc'));

    // 读出来一致
    final Uint8List read = await service.readBytes(record);
    expect(read.length, record.byteSize);

    // 把 nonce 改掉 → 必须报损坏，不能显示错图
    await expectLater(
      service.readBytes(record.copyWith(nonce: 'AAAAAAAAAAAAAAAA')),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.corrupt,
      )),
    );

    // 删除后文件与记录都消失
    await service.delete(record);
    expect(await stored.exists(), isFalse);
    expect(repo.rows, isEmpty);
  });

  testWidgets('孤儿清理会删掉设备上没人引用的密文', (WidgetTester tester) async {
    final _MemoryRepository repo = _MemoryRepository();
    final Directory attachmentsDir = Directory('${tempDir.path}/attachments');
    final AttachmentService service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: attachmentsDir,
    );

    await attachmentsDir.create(recursive: true);
    final File orphan = File('${attachmentsDir.path}/att-nobody.enc');
    await orphan.writeAsBytes(<int>[1, 2, 3, 4], flush: true);
    await orphan.setLastModified(
      DateTime.now().subtract(const Duration(days: 3)),
    );

    final int swept = await service.purgeOrphans();
    expect(swept, 1);
    expect(await orphan.exists(), isFalse);
  });
}

/// 在 [haystack] 里找连续片段 [needle]。
bool _containsRun(List<int> haystack, List<int> needle) {
  if (needle.isEmpty || haystack.length < needle.length) {
    return false;
  }
  for (int i = 0; i <= haystack.length - needle.length; i++) {
    bool match = true;
    for (int j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) {
      return true;
    }
  }
  return false;
}

class _MemoryRepository implements AttachmentRepository {
  final Map<String, AttachmentRecord> rows = <String, AttachmentRecord>{};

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
    rows[record.id] = record;
  }

  @override
  Future<void> delete(String id) async {
    rows.remove(id);
  }

  @override
  Future<void> deleteForArrangement(String arrangementId) async {
    rows.removeWhere((_, AttachmentRecord r) => r.arrangementId == arrangementId);
  }
}
