import 'local_model_store.dart';
import 'model_file_picker.dart';

/// 一次导入的结局 → 界面该做哪几步、该说哪句话。
///
/// ## 为什么单独一层
///
/// 这里有三个容易出错的岔路，而且都在"复制结束"那一刻挤在一起：
///
/// 1. 用户在选择器里退出 → 什么都没写；
/// 2. 复制到一半取消 → 临时文件已删，旧模型没动；
/// 3. 用户点了取消，但文件**已经拷完** → 导入照样会成，此时**不能**说"已取消"。
///
/// 第 3 条是真正的竞争点。判断依据只能是"实际拿到了什么"，不能是
/// "用户点过取消"——所以 [_cancelSent] 在 [afterAdopt] 里只用来加一句
/// "取消没赶上"，绝不用来把成功的导入改口成取消。
///
/// 抽成纯函数是为了能把这些组合逐条测掉：页面上的按钮回调要碰真实文件 I/O，
/// 在 `testWidgets` 的假时钟里跑不起来，但"该说哪句"完全可以先钉死。
class ModelImportFeedback {
  const ModelImportFeedback._();

  /// 复制阶段的结局。[PickCopied] 时返回 `null`，表示"该继续落地"。
  static ModelImportNotice? afterPick(PickResult result) {
    switch (result) {
      case PickCancelled(duringCopy: false):
        return const ModelImportNotice(
          text: '已取消选择，没有改动现有模型',
          cleanupTemp: true,
          proceedToAdopt: false,
        );
      case PickCancelled(duringCopy: true):
        return const ModelImportNotice(
          text: '已取消导入，原有模型没有被改动',
          cleanupTemp: true,
          proceedToAdopt: false,
        );
      case PickCopied():
        return null;
    }
  }

  /// 落地之后的最终提示；返回 `null` 表示走常规的 [_reportImport] 文案。
  ///
  /// [cancelSent] 只影响一句话：导入其实成功了，但用户中途点过取消。
  static String? afterAdopt({
    required ModelImportResult result,
    required bool cancelSent,
  }) {
    if (!cancelSent) {
      return null;
    }
    // 取消请求发出去了，但导入还是完成了。**事实优先**：说完成，
    // 并告诉用户还能怎么换——不能说"已取消"。
    if (result.outcome == ModelImportOutcome.imported) {
      return '取消没能赶上，文件已经导入完成。'
          '下一步是"加载模型"，不想用可以点「更换模型文件」重新选。';
    }
    return null;
  }
}

/// 复制结束后要做的动作 + 要说的话。
class ModelImportNotice {
  const ModelImportNotice({
    required this.text,
    required this.cleanupTemp,
    required this.proceedToAdopt,
  });

  final String text;

  /// 是否需要清掉临时文件（取消/失败都可能留下半截）。
  final bool cleanupTemp;

  /// 是否继续走"校验 + 落地"。
  final bool proceedToAdopt;
}
