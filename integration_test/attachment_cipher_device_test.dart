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
/// ——Keystore 里的密钥、AES-256-GCM 的密文、GCM 认证标签——只有 Android
/// 上的原生实现才能验证。
///
/// ## 前置条件：必须是"全新安装"
///
/// 第一个用例断言 `keyStatus == absent`（首次使用）。如果设备上已经跑过
/// 本测试，Keystore 里已有附件密钥，这条会失败。跑之前必须：
///
/// ```
/// adb uninstall cn.edu.cumt.taskflow
/// flutter test integration_test/attachment_cipher_device_test.dart -d emulator-5554
/// ```
///
/// 这是**故意**的：把"首次使用"当成可断言的初始条件，而不是让它
/// 依赖运气。设备不干净时测试立刻失败，比悄悄跳过更值得。
///
/// ## 这份测试能证明什么、不能证明什么
///
/// **能**：密文不含明文、能原样解回、IV 每次不同、篡改/截断被认证标签拦下、
/// 密钥缺失时不会偷偷新建、失败分类能区分开、20 MB 文件在设备上的耗时量级。
///
/// **不能**：不能证明物理手机用了 TEE / StrongBox（模拟器 Keystore 通常是
/// 软件实现）；也不能证明断电安全（这里只跑正常读写流程）。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AttachmentCipher cipher;

  setUp(() {
    cipher = PlatformAttachmentCipher();
  });

  Future<Directory> newTempDir(String tag) {
    return Directory.systemTemp.createTemp('taskflow_it_${tag}_');
  }

  // ---------------------------------------------------------------------------
  // 一、密钥生命周期
  // ---------------------------------------------------------------------------

  testWidgets('首次使用：无许可不建密钥，有许可才建', (WidgetTester tester) async {
    final Directory dir = await newTempDir('key');
    addTearDown(() => dir.delete(recursive: true));

    final AttachmentKeyStatus initial = await cipher.keyStatus();
    expect(initial, AttachmentKeyStatus.absent,
        reason: '本测试要求全新安装；请先 adb uninstall 再跑');

    final File source = File('${dir.path}/a.png');
    await _writePng(source, padding: 128);

    // 没有许可 → 必须失败，且不能留下任何东西
    await expectLater(
      cipher.encryptFile(
        sourcePath: source.path,
        targetPath: '${dir.path}/a.enc',
        allowCreateKey: false,
      ),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.keyMissing,
      )),
    );
    expect(await File('${dir.path}/a.enc').exists(), isFalse);
    expect(await cipher.keyStatus(), AttachmentKeyStatus.absent,
        reason: '失败的加密不允许顺手建密钥');

    // 有许可 → 成功，密钥随之出现
    final EncryptedAttachment first = await cipher.encryptFile(
      sourcePath: source.path,
      targetPath: '${dir.path}/a.enc',
      allowCreateKey: true,
    );
    expect(first.nonce, isNotEmpty);
    expect(await cipher.keyStatus(), AttachmentKeyStatus.available);
  });

  // ---------------------------------------------------------------------------
  // 二、加解密正确性
  // ---------------------------------------------------------------------------

  testWidgets('真实 AES-GCM 往返：密文不含明文，IV 每次不同', (WidgetTester tester) async {
    final Directory dir = await newTempDir('rt');
    addTearDown(() => dir.delete(recursive: true));

    final List<int> plain = List<int>.generate(64 * 1024, (int i) => i % 251);
    final File source = File('${dir.path}/plain.bin');
    await source.writeAsBytes(plain, flush: true);

    final File target = File('${dir.path}/cipher.bin');
    final EncryptedAttachment encrypted = await cipher.encryptFile(
      sourcePath: source.path,
      targetPath: target.path,
      allowCreateKey: true,
    );

    expect(encrypted.plainSize, plain.length);
    // 头部 2 字节 + 12 字节 IV + 密文 + 16 字节 tag
    expect(await target.length(), plain.length + 14 + 16);
    expect(encrypted.sha256, hasLength(64));

    final Uint8List onDisk = await target.readAsBytes();
    expect(_containsRun(onDisk, plain.sublist(0, 32)), isFalse,
        reason: '密文里出现了明文前 32 字节，说明根本没有加密');
    expect(onDisk[0], 0x54); // 'T'
    expect(onDisk[1], 0x01);

    final DecryptedAttachment decrypted = await cipher.decryptFile(target.path);
    expect(decrypted.bytes, orderedEquals(plain));
    expect(decrypted.nonce, encrypted.nonce);
    expect(decrypted.sha256, encrypted.sha256);

    // GCM 下 IV 复用会泄露明文异或值，这是该模式最致命的误用
    final EncryptedAttachment again = await cipher.encryptFile(
      sourcePath: source.path,
      targetPath: '${dir.path}/cipher2.bin',
      allowCreateKey: true,
    );
    expect(again.nonce, isNot(encrypted.nonce), reason: '两次加密用了同一个 IV');
  });

  // ---------------------------------------------------------------------------
  // 三、失败必须可区分
  // ---------------------------------------------------------------------------

  testWidgets('篡改密文 → authTagFailed（不是 corrupt，也不是 io）',
      (WidgetTester tester) async {
    final Directory dir = await newTempDir('tamper');
    addTearDown(() => dir.delete(recursive: true));

    final File source = File('${dir.path}/p.bin');
    await source
        .writeAsBytes(List<int>.generate(4096, (int i) => i % 97), flush: true);
    final File target = File('${dir.path}/p.enc');
    await cipher.encryptFile(
      sourcePath: source.path,
      targetPath: target.path,
      allowCreateKey: true,
    );

    final Uint8List bytes = await target.readAsBytes();
    final int index = 14 + (bytes.length - 14) ~/ 2;
    bytes[index] = bytes[index] ^ 0xFF;
    await target.writeAsBytes(bytes, flush: true);

    await expectLater(
      cipher.decryptFile(target.path),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.authTagFailed,
      )),
    );
  });

  testWidgets('文件头魔数被改 → corrupt（结构性损坏，不是标签失败）',
      (WidgetTester tester) async {
    final Directory dir = await newTempDir('magic');
    addTearDown(() => dir.delete(recursive: true));

    final File source = File('${dir.path}/m.bin');
    await source
        .writeAsBytes(List<int>.generate(512, (int i) => i % 61), flush: true);
    final File target = File('${dir.path}/m.enc');
    await cipher.encryptFile(
      sourcePath: source.path,
      targetPath: target.path,
      allowCreateKey: true,
    );

    final Uint8List bytes = await target.readAsBytes();
    bytes[0] = 0x00;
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

  testWidgets('文件不存在 → notFound（服务层判定，不是加解密错误）',
      (WidgetTester tester) async {
    final Directory dir = await newTempDir('missing');
    addTearDown(() => dir.delete(recursive: true));

    final _MemoryRepository repo = _MemoryRepository();
    final AttachmentService service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: Directory('${dir.path}/attachments'),
    );

    final AttachmentRecord record = AttachmentRecord(
      id: 'att-1-aaaa',
      fileName: 'x.png',
      mimeType: 'image/png',
      byteSize: 10,
      sha256: 'abc',
      nonce: 'n',
      storagePath: 'attachments/att-1-aaaa.enc',
      createdAt: DateTime.now(),
    );

    await expectLater(
      service.readBytes(record),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.notFound,
      )),
    );
  });

  // ---------------------------------------------------------------------------
  // 四、完整链路
  // ---------------------------------------------------------------------------

  testWidgets('完整链路：导入 → 读取 → 错配被发现 → 删除', (WidgetTester tester) async {
    final Directory dir = await newTempDir('chain');
    addTearDown(() => dir.delete(recursive: true));

    final _MemoryRepository repo = _MemoryRepository();
    final AttachmentService service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: Directory('${dir.path}/attachments'),
    );

    final File source = File('${dir.path}/photo.png');
    await _writePng(source, padding: 8192);

    final AttachmentRecord record = await service.importImage(
      sourcePath: source.path,
      fileName: 'photo.png',
      mimeType: 'image/png',
      arrangementId: 'arr-device',
    );

    final File stored = await service.fileOf(record);
    expect(await stored.exists(), isTrue);
    expect(record.storagePath, endsWith('.enc'));

    final Uint8List read = await service.readBytes(record);
    expect(read.length, record.byteSize);

    // nonce 改掉 → 必须报"结构/错配"，不能显示错图
    await expectLater(
      service.readBytes(record.copyWith(nonce: 'AAAAAAAAAAAAAAAA')),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.corrupt,
      )),
    );

    final AttachmentCleanupReport report = await service.delete(record);
    expect(report.complete, isTrue);
    expect(await stored.exists(), isFalse);
    expect(repo.rows, isEmpty);
  });

  testWidgets('孤儿清理：没引用且过期的密文被删，别人的文件不动',
      (WidgetTester tester) async {
    final Directory dir = await newTempDir('orphan');
    addTearDown(() => dir.delete(recursive: true));

    final Directory att = Directory('${dir.path}/attachments');
    await att.create(recursive: true);

    final _MemoryRepository repo = _MemoryRepository();
    final AttachmentService service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: att,
    );

    final File orphan = File('${att.path}/att-1700000000000000-0001.enc');
    await orphan.writeAsBytes(<int>[1, 2, 3, 4], flush: true);
    await orphan
        .setLastModified(DateTime.now().subtract(const Duration(days: 3)));

    final File foreign = File('${att.path}/IMG_9999.jpg');
    await foreign.writeAsBytes(<int>[1, 2, 3], flush: true);
    await foreign
        .setLastModified(DateTime.now().subtract(const Duration(days: 9)));

    final AttachmentCleanupReport report = await service.purgeOrphans();
    expect(report.filesRemoved, 1);
    expect(await orphan.exists(), isFalse);
    expect(await foreign.exists(), isTrue, reason: '不属于本功能的文件不能被删');
  });

  // ---------------------------------------------------------------------------
  // 五、20 MB 边界与耗时
  // ---------------------------------------------------------------------------

  testWidgets('接近 20 MB：导入/读取/删除的耗时与超限拒绝', (WidgetTester tester) async {
    final Directory dir = await newTempDir('big');
    addTearDown(() => dir.delete(recursive: true));

    final _MemoryRepository repo = _MemoryRepository();
    final AttachmentService service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: Directory('${dir.path}/attachments'),
    );

    final File source = File('${dir.path}/big.png');
    await _writePng(source, padding: 19 * 1024 * 1024);
    final int plainSize = await source.length();

    final Stopwatch importWatch = Stopwatch()..start();
    final AttachmentRecord record = await service.importImage(
      sourcePath: source.path,
      fileName: 'big.png',
      mimeType: 'image/png',
    );
    importWatch.stop();
    expect(record.byteSize, plainSize);

    final Stopwatch readWatch = Stopwatch()..start();
    final Uint8List bytes = await service.readBytes(record);
    readWatch.stop();
    expect(bytes.length, plainSize);

    final Stopwatch deleteWatch = Stopwatch()..start();
    await service.delete(record);
    deleteWatch.stop();

    // 打印出来给 docs 引用。断言只设宽松上限，用来抓"灾难性回归"
    // （例如改回主线程 + 逐字节处理导致几十秒）。
    // ignore: avoid_print
    print('[PERF] size=${plainSize ~/ (1024 * 1024)}MB '
        'import=${importWatch.elapsedMilliseconds}ms '
        'read=${readWatch.elapsedMilliseconds}ms '
        'delete=${deleteWatch.elapsedMilliseconds}ms');

    expect(importWatch.elapsed.inSeconds, lessThan(30));
    expect(readWatch.elapsed.inSeconds, lessThan(30));
    expect(deleteWatch.elapsed.inSeconds, lessThan(10));

    // 超过上限必须被拒（读进内存之前就拒绝）
    final File tooBig = File('${dir.path}/toobig.png');
    final RandomAccessFile handle = await tooBig.open(mode: FileMode.write);
    await handle.writeFrom(_pngHeader(32, 32));
    await handle.setPosition(kMaxAttachmentBytes);
    await handle.writeByte(0);
    await handle.close();

    await expectLater(
      service.importImage(
        sourcePath: tooBig.path,
        fileName: 'toobig.png',
        mimeType: 'image/png',
      ),
      throwsA(isA<AttachmentException>().having(
        (AttachmentException e) => e.failure,
        'failure',
        AttachmentFailure.tooLarge,
      )),
    );
  });
}

