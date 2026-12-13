import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/model_file_picker.dart';
import 'package:taskflow/features/ai_local/data/model_import_feedback.dart';

/// 导入取消的**结局表**：什么情况该说哪句话、要不要清临时文件。
///
/// 这里不碰磁盘也不碰界面，只钉住三条最容易说错的规则：
///
/// 1. 取消成功 → 说取消，且**不能**随后说"已就位"（`proceedToAdopt = false`）；
/// 2. 已经导入成功 → 说成功，即使中途点过取消（"取消没赶上"）；
/// 3. 导入失败 + 点过取消 → 走失败文案，不能说取消（文件没留下，但也没"取消成功"）。
void main() {
  group('复制阶段的结局', () {
    test('选择器里退出：清临时文件，不落地', () {
      final ModelImportNotice? notice =
          ModelImportFeedback.afterPick(const PickCancelled(duringCopy: false));

      expect(notice, isNotNull);
      expect(notice!.text, contains('已取消选择'));
      expect(notice.text, contains('没有改动'));
      expect(notice.cleanupTemp, isTrue);
      expect(notice.proceedToAdopt, isFalse);
    });

    test('复制中被取消：说清楚是导入被取消，仍不落地', () {
      final ModelImportNotice? notice =
          ModelImportFeedback.afterPick(const PickCancelled(duringCopy: true));

      expect(notice!.text, contains('已取消导入'));
      expect(notice.text, contains('原有模型没有被改动'));
      expect(notice.cleanupTemp, isTrue);
      expect(notice.proceedToAdopt, isFalse);
    });

    test('复制完成：没有提示，继续落地', () {
      final ModelImportNotice? notice = ModelImportFeedback.afterPick(
        const PickCopied(PickedModelFile(path: '/tmp/x', name: 'm.gguf', bytes: 10)),
      );
      expect(notice, isNull, reason: 'null 才表示"接着去校验/落地"');
    });
  });

  group('落地之后的最终提示', () {
    ModelImportResult imported() => const ModelImportResult(
          ModelImportOutcome.imported,
          message: '模型文件已就位',
        );

    test('没点过取消：不加任何话，走常规提示', () {
      expect(
        ModelImportFeedback.afterAdopt(result: imported(), cancelSent: false),
        isNull,
      );
    });

    test('点过取消但导入已经完成：说"没赶上"，绝不说取消', () {
      final String? text =
          ModelImportFeedback.afterAdopt(result: imported(), cancelSent: true);

      expect(text, isNotNull);
      expect(text, contains('取消没能赶上'));
      expect(text, contains('已经导入完成'));
      expect(text!.contains('已取消'), isFalse,
          reason: '文件留下了却提示已取消，就是骗人');
      expect(text.contains('没有被改动'), isFalse);
    });

    test('点过取消且导入失败：走失败文案，不冒充"取消成功"', () {
      final String? text = ModelImportFeedback.afterAdopt(
        result: const ModelImportResult(
          ModelImportOutcome.failed,
          message: '复制后的文件校验失败',
        ),
        cancelSent: true,
      );
      expect(text, isNull, reason: '失败由 _reportImport 统一如实上报');
    });

    test('点过取消且文件被拒：同样走拒绝文案', () {
      final String? text = ModelImportFeedback.afterAdopt(
        result: const ModelImportResult(
          ModelImportOutcome.rejected,
          message: '这不是 GGUF 模型文件。',
        ),
        cancelSent: true,
      );
      expect(text, isNull);
    });
  });
}
