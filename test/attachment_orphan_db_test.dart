import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/arrangement_dao.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_attachment_cipher.dart';
import 'support/fake_images.dart';

/// 附件与安排删除的**真实数据库**集成测试（项目二，P4a 修补）。
///
/// ## 为什么必须跑真库
///
/// 上一轮的单元测试用的是内存里的假仓储——它没有外键，永远模拟不出
/// `ON DELETE SET NULL` 把 `arrangement_id` 悄悄置空这件事。
/// 结果就是：代码看起来对，真实数据库上却会永久留下没人能清掉的图片。
///
/// 这些用例跑在 `sqflite_common_ffi`（桌面明文 SQLite）上，**外键行为与真机一致**。
/// SQLCipher 只是把页加密，不改变外键语义，所以这里验证的删除链路对真机同样成立。
///
/// 设备的加密行为另有 `integration_test/attachment_cipher_device_test.dart`。
void main() {
  late Directory tempDir;
  late Directory attachmentsDir;
  late String dbPath;
  late FakeAttachmentCipher cipher;

  late AppDatabase database;
  late SqliteDatabaseContext context;
  late SqliteArrangementRepository arrangements;
  late SqliteAttachmentRepository attachmentRepository;
  late AttachmentService service;

  setUpAll(sqfliteFfiInit);

  /// 打开库与四个协作对象。可以在"重启"后再次调用。
  Future<void> openAll({AttachmentFileDeleter? fileDeleter}) async {
    database = await AppDatabase.open(
      password: '',
      path: dbPath,
      factory: databaseFactoryFfi,
    );
    context = SqliteDatabaseContext(database.db);
    arrangements = SqliteArrangementRepository(context);
    attachmentRepository = SqliteAttachmentRepository(context);
    service = AttachmentService(
      repository: attachmentRepository,
      // 同一个 cipher 跨"重启"保留：真实世界里 Keystore 里的密钥不会因为
      // 应用重启就消失，重开一个 absent 的 cipher 就不叫重启了。
      cipher: cipher,
      overrideAttachmentsDirectory: attachmentsDir,
      fileDeleter: fileDeleter,
    );
  }

  /// 模拟"杀进程后重新打开"：关库、丢掉上下文、重新打开同一份文件。
  Future<void> restart({AttachmentFileDeleter? fileDeleter}) async {
    await database.close();
    await context.dispose();
    await openAll(fileDeleter: fileDeleter);
  }

  setUp(() async {
    await AppDatabase.instance?.close();
    tempDir = await Directory.systemTemp.createTemp('taskflow_orphan_db');
    attachmentsDir = Directory('${tempDir.path}/attachments');
    await attachmentsDir.create(recursive: true);
    dbPath = '${tempDir.path}/taskflow.db';
    cipher = FakeAttachmentCipher();
    await openAll();
  });

  tearDown(() async {
    await AppDatabase.instance?.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// 造一条被引用着的安排。
  Future<void> seedArrangement(String id) {
    return arrangements.save(Arrangement(
      id: id,
      messageState: MessageState.processed,
      arrangementState: ArrangementState.active,
      arrangementType: ArrangementType.task,
      arrangementTitle: '带图片的安排 $id',
    ));
  }

  /// 只造对象、不写库：给 `replaceAll` 这种"整表重写"用。
  Arrangement makeArrangement(String id) => Arrangement(
        id: id,
        messageState: MessageState.processed,
        arrangementState: ArrangementState.active,
        arrangementType: ArrangementType.task,
        arrangementTitle: '重写后的安排 $id',
      );

  /// 造一条附件记录 + 对应密文文件。
  ///
  /// id 必须匹配 `att-<数字>-<4位hex>.enc`，否则孤儿清理器不会认领它
  /// （清理器只碰自己命名的文件，这是安全边界，不能为了测试放宽）。
  Future<AttachmentRecord> seedAttachment({
    required String id,
    String? arrangementId,
    DateTime? orphanedAt,
  }) async {
    final File file = File('${attachmentsDir.path}/$id.enc');
    await file.writeAsBytes(<int>[0x11, 0x22, 0x33, 0x44], flush: true);

    final AttachmentRecord record = AttachmentRecord(
      id: id,
      arrangementId: arrangementId,
      fileName: 'photo.png',
      mimeType: 'image/png',
      byteSize: 4,
      sha256: 'deadbeef',
      nonce: '',
      storagePath: 'attachments/$id.enc',
      createdAt: DateTime(2026, 11, 24, 10),
      orphanedAt: orphanedAt,
    );
    await attachmentRepository.save(record);
    return record;
  }

  Future<bool> fileExists(String id) =>
      File('${attachmentsDir.path}/$id.enc').exists();

  Future<Map<String, Object?>> rowOf(String id) async {
    final List<Map<String, Object?>> rows = await database.db.query(
      Tables.attachments,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return rows.single;
  }

  group('外键行为（这是整件事的前提）', () {
    test('删除安排后，附件行的 arrangement_id 被置空而整行仍在', () async {
      await seedArrangement('arr-fk');
      await seedAttachment(id: 'att-100-0aaa', arrangementId: 'arr-fk');

      await arrangements.delete('arr-fk');

      final Map<String, Object?> row = await rowOf('att-100-0aaa');
      expect(row['arrangement_id'], isNull, reason: '外键 SET NULL 必须生效');
      expect(
        row['orphaned_at'],
        isNotNull,
        reason: '删除时必须在同一事务里写下孤儿痕迹，否则这行永远清不掉',
      );
    });
  });

  group('永久删除安排后的附件清理', () {
    test('删安排 → 重启 → 对账清掉记录与密文', () async {
      await seedArrangement('arr-1');
      await seedAttachment(id: 'att-200-0bbb', arrangementId: 'arr-1');
      expect(await fileExists('att-200-0bbb'), isTrue);

      await arrangements.delete('arr-1');

      // 重启：这一步之后，界面没有任何机会"记住"要清谁，
      // 只能靠数据库里的痕迹。
      await restart();

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );

      expect(report.rowsRemoved, 1);
      expect(report.complete, isTrue, reason: '文件应当同时删掉，不留待清理');
      expect(report.filesRemoved, 1);

      final List<AttachmentRecord> left = await attachmentRepository.loadAll();
      expect(left, isEmpty, reason: '记录必须消失');
      expect(await fileExists('att-200-0bbb'), isFalse, reason: '密文必须消失');
    });

    test('删安排后立刻再对账一次也不会报错（幂等）', () async {
      await seedArrangement('arr-2');
      await seedAttachment(id: 'att-300-0ccc', arrangementId: 'arr-2');
      await arrangements.delete('arr-2');

      final AttachmentCleanupReport first = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );
      final AttachmentCleanupReport second = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );

      expect(first.rowsRemoved, 1);
      expect(second.rowsRemoved, 0, reason: '第二次没有东西可删');
    });
  });

  group('不能误删的两种情况', () {
    test('从未关联过安排的附件（导入后还没挂上去）必须保留', () async {
      await seedAttachment(id: 'att-400-0ddd', arrangementId: null);

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );

      expect(report.rowsRemoved, 0, reason: '两种 NULL 必须能区分开');
      expect((await attachmentRepository.loadAll()).length, 1);
      expect(await fileExists('att-400-0ddd'), isTrue);
    });

    test('安排进回收站（软删除）后附件不动，恢复后仍能读出来', () async {
      await seedArrangement('arr-3');

      // 用真实导入，让记录和密文内容彼此对得上，稍后才能验证"读得出来"。
      final File source = File('${tempDir.path}/photo.png');
      await source.writeAsBytes(fakePng(width: 16, height: 16), flush: true);
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'photo.png',
        mimeType: 'image/png',
        arrangementId: 'arr-3',
      );

      // 软删除：只改状态字段（进回收站），不删行 —— 外键不会触发。
      final Arrangement? active = await arrangements.findById('arr-3');
      await arrangements.save(active!.copyWith(
        arrangementState: ArrangementState.deleted,
        deletedAt: DateTime(2026, 11, 24, 11),
      ));

      final Map<String, Object?> recycled = await rowOf(record.id);
      expect(recycled['arrangement_id'], 'arr-3', reason: '软删除不该摘掉附件');
      expect(recycled['orphaned_at'], isNull);

      // 恢复
      await arrangements.save(active.copyWith(
        arrangementState: ArrangementState.active,
        clearDeletedAt: true,
      ));

      // 对账跑一遍（启动时总会跑），不能把它当孤儿。
      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );
      expect(report.rowsRemoved, 0);

      final List<int> bytes = await service.readBytes(record);
      expect(bytes, isNotEmpty, reason: '恢复后图片必须还能读出来');
    });
  });

  group('中断与失败', () {
    test('删完安排、还没跑清理就中断：痕迹仍在，重启后能接着清', () async {
      await seedArrangement('arr-4');
      await seedAttachment(id: 'att-500-0eee', arrangementId: 'arr-4');

      await arrangements.delete('arr-4');
      // 这里刻意不调 reconcileOrphans —— 模拟"清到一半进程被杀"。

      await restart();

      // 中断后的世界：记录还在（带痕迹），密文还在，等下一次启动回收。
      final Map<String, Object?> row = await rowOf('att-500-0eee');
      expect(row['orphaned_at'], isNotNull, reason: '痕迹必须已经落库');
      expect(await fileExists('att-500-0eee'), isTrue);

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );
      expect(report.rowsRemoved, 1);
      expect(await fileExists('att-500-0eee'), isFalse);
    });

    test('密文删不掉时如实报告待清理，下次启动重试能清掉', () async {
      await seedArrangement('arr-5');
      await seedAttachment(id: 'att-600-0fff', arrangementId: 'arr-5');
      await arrangements.delete('arr-5');

      // 注入"删除总是失败"——模拟文件被占用/存储异常。
      await restart(fileDeleter: (File file) async {
        throw const FileSystemException('simulated lock');
      });

      final AttachmentCleanupReport failed = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );

      expect(failed.rowsRemoved, 1);
      expect(failed.filesRemoved, 0);
      expect(
        failed.complete,
        isFalse,
        reason: '删不掉就必须报"未完成"，不能假装清理干净了',
      );
      expect(failed.pendingFiles, contains('att-600-0fff.enc'));
      expect(await fileExists('att-600-0fff'), isTrue, reason: '文件确实还在');

      // 记录已经删了，所以重试靠的是"文件不再被引用"的孤儿清理。
      await restart();
      final AttachmentCleanupReport retried = await service.purgeOrphans(
        minAge: Duration.zero,
      );
      expect(retried.filesRemoved, 1);
      expect(retried.complete, isTrue);
      expect(await fileExists('att-600-0fff'), isFalse);
    });

    test('孤儿清理不会碰没有记录保护的无关文件', () async {
      await seedAttachment(id: 'att-700-0a1b', arrangementId: null);
      final File stranger = File('${attachmentsDir.path}/notes.txt');
      await stranger.writeAsString('别人的文件', flush: true);

      final AttachmentCleanupReport report =
          await service.purgeOrphans(minAge: Duration.zero);

      expect(report.filesRemoved, 0);
      expect(await fileExists('att-700-0a1b'), isTrue, reason: '有记录的必须留着');
      expect(await stranger.exists(), isTrue, reason: '不属于本功能的文件一律不碰');
    });

    // 这两条对应"数据库写入失败时不误删仍被引用的图片"。
    // 前一条测最坏情况：打标已经写下去了，删行却失败。
    test('删除事务失败时痕迹一起回滚，附件仍被引用且不会被清', () async {
      await seedArrangement('arr-fail');
      await seedAttachment(id: 'att-300-0ccc', arrangementId: 'arr-fail');

      // 模拟「打标成功、删行失败」：同一个事务里先打标再抛错。
      await expectLater(
        database.db.transaction((Transaction txn) async {
          await markAttachmentsOrphaned(txn, 'arr-fail');
          throw StateError('模拟数据库写入失败');
        }),
        throwsA(isA<StateError>()),
      );

      final Map<String, Object?> row = await rowOf('att-300-0ccc');
      expect(
        row['arrangement_id'],
        'arr-fail',
        reason: '事务回滚了，关联必须还在——否则图片会变成没人认领的垃圾',
      );
      expect(
        row['orphaned_at'],
        isNull,
        reason: '痕迹不能留在库里：留了就等于给清理器发了一张"可以删"的许可证',
      );

      await restart();
      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );
      expect(report.rowsRemoved, 0);
      expect(
        await fileExists('att-300-0ccc'),
        isTrue,
        reason: '仍被引用的图片一张都不能删',
      );
    });

    test('探不明安排是否存在时，宁可保留也不删', () async {
      await seedArrangement('arr-unknown');
      await seedAttachment(id: 'att-301-0ddd', arrangementId: 'arr-unknown');

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async => throw StateError('数据库读失败'),
      );

      expect(report.rowsRemoved, 0);
      expect(
        await fileExists('att-301-0ddd'),
        isTrue,
        reason: '删错一个有主的附件，比留一个孤儿严重得多',
      );
    });
  });

  // ---------------------------------------------------------------------------
  // 密文删不掉之后的收尾：按**实际实现**钉住，而不是按文档的说法
  // ---------------------------------------------------------------------------
  //
  // 实现是「先删数据库记录，再删文件」（`AttachmentService.delete` /
  // `_deleteMany`）。所以文件删不掉时，**记录已经不在了**，留下的只有一个
  // 没有任何记录指向的密文。它能被清掉，靠的是启动时的扫目录
  // （`purgeOrphans`），而不是"下次再来删一次记录"。
  //
  // 交付文档一开始写成"记录仍在，下次重试"，与代码不符。这里用测试把
  // 真实行为钉住，顺带把两个边界一起测了：没到保护窗口不删、仍被引用不删。
  group('密文删不掉之后的收尾', () {
    test('记录先被删、密文留下：过了保护窗口才会被扫掉', () async {
      await seedArrangement('arr-800');
      await seedAttachment(id: 'att-800-1a2b', arrangementId: 'arr-800');
      await arrangements.delete('arr-800');

      // 注入"删除总是失败"——模拟文件被占用/存储异常。
      await restart(fileDeleter: (File file) async {
        throw const FileSystemException('simulated lock');
      });
      final AttachmentCleanupReport failed = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );
      expect(failed.rowsRemoved, 1);
      expect(failed.complete, isFalse, reason: '删不掉就必须报未完成');
      expect(failed.pendingFiles, contains('att-800-1a2b.enc'));

      // 这是与文档不一致的那一点：记录**已经没了**。
      expect(
        await attachmentRepository.loadAll(),
        isEmpty,
        reason: '实现是先删记录再删文件，留下的只有密文',
      );
      expect(await fileExists('att-800-1a2b'), isTrue);

      // 重启后立刻扫：默认保护窗口（1 小时）内不动它。
      await restart();
      final AttachmentCleanupReport tooEarly = await service.purgeOrphans();
      expect(
        tooEarly.filesRemoved,
        0,
        reason: '没到清理条件就不能删：刚写下的文件可能是正在导入的半成品',
      );
      expect(await fileExists('att-800-1a2b'), isTrue);

      // 过了窗口：把修改时间拨到两小时前，用**默认参数**再扫一次。
      final File leftover = File('${attachmentsDir.path}/att-800-1a2b.enc');
      await leftover.setLastModified(
        AppClock.now().subtract(const Duration(hours: 2)),
      );
      final AttachmentCleanupReport swept = await service.purgeOrphans();
      expect(swept.filesRemoved, 1);
      expect(swept.complete, isTrue);
      expect(await fileExists('att-800-1a2b'), isFalse);
    });

    test('仍被引用的旧文件，时间再久也不扫', () async {
      await seedArrangement('arr-900');
      await seedAttachment(id: 'att-900-3c4d', arrangementId: 'arr-900');
      final File file = File('${attachmentsDir.path}/att-900-3c4d.enc');
      await file.setLastModified(
        AppClock.now().subtract(const Duration(days: 3)),
      );

      final AttachmentCleanupReport report = await service.purgeOrphans();

      expect(report.filesRemoved, 0);
      expect(
        await fileExists('att-900-3c4d'),
        isTrue,
        reason: '有记录指着它，多旧都不能删',
      );
    });
  });

  // ---------------------------------------------------------------------------
  // 整表重写（replaceAll）：两种语义分开
  // ---------------------------------------------------------------------------
  //
  // 它只用在「首次播种」和「清理演示数据」两处。但用户提醒过一个边界：
  // 如果将来有人拿它做「保留原 id 的批量替换」，附件会不会被当孤儿清掉？
  // 现在的实现按 id 分流：id 还在就把关联接回去，id 没了才打孤儿标记。
  // 下面两条把这两种情况各自钉住。
  group('整表重写（replaceAll）', () {
    test('id 没变的安排：附件继续挂着，对账不会回收', () async {
      await seedArrangement('arr-keep');
      await seedAttachment(id: 'att-950-5e6f', arrangementId: 'arr-keep');

      await arrangements.replaceAll(<Arrangement>[
        makeArrangement('arr-keep'),
        makeArrangement('arr-new'),
      ]);

      final Map<String, Object?> row = await rowOf('att-950-5e6f');
      expect(
        row['arrangement_id'],
        'arr-keep',
        reason: 'id 还在，关联必须接回去，否则图片会被当成孤儿',
      );
      expect(
        row['orphaned_at'],
        isNull,
        reason: '不能留下"可以删"的痕迹',
      );

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );
      expect(report.rowsRemoved, 0);
      expect(await fileExists('att-950-5e6f'), isTrue);
    });

    test('id 消失的安排：附件打上孤儿标记并回收', () async {
      await seedArrangement('arr-gone');
      await seedAttachment(id: 'att-960-7a8b', arrangementId: 'arr-gone');

      await arrangements.replaceAll(<Arrangement>[
        makeArrangement('arr-other'),
      ]);

      // 外键把 arrangement_id 置空，但痕迹在——所以它落进"可回收"那一类。
      final Map<String, Object?> row = await rowOf('att-960-7a8b');
      expect(row['arrangement_id'], isNull);
      expect(row['orphaned_at'], isNotNull, reason: '整表重写后这条安排不存在了');

      final AttachmentCleanupReport report = await service.reconcileOrphans(
        arrangementExists: (String id) async =>
            (await arrangements.findById(id)) != null,
      );
      expect(report.rowsRemoved, 1);
      expect(await fileExists('att-960-7a8b'), isFalse);
    });
  });
}
