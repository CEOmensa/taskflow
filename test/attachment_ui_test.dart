import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/data/attachments/attachment_picker.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';
import 'package:taskflow/features/tasks/presentation/widgets/attachment_image_store.dart';
import 'package:taskflow/features/tasks/presentation/widgets/attachment_section.dart';

import 'support/fake_attachment_picker.dart';

/// 安排详情里的「图片附件」（项目二，P4b）——**界面层**测试。
///
/// ## 为什么用假网关而不是真的 [AttachmentService]
///
/// `testWidgets` 跑在 FakeAsync 里：真实 `File` 读写的 Future **永远不会完成**，
/// `await` 一挂，测试就卡住（表现为 "did not complete"，不是失败）。所以界面
/// 测试用一份纯内存的 [AttachmentGateway]——它只有四个方法，正好是界面用到的
/// 全部能力。
///
/// 真实加密 / 真实文件 / 重启后读取，由 `test/attachment_ui_flow_test.dart`
/// 与其他真实库测试覆盖，界面测试只测"用户看得见的东西"。
void main() {
  late FakeAttachmentGateway gateway;
  late FakeAttachmentPicker picker;

  setUp(() {
    gateway = FakeAttachmentGateway();
    picker = FakeAttachmentPicker();
  });

  Future<void> pumpSection(
    WidgetTester tester, {
    String arrangementId = 'arr-1',
    Brightness brightness = Brightness.light,
    double textScale = 1,
    Size size = const Size(390, 780),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(brightness),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AttachmentSection(
                arrangementId: arrangementId,
                gateway: gateway,
                picker: picker,
                imageStore: AttachmentImageStore(
                  gateway: gateway,
                  // 恒等：图像解码不在这里测（真解码要运行的引擎）。
                  encoder: (Uint8List plain) async => plain,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settleUi(tester);
  }

  testWidgets('没有图片时明确说「还没有图片」，并给添加入口', (WidgetTester tester) async {
    await pumpSection(tester);

    expect(find.text('图片附件'), findsOneWidget);
    expect(find.text('还没有图片'), findsOneWidget);
    expect(find.text('添加图片'), findsOneWidget);
    expect(find.textContaining('加密保存'), findsNWidgets(2), reason: '副标题与空态说明各一句');
  });

  testWidgets('点添加 → 选到一张 → 列表出现一张，提示只在保存完成之后', (WidgetTester tester) async {
    picker.result = gateway.fakePicked('photo.png');
    gateway.importDelay = const Duration(milliseconds: 200);
    await pumpSection(tester);

    await tester.tap(find.text('添加图片'));
    await tester.pump();
    expect(find.text('正在保存…'), findsOneWidget);
    expect(find.text('已添加 1 张图片'), findsNothing, reason: '保存完成前不能提示成功');

    await settleUi(tester);

    expect(find.text('共 1 张，已加密保存在本机；点缩略图看大图'), findsOneWidget);
    expect(find.text('已添加 1 张图片'), findsOneWidget);
    expect(gateway.records.length, 1);
  });

  testWidgets('用户在系统界面取消：不新增、不提示、不报错', (WidgetTester tester) async {
    picker.result = null;
    await pumpSection(tester);

    await tester.tap(find.text('添加图片'));
    await settleUi(tester);

    expect(find.text('还没有图片'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing, reason: '取消不该弹任何提示');
    expect(gateway.records, isEmpty);
    expect(picker.pickCalls, 1);
  });

  testWidgets('选图还没返回时按钮禁点，连点只发起一次选图', (WidgetTester tester) async {
    picker.pending = Completer<PickedImage?>();
    await pumpSection(tester);

    await tester.tap(find.text('添加图片'));
    await tester.pump();
    expect(find.text('正在保存…'), findsOneWidget);

    await tester.tap(find.text('正在保存…'), warnIfMissed: false);
    await tester.pump();
    expect(picker.pickCalls, 1, reason: '第二次点击不该再开一次系统界面');

    picker.pending!.complete(gateway.fakePicked('photo.png'));
    await settleUi(tester);
    expect(gateway.records.length, 1);
  });

  testWidgets('密钥不可用（写入）：说清是密钥问题，且不提示成功', (WidgetTester tester) async {
    picker.result = gateway.fakePicked('photo.png');
    gateway.importError = const AttachmentException(
      AttachmentFailure.keyMissing,
      '附件密钥丢失，无法保存新图片。',
    );
    await pumpSection(tester);

    await tester.tap(find.text('添加图片'));
    await settleUi(tester);

    expect(find.textContaining('密钥'), findsOneWidget);
    expect(find.textContaining('已添加'), findsNothing);
    expect(gateway.records, isEmpty);
  });

  testWidgets('密钥不可用（读取）：缩略图显示「读不出来」，点它说明原因', (WidgetTester tester) async {
    final AttachmentRecord record = gateway.seed(arrangementId: 'arr-1');
    gateway.readErrors[record.id] = const AttachmentException(
      AttachmentFailure.keyMissing,
      '附件密钥丢失，这张图片无法解密。',
    );
    await pumpSection(tester);

    expect(find.text('读不出来'), findsOneWidget);
    await tester.tap(find.text('读不出来'), warnIfMissed: false);
    await settleUi(tester);
    expect(find.textContaining('密钥'), findsOneWidget);
  });

  testWidgets('图片损坏：说的是「这张图片损坏」，不是密钥问题', (WidgetTester tester) async {
    final AttachmentRecord record = gateway.seed(arrangementId: 'arr-1');
    gateway.readErrors[record.id] = const AttachmentException(
      AttachmentFailure.corrupt,
      '这张图片已损坏，无法显示。',
    );
    await pumpSection(tester);

    await tester.tap(find.text('读不出来'), warnIfMissed: false);
    await settleUi(tester);
    expect(find.textContaining('损坏'), findsOneWidget);
    expect(find.textContaining('密钥'), findsNothing);
  });

  testWidgets('读取列表失败：显示错误块而不是「还没有图片」', (WidgetTester tester) async {
    gateway.listError = const AttachmentException(
      AttachmentFailure.database,
      '读取附件记录失败。',
    );
    await pumpSection(tester);

    expect(find.textContaining('读取附件记录失败'), findsOneWidget);
    expect(find.text('还没有图片'), findsNothing, reason: '读失败说成"没有图片"会让用户以为图丢了');
  });

  testWidgets('删除要确认：点「取消」图片还在', (WidgetTester tester) async {
    gateway.seed(arrangementId: 'arr-1');
    await pumpSection(tester);

    await tester.tap(find.byType(AttachmentThumbnail).first);
    await settleUi(tester);
    expect(find.textContaining('1 / 1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await settleUi(tester);
    expect(find.textContaining('会从这条安排里移除'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await settleUi(tester);

    expect(gateway.records.length, 1, reason: '取消不能删');
    expect(gateway.deleteCalls, 0, reason: '取消时连删除都不该发起');
  });

  testWidgets('删干净：记录消失，提示只说「已删除」', (WidgetTester tester) async {
    gateway.seed(arrangementId: 'arr-1');
    await pumpSection(tester);

    await tester.tap(find.byType(AttachmentThumbnail).first);
    await settleUi(tester);
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await settleUi(tester);
    await tester.tap(find.text('删除'));
    await settleUi(tester);

    expect(gateway.records, isEmpty);
    // ignore: avoid_print
    print(
      'DBG scaffolds=${find.byType(Scaffold).evaluate().length} '
      'sections=${find.byType(AttachmentSection).evaluate().length} '
      'ex=${tester.takeException()}',
    );
    expect(find.text('已删除这张图片'), findsOneWidget);
  });

  testWidgets('文件删不掉：如实说「待清理」，且不承诺「一小时内」', (WidgetTester tester) async {
    gateway.seed(arrangementId: 'arr-1');
    gateway.deleteReport = const AttachmentCleanupReport(
      rowsRemoved: 1,
      filesRemoved: 0,
      pendingFiles: <String>['att-1-aaaa.enc'],
    );
    await pumpSection(tester);

    await tester.tap(find.byType(AttachmentThumbnail).first);
    await settleUi(tester);
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await settleUi(tester);
    await tester.tap(find.text('删除'));
    await settleUi(tester);

    expect(find.textContaining('待清理'), findsOneWidget);
    expect(
      find.textContaining('一小时内'),
      findsNothing,
      reason: '清理要等下次启动且过了保护窗口，不能承诺一小时',
    );
  });

  testWidgets('删除失败：说没删掉，图还在', (WidgetTester tester) async {
    gateway.seed(arrangementId: 'arr-1');
    gateway.deleteError = const AttachmentException(
      AttachmentFailure.database,
      '图片记录没有删除成功，请重试。',
    );
    await pumpSection(tester);

    await tester.tap(find.byType(AttachmentThumbnail).first);
    await settleUi(tester);
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await settleUi(tester);
    await tester.tap(find.text('删除'));
    await settleUi(tester);

    expect(find.textContaining('没有删除成功'), findsOneWidget);
    expect(gateway.records.length, 1);
  });

  testWidgets('小屏 + 放大字体 + 深色：不溢出，标题与数量都在', (WidgetTester tester) async {
    gateway.seed(arrangementId: 'arr-1');
    await pumpSection(
      tester,
      brightness: Brightness.dark,
      textScale: 1.6,
      size: const Size(320, 640),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('图片附件'), findsOneWidget);
    expect(find.textContaining('共 1 张'), findsOneWidget);
  });

  testWidgets('多张图片：数量正确、序号角标连续、不溢出', (WidgetTester tester) async {
    for (int i = 1; i <= 7; i++) {
      gateway.seed(arrangementId: 'arr-1', id: 'att-$i', fileName: 'p$i.png');
    }
    await pumpSection(tester);

    expect(find.text('共 7 张，已加密保存在本机；点缩略图看大图'), findsOneWidget);
    for (int i = 1; i <= 7; i++) {
      expect(find.text('$i'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}

/// 有限步进，替掉 `pumpAndSettle`。
///
/// 这一页里有 `CircularProgressIndicator`（读取中 / 正在保存），动画永不停止，
/// `pumpAndSettle` 会一直等到超时（默认 10 分钟）——表现就是"测试挂住"。
Future<void> settleUi(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

/// 纯内存附件网关：界面用到的四个动作。
class FakeAttachmentGateway implements AttachmentGateway {
  final List<AttachmentRecord> records = <AttachmentRecord>[];

  /// 按附件 id 指定"读出来是什么错"。
  final Map<String, AttachmentException> readErrors =
      <String, AttachmentException>{};

  AttachmentException? listError;
  AttachmentException? importError;
  AttachmentException? deleteError;

  /// 导入耗时（测"正在保存"）。默认 0，立刻完成。
  Duration importDelay = Duration.zero;

  /// 非空时删除返回这份报告（模拟"文件删不掉"）。
  AttachmentCleanupReport? deleteReport;

  int importCalls = 0;
  int deleteCalls = 0;
  int _seq = 0;

  /// 造一个"系统刚返回的图片"。界面只把 path 原样交给网关，不需要真文件。
  PickedImage fakePicked(String name) => PickedImage(
    path: '/tmp/p4b-pick/pick-$name',
    fileName: name,
    mimeType: 'image/png',
    byteSize: 1024,
  );

  AttachmentRecord seed({
    required String arrangementId,
    String? id,
    String fileName = 'photo.png',
  }) {
    _seq++;
    final String realId = id ?? 'att-$_seq';
    final AttachmentRecord record = AttachmentRecord(
      id: realId,
      arrangementId: arrangementId,
      fileName: fileName,
      mimeType: 'image/png',
      byteSize: 1024,
      sha256: 'deadbeef',
      storagePath: 'attachments/$realId.enc',
      createdAt: DateTime(2026, 11, 24, 10, _seq),
    );
    records.add(record);
    return record;
  }

  @override
  Future<List<AttachmentRecord>> listFor(String arrangementId) async {
    final AttachmentException? error = listError;
    if (error != null) {
      throw error;
    }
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
    if (importDelay > Duration.zero) {
      await Future<void>.delayed(importDelay);
    }
    final AttachmentException? error = importError;
    if (error != null) {
      throw error;
    }
    return seed(arrangementId: arrangementId ?? '', fileName: fileName);
  }

  @override
  Future<Uint8List> readBytes(AttachmentRecord record) async {
    final AttachmentException? error = readErrors[record.id];
    if (error != null) {
      throw error;
    }
    // 一个合法的 1×1 PNG。界面这一层不解码（编码器是恒等），
    // 但保留真实结构，免得测试对"任意字节也能显示"产生错误信心。
    return Uint8List.fromList(<int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
      0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
      0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
      0x42, 0x60, 0x82,
    ]);
  }

  @override
  Future<AttachmentCleanupReport> delete(AttachmentRecord record) async {
    deleteCalls++;
    final AttachmentException? error = deleteError;
    if (error != null) {
      throw error;
    }
    records.removeWhere((AttachmentRecord r) => r.id == record.id);
    return deleteReport ??
        const AttachmentCleanupReport(rowsRemoved: 1, filesRemoved: 1);
  }
}
