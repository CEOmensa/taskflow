import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/data/attachments/attachment_picker.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_fab.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/task_item.dart';

import 'support/fake_attachment_gateway.dart';
import 'support/fake_attachment_picker.dart';

/// V2.10：**创建安排时添加图片**。
///
/// 面板只负责「选、看、移除」；安排落库拿到 ID 之后才由 [openQuickAdd]
/// 逐张加密入库。这组用例守的就是这条分界线两侧的承诺：
///
/// | 场景 | 必须成立 |
/// |---|---|
/// | 选了图再保存 | 安排 1 条、附件 N 张、附件挂在**这条安排**的 id 上 |
/// | 移除某张 | 它不入库，而且临时明文立刻删掉 |
/// | 选图器取消 | 不报错、不新增、不弹提示 |
/// | 取消创建 | 不建安排、不建附件、临时明文删掉 |
/// | 某张失败 | 安排照旧只有 1 条，明确说哪张没存上，不说全部成功 |
/// | 撤销新建 | 附件跟着消失，不留界面点不到的孤儿密文 |
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

  late Directory tempDir;
  late FakeAttachmentGateway gateway;
  late FakeAttachmentPicker picker;

  /// 被要求删掉的临时路径。
  final List<String> discarded = <String>[];

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();

    gateway = FakeAttachmentGateway();
    picker = FakeAttachmentPicker();
    discarded.clear();
    // 临时明文必须放在「像原生层给的路径」下面，deletePickedTempFile 才会删：
    // 它只删 `.../p4b-pick/pick-*`，别的路径一律不碰（防止误删用户文件）。
    tempDir = Directory.systemTemp.createTempSync('tf-quick-add-img');
    Directory('${tempDir.path}/p4b-pick').createSync(recursive: true);
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  /// 造一张"系统刚返回的图片"。
  ///
  /// 路径按原生层的真实形状给（`.../p4b-pick/pick-*`），但**不真的落盘**：
  /// 界面测试里真实文件 I/O 的 Future 不会完成，断言会卡住。这里注入
  /// [discarded] 记录器代替真删除；真删除本身由 `deletePickedTempFile`
  /// 的实现与它的路径校验测试负责。
  PickedImage pickable(String name) {
    return PickedImage(
      path: '${tempDir.path}/p4b-pick/pick-$name',
      fileName: '$name.png',
      mimeType: 'image/png',
      byteSize: 4,
    );
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                onPressed: () => openQuickAdd(
                  context,
                  attachments: gateway,
                  imagePicker: picker,
                  discardTemp: (String path) async => discarded.add(path),
                ),
                child: const Text('open-quick-add'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open-quick-add'));
    await tester.pumpAndSettle();
  }

  Future<void> typeTitle(WidgetTester tester, String title) async {
    await tester.enterText(
      find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .first,
      title,
    );
    await tester.pump();
  }

  Future<void> tapAddImage(WidgetTester tester) async {
    // 第一张时按钮写着「添加图片」，之后是缩略图旁的「再加一张」小格；
    // 两者共用同一个图标，按图标找就不用为两种文案各写一条路径。
    final Finder button = find.descendant(
      of: find.byType(QuickAddSheet),
      matching: find.byIcon(Icons.add_photo_alternate_outlined),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    // 选图是异步的；Image.file 还会排一帧解码，多 pump 几次更稳。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// 按标题数新建了几条。种子数据本来就有十一条，直接看长度会数错。
  int savedCount(String title) => DemoTaskStore.instance.items
      .where((TaskItem t) => t.title == title)
      .length;

  Future<void> submit(WidgetTester tester) async {
    final Finder button = find.text('加入任务列表');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  group('创建时带图片', () {
    testWidgets('选一张 → 面板显示缩略图 → 保存后挂在同一条安排上',
        (WidgetTester tester) async {
      final PickedImage image = pickable('one');
      picker.result = image;

      await openSheet(tester);
      await typeTitle(tester, '交电路实验报告');
      await tapAddImage(tester);

      expect(find.byKey(const Key('quick-add-image-0')), findsOneWidget);
      expect(find.textContaining('已选 1 张'), findsOneWidget);

      await submit(tester);

      final TaskItem saved = DemoTaskStore.instance.items.first;
      expect(saved.title, '交电路实验报告');
      expect(gateway.importCalls, 1, reason: '保存后才加密入库，且只入库一次');
      expect(gateway.importedArrangementIds.single, saved.id,
          reason: '附件必须挂在落库后那条安排的 id 上');
      expect(gateway.records.single.arrangementId, saved.id);
      expect(discarded, contains(image.path),
          reason: '入库之后临时明文必须删掉');
      expect(find.textContaining('1 张图片已加密保存'), findsOneWidget,
          reason: '提示语要说清图片也存上了');
    });

    testWidgets('选多张：逐次添加，全部保存到同一条安排',
        (WidgetTester tester) async {
      await openSheet(tester);
      await typeTitle(tester, '整理竞赛报名材料');

      picker.result = pickable('a');
      await tapAddImage(tester);
      picker.result = pickable('b');
      await tapAddImage(tester);

      expect(find.byKey(const Key('quick-add-image-0')), findsOneWidget);
      expect(find.byKey(const Key('quick-add-image-1')), findsOneWidget);

      await submit(tester);

      expect(gateway.importCalls, 2);
      expect(gateway.records.length, 2);
      expect(
        gateway.records.map((dynamic r) => r.arrangementId).toSet().length,
        1,
        reason: '两张图属于同一条安排',
      );
      expect(savedCount('整理竞赛报名材料'), 1, reason: '不能重复建安排');
    });

    testWidgets('移除某张：它不入库，临时明文当场删掉',
        (WidgetTester tester) async {
      final PickedImage first = pickable('keep');
      final PickedImage second = pickable('drop');

      await openSheet(tester);
      await typeTitle(tester, '补交实验数据');
      picker.result = first;
      await tapAddImage(tester);
      picker.result = second;
      await tapAddImage(tester);

      await tester.tap(find.byKey(const Key('quick-add-image-remove-1')));
      await tester.pump();

      expect(find.byKey(const Key('quick-add-image-1')), findsNothing);
      expect(discarded, contains(second.path),
          reason: '移除就该删，留到保存后再删等于多留一段明文');

      await submit(tester);

      expect(gateway.importCalls, 1);
      expect(gateway.importedPaths.single, first.path);
    });

    testWidgets('选图器取消（返回 null）：不报错、不新增、不弹提示',
        (WidgetTester tester) async {
      picker.result = null;

      await openSheet(tester);
      await typeTitle(tester, '写课程论文提纲');
      await tapAddImage(tester);

      expect(picker.pickCalls, 1);
      expect(find.byKey(const Key('quick-add-image-0')), findsNothing);
      expect(find.text('添加图片'), findsOneWidget, reason: '按钮回到可点状态');
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('选图失败：明确提示，不假装加上了', (WidgetTester tester) async {
      picker.error = const AttachmentPickerException('图片超过 20 MB，请压缩后再添加。');

      await openSheet(tester);
      await typeTitle(tester, '拍一下黑板');
      await tapAddImage(tester);
      await tester.pump();

      expect(find.text('图片超过 20 MB，请压缩后再添加。'), findsOneWidget);
      expect(find.byKey(const Key('quick-add-image-0')), findsNothing);
    });
  });

  group('创建失败与取消', () {
    testWidgets('直接关掉面板：不建安排、不建附件、临时明文删掉',
        (WidgetTester tester) async {
      final PickedImage image = pickable('orphan');
      picker.result = image;

      await openSheet(tester);
      await typeTitle(tester, '这条不该被保存');
      await tapAddImage(tester);
      expect(discarded, isEmpty, reason: '选完还没删，等取消或保存');

      // 点面板外的遮罩 = 用户取消（面板返回 null）。
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(find.byType(QuickAddSheet), findsNothing);
      expect(savedCount('这条不该被保存'), 0);
      expect(gateway.importCalls, 0);
      expect(discarded, contains(image.path),
          reason: '取消创建不能把临时明文留在缓存里');
    });

    testWidgets('某张图存不上：安排仍只建一条，明确说第几张没存上',
        (WidgetTester tester) async {
      await openSheet(tester);
      await typeTitle(tester, '交电路实验报告');
      picker.result = pickable('ok');
      await tapAddImage(tester);
      picker.result = pickable('bad');
      await tapAddImage(tester);

      // 第二次导入失败：模拟"安排存了、其中一张图没存上"。
      gateway.importError = AttachmentException(
        AttachmentFailure.io,
        '本机存储空间不足',
      );
      gateway.failAt = 2;

      await submit(tester);

      expect(savedCount('交电路实验报告'), 1, reason: '不能重复创建安排');
      expect(gateway.importCalls, 2);
      expect(gateway.records.length, 1);
      expect(find.textContaining('第 2 张'), findsOneWidget,
          reason: '要说清哪一张没存上，而不是笼统说失败');
      expect(find.textContaining('可以在这条安排的详情页重新添加'), findsOneWidget);
      expect(find.textContaining('2 张图片已加密保存'), findsNothing,
          reason: '部分失败不能被说成全部成功');
    });

    testWidgets('撤销这次新建：安排和附件一起消失，不留孤儿密文',
        (WidgetTester tester) async {
      picker.result = pickable('undo');

      await openSheet(tester);
      await typeTitle(tester, '待撤销的带图安排');
      await tapAddImage(tester);
      await submit(tester);

      expect(gateway.records.length, 1);
      final String arrangementId = gateway.records.single.arrangementId!;

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      expect(savedCount('待撤销的带图安排'), 0);
      expect(
        gateway.records.where((dynamic r) => r.arrangementId == arrangementId),
        isEmpty,
        reason: '安排没了，附件也不能留成点不到的孤儿',
      );
      expect(find.text('已撤销，这次添加没有保留'), findsOneWidget);
    });

    testWidgets('两张都失败时：安排保住，提示不说成功也说要重试的去处',
        (WidgetTester tester) async {
      await openSheet(tester);
      await typeTitle(tester, '交实验报告');
      picker.result = pickable('x');
      await tapAddImage(tester);

      gateway.importError = AttachmentException(
        AttachmentFailure.database,
        '附件目录不可写',
      );
      await submit(tester);

      expect(savedCount('交实验报告'), 1);
      expect(find.textContaining('第 1 张'), findsOneWidget);
      expect(find.textContaining('1 张图片已加密保存'), findsNothing);
    });
  });

  group('编辑模式不给第二套图片入口', () {
    testWidgets('编辑安排的面板里没有「添加图片」——详情页已经有图片附件区',
        (WidgetTester tester) async {
      final Arrangement existing = Arrangement(
        id: 'a-1',
        messageId: null,
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: '已有安排',
        dueAt: DateTime(2026, 11, 16, 20),
        arrangementState: ArrangementState.active,
      );
      await ArrangementStore.instance.add(existing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: TextButton(
                  onPressed: () => QuickAddSheet.show(
                    context,
                    title: '编辑安排',
                    editingArrangement: existing,
                    picker: picker,
                  ),
                  child: const Text('open-edit'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open-edit'));
      await tester.pumpAndSettle();

      expect(find.byType(QuickAddSheet), findsOneWidget);
      expect(find.text('添加图片'), findsNothing);
    });
  });
}