// -----------------------------------------------------------------------------
// 工具
// -----------------------------------------------------------------------------

/// 写一个"头部合法、其余是填充"的 PNG。
///
/// 存储层只读文件头、不解码像素，所以填充内容无所谓；
/// 但头部必须合法，否则会被文件头校验挡下来。
Future<void> _writePng(File file, {int padding = 256}) async {
  final RandomAccessFile handle = await file.open(mode: FileMode.write);
  try {
    await handle.writeFrom(_pngHeader(64, 64));
    if (padding > 0) {
      await handle.writeFrom(Uint8List(padding));
    }
  } finally {
    await handle.close();
  }
}

List<int> _pngHeader(int width, int height) {
  return <int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // 签名
    0x00, 0x00, 0x00, 0x0D, // IHDR 长度
    0x49, 0x48, 0x44, 0x52, // "IHDR"
    (width >> 24) & 0xFF,
    (width >> 16) & 0xFF,
    (width >> 8) & 0xFF,
    width & 0xFF,
    (height >> 24) & 0xFF,
    (height >> 16) & 0xFF,
    (height >> 8) & 0xFF,
    height & 0xFF,
    0x08, 0x06, 0x00, 0x00, 0x00,
  ];
}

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
    rows.removeWhere(
        (_, AttachmentRecord r) => r.arrangementId == arrangementId);
  }
}
